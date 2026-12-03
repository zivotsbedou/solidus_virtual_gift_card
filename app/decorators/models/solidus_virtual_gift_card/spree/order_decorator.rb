# frozen_string_literal: true

module SolidusVirtualGiftCard
  module Spree
    module GiftCardCheckoutFlow
      def define_state_machine!
        super
        state_machine.before_transition to: :confirm, do: :add_gift_card_payments
      end
    end

    module OrderDecorator
      def self.prepended(base)
        base.singleton_class.prepend GiftCardCheckoutFlow
        base.class_eval do
          state_machine.before_transition to: :confirm, do: :add_gift_card_payments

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
        unless card && card.amount_remaining.positive?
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
              unit = gift_card.line_item.inventory_units.detect { |item| item.gift_card.nil? }
              gift_card.make_redeemable!(purchaser: user, inventory_unit: unit)
            end
          end
          gift_card.send_email if SolidusVirtualGiftCard::Config.send_gift_card_emails
        end
      end

      def add_gift_card_payments
        return if payments.gift_cards.checkout.empty? && matching_gift_cards.sum(&:amount_remaining).zero?

        payments.gift_cards.checkout.each(&:invalidate!)

        # this can happen when multiple payments are present, auto_capture is
        # turned off, and one of the payments fails when the user tries to
        # complete the order, which sends the order back to the 'payment' state.
        authorized_total = payments.pending.sum(:amount)

        remaining_total = outstanding_balance - authorized_total

        payment_method = ::Spree::PaymentMethod::GiftCard.first
        gift_card_allocation(remaining_total).each do |credit, amount_to_take|
          payments.create!(source: credit,
            payment_method:,
            amount: amount_to_take,
            state: 'checkout',
            response_code: credit.generate_authorization_code)
          remaining_total -= amount_to_take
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
                               .sort_by do |virtual_gift_card|
                                 # Single-use cards go first so multi-use cards, which keep
                                 # their balance, cover the rest.
                                 [virtual_gift_card.single_use? ? 0 : 1,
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

      # What each applied card pays towards the given total: single-use cards first, then in the
      # order the codes were entered.
      def gift_card_allocation(order_total = total)
        remaining_total = order_total
        matching_gift_cards.filter_map do |card|
          taken = [card.amount_remaining, remaining_total].min
          next unless taken.positive?

          remaining_total -= taken
          [card, taken]
        end
      end

      # What this order would leave on its single-use cards. Such a card pays one order with its
      # whole balance, so the order completes only once it costs that much more or the customer
      # agrees on the confirm step to leave exactly this amount unused (gift_card_unused_amount).
      def gift_card_single_use_shortfall
        gift_card_allocation.sum { |card, taken| card.single_use? ? card.amount_remaining - taken : 0 }
      end

      def display_gift_card_single_use_shortfall
        ::Spree::Money.new(gift_card_single_use_shortfall, { currency: })
      end

      def display_total_applicable_gift_card
        ::Spree::Money.new(-total_applicable_gift_card, { currency: })
      end

      private

      # Runs where Solidus processes payments on completion. A single-use card's payment must spend
      # its whole balance, so the amount the customer agreed to leave unused is recorded on the card
      # first and restored if the payments fail.
      def process_payments_before_complete
        leftovers = single_use_gift_card_leftovers
        if leftovers.empty?
          # The order now spends its cards in full, so an earlier consent to leave value unused no longer applies.
          self.gift_card_unused_amount = nil
          return super
        end

        if gift_card_unused_amount.to_d != leftovers.sum { |_card, leftover| leftover }
          errors.add(:base, I18n.t('spree.virtual_gift_card.errors.single_use_not_spent',
            amount: ::Spree::Money.new(leftovers.sum { |_card, leftover| leftover }, currency:)))
          return false
        end

        recorded = leftovers.select { |card, leftover| card.record_unused(leftover, originator: self) }
        return true if recorded.size == leftovers.size && super

        recorded.each { |card, leftover| card.cancel_unused(leftover, originator: self) }
        false
      end

      # What this order's single-use card payments leave on their cards.
      def single_use_gift_card_leftovers
        payments.gift_cards.checkout.includes(:source).filter_map do |payment|
          card = payment.source
          leftover = card.amount_remaining - payment.amount
          [card, leftover] if card.single_use? && leftover.positive?
        end
      end

      ::Spree::Order.prepend self
    end
  end
end
