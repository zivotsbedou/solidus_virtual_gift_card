# frozen_string_literal: true

class Spree::GiftCardMailer < Spree::BaseMailer
  def gift_card_email(gift_card)
    @gift_card = gift_card.respond_to?(:id) ? gift_card : Spree::VirtualGiftCard.find(gift_card)
    return if @gift_card.deactivated? || @gift_card.purchase_canceled?

    @order = @gift_card.line_item.order

    store = @order.store
    subject = I18n.t('spree.gift_card_mailer.gift_card_email.subject', store: store.name)

    if SolidusVirtualGiftCard::Config.card_image
      card = SolidusVirtualGiftCard::Config.card_image_class.new(@gift_card)
      png = card.to_png
      # Shown in the message, and attached as well so it can be saved and printed.
      attachments.inline[card.filename] = { mime_type: 'image/png', content: png }
      @card_image = attachments[card.filename]
      attachments[card.filename] = { mime_type: 'image/png', content: png }
    end

    mail(to: @gift_card.delivery_email, from: from_address(store), subject: subject)
  end
end
