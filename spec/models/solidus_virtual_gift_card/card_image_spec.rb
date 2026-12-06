# frozen_string_literal: true

require 'spec_helper'
require 'vips'

describe SolidusVirtualGiftCard::CardImage do
  let(:gift_card) { create(:redeemable_virtual_gift_card, amount: 500, recipient_name: 'Ron', purchaser_name: 'Harry') }

  def decode(png)
    Vips::Image.new_from_buffer(png, '')
  end

  it 'draws the details on a plain card of the configured size' do
    image = decode(described_class.new(gift_card).to_png)

    expect([image.width, image.height]).to eq([1748, 1240])
    expect(image.min).to be < 100 # dark text on the white card
  end

  it 'draws on the gift card product image' do
    background = Vips::Image.black(800, 600).new_from_image([10, 120, 200]).copy(interpretation: :srgb)
    upload = Rack::Test::UploadedFile.new(StringIO.new(background.write_to_buffer('.png')), 'image/png', original_filename: 'card.png')
    gift_card.line_item.variant.images.create!(attachment: upload)

    image = decode(described_class.new(gift_card).to_png)

    expect([image.width, image.height]).to eq([800, 600])
    expect(image.getpoint(5, 5).map(&:round)).to eq([10, 120, 200])
  end

  context 'with a template' do
    let(:layout) do
      { amount: { x: 0.1, y: 0.1, width: 0.8, size: 0.2, color: '#ffffff' },
        code: { x: 0.1, y: 0.4, width: 0.8, height: 0.12, size: 0.1, color: [255, 255, 255], align: :centre },
        qr: { x: 0.7, y: 0.6, size: 0.3 } }
    end

    before do
      background = Vips::Image.black(600, 400).new_from_image([45, 49, 66]).copy(interpretation: :srgb)
      template = Spree::GiftCardTemplate.create!(name: 'Dark')
      template.background.attach(io: StringIO.new(background.write_to_buffer('.png')), filename: 'dark.png', content_type: 'image/png')
      gift_card.line_item.variant.update!(gift_card_template: template)
      allow(SolidusVirtualGiftCard::Config).to receive(:card_image_layout).and_return(layout)
    end

    it 'draws the fields in their colours on the template artwork' do
      image = decode(described_class.new(gift_card).to_png)

      expect([image.width, image.height]).to eq([600, 400])
      expect(image.getpoint(2, 2).map(&:round)).to eq([45, 49, 66])
      expect(image.extract_area(0, 0, 600, 360).max).to eq(255) # white text on the dark card
    end

    it 'draws the QR code only with a URL' do
      plain = decode(described_class.new(gift_card).to_png).extract_area(420, 240, 120, 120)
      allow(SolidusVirtualGiftCard::Config).to receive(:card_qr_url).and_return(->(card) { "https://shop.test/poukaz/#{card.redemption_code}" })
      with_qr = decode(described_class.new(gift_card).to_png).extract_area(420, 240, 120, 120)

      expect((plain - [45, 49, 66]).abs.max).to eq(0)
      expect(with_qr.max).to eq(255)
      expect((with_qr - [45, 49, 66]).abs.min).to eq(0)
    end
  end

  it 'leaves out the code and QR code of a card without a code' do
    allow(SolidusVirtualGiftCard::Config).to receive(:card_qr_url).and_return(->(card) { "https://shop.test/poukaz/#{card.redemption_code.presence || raise}" })

    expect { described_class.new(Spree::VirtualGiftCard.new(amount: 500, currency: 'USD')).to_png }.not_to raise_error
  end

  it 'draws the amount and its currency apart, the amount aligned right so it grows leftwards' do
    allow(SolidusVirtualGiftCard::Config).to receive(:card_image_layout).and_return(
      amount: { x: 0.1, y: 0.1, width: 0.5, size: 0.2, align: 'high' },
      currency: { x: 0.7, y: 0.1, width: 0.2, size: 0.1 }
    )
    # First and last inked column between two x positions.
    inked = lambda do |amount, columns|
      gift_card.amount = amount
      sums, = (decode(described_class.new(gift_card).to_png).colourspace(:b_w) < 128).project
      columns.select { |x| sums.getpoint(x, 0).first.positive? }.minmax
    end

    short = inked.call(5, 0...1049)
    long = inked.call(15_000, 0...1049)

    expect(long.first).to be < short.first
    expect(long.last).to be_within(20).of(short.last)
    expect(inked.call(5, 1049...1748)).to all(be >= 1223) # the currency, in its own box
  end

  context 'with an amount in a narrow box' do
    before do
      allow(SolidusVirtualGiftCard::Config).to receive(:card_image_layout).and_return(
        amount: { x: 0.1, y: 0.1, width: 0.3, size: 0.2, align: 'high' }
      )
    end

    # Inked columns and rows of the card.
    def ink(amount)
      gift_card.amount = amount
      columns, rows = (decode(described_class.new(gift_card).to_png).colourspace(:b_w) < 128).project
      [(0...columns.width).select { |x| columns.getpoint(x, 0).first.positive? }.minmax,
       (0...rows.height).select { |y| rows.getpoint(0, y).first.positive? }.minmax]
    end

    it 'shrinks a long amount into its box on one line, on the same baseline' do
      allow(SolidusVirtualGiftCard::Config).to receive(:card_amount_thousands_separator).and_return(' ') # no descender
      short_columns, short_rows = ink(5)
      long_columns, long_rows = ink(20_000)

      expect(long_columns.first).to be >= 174 # the box's left edge
      expect(long_columns.last).to be_within(20).of(short_columns.last)
      expect(long_rows.last).to be_within(5).of(short_rows.last)
    end

    it 'sets thousands apart with the configured separator' do
      widths = ["\u2003", "\u2006"].map do |separator| # em space, six-per-em space
        allow(SolidusVirtualGiftCard::Config).to receive(:card_amount_thousands_separator).and_return(separator)
        columns, = ink(1_500)
        columns.last - columns.first
      end

      expect(widths.last).to be < widths.first
    end
  end

  it 'carries the currency right after an amount aligned left' do
    allow(SolidusVirtualGiftCard::Config).to receive(:card_image_layout).and_return(
      amount: { x: 0.1, y: 0.1, width: 0.8, size: 0.2 },
      currency: { x: 0.9, y: 0.5, width: 0.05, size: 0.1 }
    )
    inked = lambda do |amount|
      gift_card.amount = amount
      columns, rows = (decode(described_class.new(gift_card).to_png).colourspace(:b_w) < 128).project
      [(0...columns.width).select { |x| columns.getpoint(x, 0).first.positive? }.minmax,
       (0...rows.height).select { |y| rows.getpoint(0, y).first.positive? }.max]
    end

    (short_first, short_last), short_bottom = inked.call(5)
    (long_first, long_last), = inked.call(500)

    expect(long_first).to be_within(20).of(short_first) # both start at the box's left edge
    expect(long_last).to be > short_last # the currency moves along
    expect(short_bottom).to be < 620 # nothing in the currency's own box
  end

  it 'keeps the currency in its own box when the amount is set not to carry it' do
    allow(SolidusVirtualGiftCard::Config).to receive(:card_image_layout).and_return(
      amount: { x: 0.1, y: 0.1, width: 0.8, size: 0.2, currency_after: false },
      currency: { x: 0.85, y: 0.6, width: 0.1, size: 0.1 }
    )
    rows = (decode(described_class.new(gift_card).to_png).colourspace(:b_w) < 128).project.last

    expect((0...rows.height).select { |y| rows.getpoint(0, y).first.positive? }.max).to be > 744 # the currency, in its own box
  end

  it 'lets the amount carry its currency whatever its alignment' do
    expect(described_class.currency_after?(align: 'high', currency_after: true)).to be(true)
    expect(described_class.currency_after?(align: 'low', currency_after: false)).to be(false)
    expect(described_class.currency_after?(align: 'high')).to be(false)
    expect(described_class.currency_after?({})).to be(true)
  end

  it 'leaves out hidden fields' do
    allow(SolidusVirtualGiftCard::Config).to receive(:card_image_layout).and_return(
      gift_message: { x: 0.1, y: 0.1, width: 0.8, size: 0.2, hidden: true }
    )
    gift_card.update!(gift_message: 'Happy birthday')

    expect(decode(described_class.new(gift_card).to_png).min).to eq(255)
  end

  it 'leaves out empty fields' do
    gift_card.update!(recipient_name: nil, purchaser_name: nil, gift_message: nil)

    expect { described_class.new(gift_card).to_png }.not_to raise_error
  end

  it 'places fields where the template layout puts them' do
    template = Spree::GiftCardTemplate.create!(name: 'Moved', layout: { amount: { x: 0.5, y: 0.5, color: '#ff0000' } })
    gift_card.line_item.variant.update!(gift_card_template: template)
    allow(SolidusVirtualGiftCard::Config).to receive(:card_image_layout).and_return(amount: { x: 0.05, y: 0.05, width: 0.4, size: 0.1 })

    image = decode(described_class.new(gift_card).to_png)

    expect(image.extract_area(0, 0, 800, 560).min).to eq(255) # nothing left in the default spot
    expect(image.extract_area(874, 620, 700, 200).min).to be < 100
  end

  it 'keeps the template the card was bought with' do
    bought = Spree::GiftCardTemplate.create!(name: 'Bought', layout: { amount: { x: 0.5, y: 0.5, color: '#ff0000' } })
    gift_card.update!(gift_card_template: bought)
    gift_card.line_item.variant.update!(gift_card_template: Spree::GiftCardTemplate.create!(name: 'Later'))
    allow(SolidusVirtualGiftCard::Config).to receive(:card_image_layout).and_return(amount: { x: 0.05, y: 0.05, width: 0.4, size: 0.1 })

    image = decode(described_class.new(gift_card).to_png)

    expect(image.extract_area(874, 620, 700, 200).min).to be < 100
  end
end
