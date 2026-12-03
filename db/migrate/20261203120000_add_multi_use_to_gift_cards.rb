class AddMultiUseToGiftCards < ActiveRecord::Migration[7.0]
  def up
    add_column :spree_products, :gift_card_multi_use, :boolean, default: false, null: false
    add_column :spree_virtual_gift_cards, :multi_use, :boolean, default: false, null: false
    add_column :spree_virtual_gift_cards, :amount_waived, :decimal, precision: 10, scale: 2, default: 0, null: false
    add_column :spree_orders, :gift_card_waived_amount, :decimal, precision: 10, scale: 2

    # Cards issued before this change could always be spent across several orders; keep that.
    execute 'UPDATE spree_virtual_gift_cards SET multi_use = TRUE'
  end

  def down
    remove_column :spree_orders, :gift_card_waived_amount
    remove_column :spree_virtual_gift_cards, :amount_waived
    remove_column :spree_virtual_gift_cards, :multi_use
    remove_column :spree_products, :gift_card_multi_use
  end
end
