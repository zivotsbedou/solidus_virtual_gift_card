class AddMultiUseToGiftCards < ActiveRecord::Migration[7.0]
  def change
    add_column :spree_products, :gift_card_multi_use, :boolean, default: false, null: false
    add_column :spree_virtual_gift_cards, :multi_use, :boolean, default: false, null: false

    # Cards issued before this change could always be spent across several orders; keep that.
    up_only { execute 'UPDATE spree_virtual_gift_cards SET multi_use = TRUE' }
  end
end
