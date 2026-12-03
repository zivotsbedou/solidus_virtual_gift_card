class AddGiftCardWaivers < ActiveRecord::Migration[7.0]
  def change
    # What customers gave up on single-use cards, and what an order's customer agreed to give up.
    add_column :spree_virtual_gift_cards, :amount_waived, :decimal, precision: 10, scale: 2, default: 0, null: false
    add_column :spree_orders, :gift_card_waived_amount, :decimal, precision: 10, scale: 2
  end
end
