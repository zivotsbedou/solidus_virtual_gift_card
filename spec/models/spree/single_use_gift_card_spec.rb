require 'spec_helper'

RSpec.describe 'Single-use gift cards' do
  let!(:payment_method) { create(:gift_card_payment_method) }
  let(:card) { create(:redeemable_virtual_gift_card, :single_use, amount: 500) }

  it 'takes the setting from the product when the card is bought' do
    product = create(:product, gift_card: true, gift_card_multi_use: true)
    order = create(:order)
    order.contents.add(product.master, 1)
    expect(order.gift_cards.sole).to be_multi_use

    product.update!(gift_card_multi_use: false)
    order = create(:order)
    order.contents.add(product.master, 1)
    expect(order.gift_cards.sole).to be_single_use
  end

  describe 'at checkout' do
    let(:order) do
      create(:order_with_line_items, line_items_price: 100, line_items_count: 1, shipment_cost: 0,
        currency: card.currency, state: 'confirm', gift_card_codes: [card.redemption_code])
    end
    let(:leftover) { 500 - order.total }

    before do
      order.recalculate
      order.add_gift_card_payments
    end

    it 'does not complete while the card would keep a balance' do
      expect(order.single_use_gift_card_leftover).to eq(leftover)
      expect(order.complete).to be(false)
      expect(order.errors.full_messages.join).to include('spent in full')
      expect(card.reload.amount_remaining).to eq(500)
    end

    it 'refuses consent to leave a different amount unused' do
      order.gift_card_unused_amount = leftover - 1
      expect(order.complete).to be(false)
      expect(card.reload.amount_remaining).to eq(500)
    end

    it 'completes once the customer agrees to leave the rest unused' do
      order.gift_card_unused_amount = leftover
      expect(order.complete).to be(true)

      card.reload
      expect(card).to have_attributes(amount_used: order.total, amount_unused: leftover, amount_remaining: 0)
      expect(card.events.find_by(action: 'unused')).to have_attributes(amount: leftover, originator: order)
    end

    it 'asks again whenever the customer comes back to the confirm step' do
      order.update!(gift_card_unused_amount: leftover)
      order.add_gift_card_payments
      expect(order.gift_card_unused_amount).to be_nil
    end

    it 'gives the whole card back when the order is refunded' do
      order.gift_card_unused_amount = leftover
      order.complete!
      payment = order.payments.gift_cards.completed.sole
      expect(payment_method.credit((order.total * 100).to_i, payment.response_code, currency: card.currency)).to be_success
      expect(card.reload).to have_attributes(amount_unused: 0, amount_remaining: 500)
    end

    it 'keeps what a multi-use card does not pay' do
      card.update!(multi_use: true)
      order.add_gift_card_payments
      expect(order.single_use_gift_card_leftover).to eq(0)
      expect(order.complete).to be(true)
      expect(card.reload.amount_remaining).to eq(leftover)
    end

    it 'charges single-use cards before multi-use ones' do
      multi = create(:redeemable_virtual_gift_card, amount: 500)
      card.update!(amount: 50)
      order.update!(gift_card_codes: [multi.redemption_code, card.redemption_code])
      order.add_gift_card_payments
      expect(order.single_use_gift_card_leftover).to eq(0)
      expect(order.payments.gift_cards.checkout.to_h { |payment| [payment.source, payment.amount] }).to eq(card => 50, multi => order.total - 50)
    end
  end
end
