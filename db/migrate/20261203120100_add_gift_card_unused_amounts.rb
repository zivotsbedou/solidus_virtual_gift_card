class AddGiftCardUnusedAmounts < ActiveRecord::Migration[7.0]
  def change
    # What single-use cards were left with unused, and what an order's customer agreed to leave unused.
    add_column :spree_virtual_gift_cards, :amount_unused, :decimal, precision: 10, scale: 2, default: 0, null: false
    add_column :spree_orders, :gift_card_unused_amount, :decimal, precision: 10, scale: 2
  end
end
