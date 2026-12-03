require 'spec_helper'

RSpec.describe 'Single-use gift cards' do
  let(:method) { create(:gift_card_payment_method) }
  let(:card) { create(:redeemable_virtual_gift_card, :single_use, amount: 500) }

  def purchase(amount) = method.purchase(amount * 100, card.reload, currency: card.currency)

  it 'refuses to pay part of its balance' do
    expect(purchase(200)).not_to be_success
    expect(card.reload.amount_remaining).to eq(500)
  end

  it 'pays its whole balance in one payment' do
    expect(purchase(500)).to be_success
    expect(card.reload.amount_remaining).to eq(0)
  end

  it 'can be spent again in full after a partial refund' do
    response = purchase(500)
    expect(method.credit(5000, response.authorization, currency: card.currency)).to be_success
    expect(card.reload.amount_remaining).to eq(50)
    expect(purchase(20)).not_to be_success
    expect(purchase(50)).to be_success
  end

  it 'keeps a multi-use card balance for later orders' do
    card.update!(multi_use: true)
    expect(purchase(200)).to be_success
    expect(card.reload.amount_remaining).to eq(300)
    expect(purchase(300)).to be_success
  end

  it 'takes the setting from the product when the card is bought' do
    product = create(:product, gift_card: true, gift_card_multi_use: true)
    order = create(:order)
    order.contents.add(product.master, 1)
    expect(order.line_items.first.gift_cards.first).to be_multi_use

    product.update!(gift_card_multi_use: false)
    other = create(:order)
    other.contents.add(product.master, 1)
    expect(other.line_items.first.gift_cards.first).not_to be_multi_use
  end

  describe 'at checkout' do
    let(:order) { create(:order_with_line_items, line_items_price: 100, line_items_count: 1, shipment_cost: 0, currency: card.currency) }

    before do
      method
      order.recalculate
      order.update!(gift_card_codes: [card.redemption_code])
    end

    it 'stops the order until it costs at least the card balance' do
      expect(order.gift_card_single_use_shortfall).to eq(500 - order.total)
      expect(order.add_gift_card_payments).to be(false)
      expect(order.errors.full_messages.join).to include('spent in full')
      expect(order.payments.gift_cards.valid).to be_empty
    end

    it 'lets a multi-use card pay part of its balance' do
      card.update!(multi_use: true)
      expect(order.gift_card_single_use_shortfall).to eq(0)
      expect(order.add_gift_card_payments).not_to be(false)
      expect(order.payments.gift_cards.checkout.sum(:amount)).to eq(order.total)
    end

    it 'charges single-use cards before multi-use ones' do
      multi = create(:redeemable_virtual_gift_card, amount: 500)
      card.update!(amount: 50)
      order.update!(gift_card_codes: [multi.redemption_code, card.redemption_code])
      expect(order.gift_card_single_use_shortfall).to eq(0)
      order.add_gift_card_payments
      expect(order.payments.gift_cards.checkout.find_by(source: card).amount).to eq(50)
      expect(order.payments.gift_cards.checkout.find_by(source: multi).amount).to eq(order.total - 50)
    end
  end
end
