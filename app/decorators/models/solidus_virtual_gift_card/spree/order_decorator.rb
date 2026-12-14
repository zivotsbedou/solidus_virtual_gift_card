# frozen_string_literal: true

module SolidusVirtualGiftCard
  module Spree
    module GiftCardCheckoutFlow
      def define_state_machine!
        super
        state_machine.before_transition to: :confirm, do: :add_gift_card_payments
        state_machine.after_transition to: :complete, do: :leave_single_use_gift_cards_unused
      end
    end

    module OrderDecorator
      def self.prepended(base)
        base.singleton_class.prepend GiftCardCheckoutFlow
        base.class_eval do
          state_machine.before_transition to: :confirm, do: :add_gift_card_payments
          state_machine.after_transition to: :complete, do: :leave_single_use_gift_cards_unused

          has_many :gift_cards, through: :line_items
          has_many :valid_gift_card_payments, -> { gift_cards.valid }, inverse_of: :order, class_name: 'Spree::Payment', foreign_key: :order_id

          serialize :gift_card_codes, type: Array, coder: YAML
        end
      end

      def apply_gift_card_code(code)
        return false if completed?

        normalized = ::Spree::RedemptionCodeGenerator.format_redemption_code_for_lookup(code.to_s)
        card = ::Spree::VirtualGiftCard.find_by(redemption_code: normalized, currency: currency,
          redeemable: true, redeemed_at: nil, deactivated_at: nil)
        unless card&.available? && card.amount_remaining.positive?
          errors.add(:base, I18n.t('spree.virtual_gift_card.unable_to_find'))
          return false
        end
        update(gift_card_codes: (format_redemption_codes_for_lookup + [normalized]).uniq)
      end

      def gift_card_codes
        super || []
      end

      def gift_card_match(line_item, options)
        return true unless line_item.gift_card?
        return true unless options['gift_card_details']

        line_item.gift_cards.any? do |gift_card|
          gc_detail_set = gift_card.details.stringify_keys.except('send_email_at').to_set
          options_set = options['gift_card_details'].except('send_email_at').to_set
          gc_detail_set.superset?(options_set)
        end
      end

      def send_gift_card_emails
        return unless completed? && paid? && !canceled?

        gift_cards.each do |gift_card|
          gift_card.with_lock do
            next if gift_card.deactivated? || gift_card.redeemed?
            unless gift_card.redeemable?
              units = gift_card.line_item.inventory_units
              unit = gift_card.inventory_unit || units.not_canceled.where.missing(:gift_card).first
              next if !unit && units.canceled.exists?
              gift_card.make_redeemable!(purchaser: user, inventory_unit: unit)
            end
          end
          gift_card.send_email if SolidusVirtualGiftCard::Config.send_gift_card_emails
        end
      end

      def add_gift_card_payments
        return if payments.gift_cards.checkout.empty? && matching_gift_cards.sum(&:amount_remaining).zero?

        payments.gift_cards.checkout.each(&:invalidate!)
        # Each visit to the confirm step asks again whether to leave a single-use card's rest unused.
        self.gift_card_unused_amount = nil

        # this can happen when multiple payments are present, auto_capture is
        # turned off, and one of the payments fails when the user tries to
        # complete the order, which sends the order back to the 'payment' state.
        authorized_total = payments.pending.sum(:amount)

        remaining_total = outstanding_balance - authorized_total

        if matching_gift_cards.any?
          payment_method = ::Spree::PaymentMethod::GiftCard.first

          matching_gift_cards.each do |credit|
            break if remaining_total.zero?
            next if credit.amount_remaining.zero?

            amount_to_take = [credit.amount_remaining, remaining_total].min
            payments.create!(source: credit,
              payment_method:,
              amount: amount_to_take,
              state: 'checkout',
              response_code: credit.generate_authorization_code)
            remaining_total -= amount_to_take
          end
        end

        other_payments = payments.checkout.not_gift_cards
        if remaining_total.zero?
          other_payments.each(&:invalidate!)
        elsif other_payments.size == 1
          other_payments.first.update!(amount: remaining_total)
        end

        payments.reset

        return unless payments.where(state: %w(checkout pending completed)).sum(:amount) != total

        errors.add(:base, I18n.t('spree.virtual_gift_card.errors.unable_to_fund')) && (return false)
      end

      def matching_gift_cards
        @matching_gift_cards = ::Spree::VirtualGiftCard
                               .where(currency:, redemption_code: format_redemption_codes_for_lookup, redeemable: true, redeemed_at: nil, deactivated_at: nil)
                               .preload(:inventory_unit, :order).select(&:available?)
                               .sort_by do |virtual_gift_card|
                                 # Single-use cards pay first; multi-use cards keep what they don't pay.
                                 [virtual_gift_card.multi_use? ? 1 : 0,
                                  format_redemption_codes_for_lookup.index(virtual_gift_card.redemption_code)]
                               end
      end

      def format_redemption_codes_for_lookup
        gift_card_codes.map do |code|
          ::Spree::RedemptionCodeGenerator.format_redemption_code_for_lookup(code)
        end
      end

      def covered_by_gift_card?
        return false if matching_gift_cards.empty?

        matching_gift_cards.sum(&:amount_remaining) >= total
      end
      alias_method :covered_by_gift_card, :covered_by_gift_card?

      def order_total_after_gift_card
        total - total_applicable_gift_card
      end

      def total_applicable_gift_card
        if can_complete? || complete?
          valid_gift_card_payments.to_a.sum(&:amount)
        else
          [total, matching_gift_cards.sum(&:amount_remaining) || 0.0].min
        end
      end

      # What the order's single-use cards would have left after paying for it. Single-use cards pay
      # first, so this is whatever they hold beyond the order total.
      def single_use_gift_card_leftover
        [matching_gift_cards.select(&:single_use?).sum(&:amount_remaining) - total, 0].max
      end

      def display_single_use_gift_card_leftover
        ::Spree::Money.new(single_use_gift_card_leftover, { currency: })
      end

      def display_total_applicable_gift_card
        ::Spree::Money.new(-total_applicable_gift_card, { currency: })
      end

      private

      # An order may leave value on a single-use card only if the customer agreed to leave exactly
      # that amount unused on the confirm step.
      def process_payments_before_complete
        leftover = single_use_gift_card_leftover
        return super if leftover.zero? || leftover == gift_card_unused_amount

        errors.add(:base, I18n.t('spree.virtual_gift_card.errors.single_use_not_spent', amount: display_single_use_gift_card_leftover))
        false
      end

      def leave_single_use_gift_cards_unused
        valid_gift_card_payments.map(&:source).uniq.select(&:single_use?).each do |card|
          card.leave_unused!(originator: self)
        end
      end

      ::Spree::Order.prepend self
    end
  end
end
