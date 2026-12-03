# frozen_string_literal: true

Rails.application.config.to_prepare do
  %i[gift_card gift_card_open_amount gift_card_multi_use gift_card_template_id].each do |attribute|
    Spree::PermittedAttributes.product_attributes << attribute unless Spree::PermittedAttributes.product_attributes.include?(attribute)
  end
  # The customer's consent, on the confirm step, to leave unused what an order does not spend of a single-use card.
  Spree::PermittedAttributes.checkout_confirm_attributes << :gift_card_unused_amount unless Spree::PermittedAttributes.checkout_confirm_attributes.include?(:gift_card_unused_amount)
  Spree::PermittedAttributes.variant_attributes << :gift_card_template_id unless Spree::PermittedAttributes.variant_attributes.include?(:gift_card_template_id)
  Spree::PermittedAttributes.line_item_attributes << { options: [gift_card_details: [:recipient_name, :recipient_email, :gift_message, :purchaser_name, :send_email_at, :amount, :delivery]] }
  if Spree::Config.respond_to?(:line_item_comparison_hooks)
    Spree::Config.line_item_comparison_hooks << 'gift_card_match'
  else
    Spree::Order.line_item_comparison_hooks.add('gift_card_match')
  end
end
