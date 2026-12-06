# frozen_string_literal: true

require 'spec_helper'

describe Spree::GiftCardMailer, type: :mailer do
  describe '#gift_card_email' do
    subject { described_class.gift_card_email(gift_card) }

    let(:gift_card) { create(:redeemable_virtual_gift_card) }

    context 'the recipient email is blank' do
      before do
        gift_card.update!(recipient_email: '')
        gift_card.line_item.order.update!(email: 'gift_card_tester@example.com')
      end

      it 'uses the email associated with the order' do
        expect(subject.to).to contain_exactly('gift_card_tester@example.com')
      end
    end

    context 'when the buyer prints the card' do
      before do
        gift_card.update!(delivery: 'purchaser', recipient_email: 'friend@example.com')
        gift_card.line_item.order.update!(email: 'buyer@example.com')
      end

      it 'sends it to the buyer' do
        expect(subject.to).to contain_exactly('buyer@example.com')
      end
    end

    it 'names the store in the subject' do
      expect(subject.subject).to eq("#{gift_card.line_item.order.store.name} Your gift card code")
    end

    it 'leaves the store out of a subject whose translation does' do
      I18n.backend.store_translations(:en, spree: { gift_card_mailer: { gift_card_email: { subject: 'Your gift card' } } })

      expect(subject.subject).to eq('Your gift card')
    ensure
      I18n.backend.reload!
    end

    it 'shows the card image in the message and attaches it when enabled' do
      stub_spree_preferences(SolidusVirtualGiftCard::Config, card_image: true)

      inline, attached = subject.attachments.partition(&:inline?)
      expect([inline, attached]).to all(contain_exactly(have_attributes(mime_type: 'image/png', filename: "gift-card-#{gift_card.formatted_redemption_code}.png")))
    end

    it 'attaches nothing by default' do
      expect(subject.attachments).to be_empty
    end
  end
end
