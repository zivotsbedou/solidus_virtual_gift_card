# frozen_string_literal: true

module SolidusVirtualGiftCard
  # Draws a gift card's details onto its variant's template (or the variant's image, or a plain card) as a PNG.
  #
  # Each card_image_layout field is a text field, or :qr for the redemption QR code, drawn in its
  # color on its background. A colour is [r, g, b] or "#rrggbb". A hidden field is left out.
  class CardImage
    # template: draws on that template instead of the card's variant's, as previews do.
    def initialize(gift_card, config: SolidusVirtualGiftCard::Config, template: nil)
      @gift_card = gift_card
      @variant = gift_card.line_item&.variant
      @template = template || gift_card.gift_card_template || @variant&.gift_card_template
      @config = config
    end

    def to_png
      require 'vips'

      layout = @template ? @template.card_layout(@config.card_image_layout) : @config.card_image_layout
      fields = layout.reject { |_field, style| style[:hidden] }.transform_keys(&:to_sym)
      currency = fields.delete(:currency) if fields[:amount] && self.class.currency_after?(fields[:amount])
      canvas = fields.reduce(background) do |image, (field, style)|
        case field
        when :qr then draw_qr(image, style)
        when :amount then draw_amount(image, style, currency)
        else draw_field(image, field, style)
        end
      end
      canvas.write_to_buffer('.png')
    end

    # Whether the amount carries its currency right after it (the currency's own box then only lends
    # its font, size and colour). Without the setting, an amount not aligned right carries it.
    def self.currency_after?(amount_style)
      amount_style.fetch(:currency_after) { amount_style.fetch(:align, :low).to_sym != :high }
    end

    def filename
      "#{I18n.t('solidus_virtual_gift_card.card_image.filename')}-#{@gift_card.formatted_redemption_code}.png"
    end

    private

    def background
      return opaque(Vips::Image.new_from_buffer(@template.background.download, '')) if @template&.background&.attached?

      image = @variant && ::Spree::Config.variant_gallery_class.new(@variant).images.first
      return opaque(Vips::Image.new_from_buffer(image.attachment.download, '')) if image

      width, height = @config.card_image_size
      Vips::Image.black(width, height).new_from_image(@config.card_image_background).copy(interpretation: :srgb)
    end

    def draw_field(image, field, style)
      markup = markup_for(field)
      markup.blank? ? image : draw(image, style) { markup }
    end

    # The amount on one line, followed on its baseline by the currency in the currency's font and size.
    def draw_amount(image, style, currency)
      draw(image, style, one_line: true) do |scale|
        next markup_for(:amount) unless currency

        font = "#{currency.fetch(:font, 'sans')} #{(currency.fetch(:size) * image.height * scale).round}"
        "#{markup_for(:amount)}<span font=\"#{ERB::Util.html_escape(font)}\">\u200A#{markup_for(:currency)}</span>" # a hair space, as the artwork sets it
      end
    end

    # Pango markup, with customer-entered text escaped.
    def markup_for(field)
      value = case field
              when :amount then money.format(symbol: false, **{ thousands_separator: @config.card_amount_thousands_separator }.compact)
              when :currency then money.currency.symbol
              when :code then @gift_card.formatted_redemption_code
              else @gift_card.public_send(field)
              end
      ERB::Util.html_escape(I18n.t("solidus_virtual_gift_card.card_image.#{field}", value: value)) if value.present?
    end

    def money
      ::Spree::Money.new(@gift_card.amount, currency: @gift_card.currency)
    end

    # A field is a box: text wraps at its width, aligns within it (left by default), and is cut at its height.
    # A one-line field never wraps: when too wide it shrinks to the box width, keeping its baseline.
    # The block gives the markup at a scale of its font sizes.
    def draw(image, style, one_line: false)
      align = style.fetch(:align, :low).to_sym
      width = (style.fetch(:width) * image.width).round
      size = (style.fetch(:size) * image.height).round
      mask = text(yield(1), style, size, width: one_line ? nil : width, align: align)
      y = (style.fetch(:y) * image.height).round
      if one_line && mask.width > width
        scale = width.fdiv(mask.width)
        fitted = text(yield(scale), style, (size * scale).floor, align: align)
        y += mask.height - fitted.height
        mask = fitted
      end
      height = style[:height] && (style[:height] * image.height).round
      mask = mask.crop(0, 0, mask.width, height) if height && mask.height > height
      x = (style.fetch(:x) * image.width).round
      x += { low: 0, centre: (width - mask.width) / 2, high: width - mask.width }.fetch(align)
      ink = mask.new_from_image(color(style.fetch(:color, [33, 33, 33]))).copy(interpretation: :srgb).bandjoin(mask)
      opaque(image.bandjoin(255).composite2(ink, :over, x: x, y: y))
    end

    def text(markup, style, size, align:, width: nil)
      Vips::Image.text(
        markup,
        font: "#{style.fetch(:font, 'sans')} #{size}",
        fontfile: style[:fontfile],
        align: align,
        dpi: 72,
        **(width ? { width: width, wrap: :word } : {})
      )
    end

    def color(value)
      value.is_a?(String) ? value.delete('#').scan(/../).map(&:hex) : value
    end

    # A code with a quiet zone in its background colour, so phones read it on any artwork.
    def draw_qr(image, style)
      return image if @gift_card.redemption_code.blank?

      url = @config.card_qr_url&.call(@gift_card)
      return image if url.blank?

      require 'rqrcode'
      modules = RQRCode::QRCode.new(url, level: :m).modules
      quiet = 2
      cells = modules.size + (2 * quiet)
      rows = Array.new(cells) do |row|
        Array.new(cells) do |column|
          inside = (row - quiet).between?(0, modules.size - 1) && (column - quiet).between?(0, modules.size - 1)
          inside && modules[row - quiet][column - quiet] ? 0 : 255
        end
      end
      size = (style.fetch(:size) * image.height).round
      code = Vips::Image.new_from_array(rows).cast(:uchar).resize(size.to_f / cells, kernel: :nearest)
      code = (code > 127).ifthenelse(color(style.fetch(:background, [255, 255, 255])), color(style.fetch(:color, [45, 49, 66])))
      code = code.cast(:uchar).copy(interpretation: :srgb)
      opaque(image.bandjoin(255).composite2(code.bandjoin(255), :over, x: (style.fetch(:x) * image.width).round,
                                                                        y: (style.fetch(:y) * image.height).round))
    end

    # Three 8-bit sRGB bands, so every field composites the same way.
    def opaque(image)
      image = image.colourspace(:srgb)
      image = image.flatten(background: @config.card_image_background) if image.has_alpha?
      image.cast(:uchar)
    end
  end
end
