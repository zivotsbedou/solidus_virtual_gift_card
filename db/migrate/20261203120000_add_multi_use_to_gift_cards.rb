class AddMultiUseToGiftCards < ActiveRecord::Migration[7.0]
  def up
    add_column :spree_products, :gift_card_multi_use, :boolean, default: false, null: false
    add_column :spree_virtual_gift_cards, :multi_use, :boolean, default: false, null: false
    add_column :spree_virtual_gift_cards, :amount_forfeited, :decimal, precision: 10, scale: 2, default: 0, null: false

    # Cards issued before this change could always be spent across several orders; keep that.
    execute 'UPDATE spree_virtual_gift_cards SET multi_use = TRUE'
  end

  def down
    remove_column :spree_virtual_gift_cards, :amount_forfeited
    remove_column :spree_virtual_gift_cards, :multi_use
    remove_column :spree_products, :gift_card_multi_use
  end
end
