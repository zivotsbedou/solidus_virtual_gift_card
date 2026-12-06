# frozen_string_literal: true

module Spree
  module Admin
    class GiftCardTemplatesController < ResourceController
      # L and 0 are not in the code alphabet, so the sample never matches a real card.
      SAMPLE_CODE = 'SAMPLE00'
      SAMPLE_AMOUNT = 1500
      SAMPLE_TEXTS = %i[recipient_name purchaser_name gift_message].freeze
      helper_method :sample_texts

      # The card drawn with sample details on the template, with the unsaved layout and the sample
      # texts staff typed in the editor.
      def preview
        layout = params.dig(:gift_card_template, :layout)
        @object.layout = layout if layout
        @object.restore_attributes if @object.invalid?
        sample = Spree::VirtualGiftCard.new(
          currency: current_store&.default_currency.presence || Spree::Config.currency, redemption_code: SAMPLE_CODE,
          **sample_texts
        )
        response.headers['Cache-Control'] = 'no-store'
        send_data SolidusVirtualGiftCard::Config.card_image_class.new(sample, template: @object).to_png, type: 'image/png', disposition: 'inline'
      end

      private

      # The sample amount and texts, as typed in the editor or the defaults; an empty text stays empty.
      def sample_texts
        typed = params.fetch(:sample, {}).permit(:amount, *SAMPLE_TEXTS)
        amount = typed[:amount].to_d
        texts = SAMPLE_TEXTS.to_h do |field|
          [field, typed.fetch(field) { t(field, scope: 'spree.admin.gift_card_templates.sample') }.to_s.first(1000)]
        end
        { amount: amount.positive? ? amount.round(2) : SAMPLE_AMOUNT, **texts }
      end

      def collection
        super.order(:name)
      end

      def permitted_resource_params
        params.require(:gift_card_template).permit(:name, :background, :layout)
      end

      def location_after_save
        edit_admin_gift_card_template_path(@object)
      end
    end
  end
end
