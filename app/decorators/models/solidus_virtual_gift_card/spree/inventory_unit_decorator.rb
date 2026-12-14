# frozen_string_literal: true

module SolidusVirtualGiftCard
  module Spree
    module InventoryUnitDecorator
      def self.prepended(base)
        base.class_eval do
          has_one :gift_card, class_name: 'Spree::VirtualGiftCard'
          state_machine.after_transition to: :canceled, do: :invalidate_gift_card
        end
      end

      private

      def invalidate_gift_card
        # Before payment, the line's cards have not yet been assigned to units.
        card = reload_gift_card || line_item.gift_cards
          .where(inventory_unit_id: nil, redeemable: false, deactivated_at: nil).order(:id).lock.first
        card&.invalidate!(unit: self)
      end

      ::Spree::InventoryUnit.prepend self
    end
  end
end
