require 'spec_helper'

RSpec.describe 'Single-use gift cards' do
  let(:method) { create(:gift_card_payment_method) }
  let(:card) { create(:redeemable_virtual_gift_card, :single_use, amount: 500) }

  def purchase(amount) = method.purchase(amount * 100, card.reload, currency: card.currency)

  it 'forfeits what the first order leaves on the card' do
    expect(purchase(200)).to be_success
    card.reload
    expect(card.amount_remaining).to eq(0)
    expect(card.amount_forfeited).to eq(300)
    expect(purchase(100)).not_to be_success
  end

  it 'spends the whole card in one order' do
    expect(purchase(500)).to be_success
    expect(card.reload.amount_forfeited).to eq(0)
    expect(card.amount_remaining).to eq(0)
  end

  it 'gives the whole card back when its order is fully refunded' do
    response = purchase(200)
    expect(method.credit(20000, response.authorization, currency: card.currency)).to be_success
    card.reload
    expect(card.amount_forfeited).to eq(0)
    expect(card.amount_remaining).to eq(500)
  end

  it 'makes only the refunded part spendable after a partial refund' do
    response = purchase(200)
    expect(method.credit(5000, response.authorization, currency: card.currency)).to be_success
    expect(card.reload.amount_remaining).to eq(50)
    expect(method.credit(15000, response.authorization, currency: card.currency)).to be_success
    expect(card.reload.amount_remaining).to eq(500)
  end

  it 'refuses a second reservation while one order holds the card' do
    expect(method.authorize(10000, card, currency: card.currency)).to be_success
    expect(method.authorize(10000, card.reload, currency: card.currency)).not_to be_success
  end

  it 'gives the whole card back when its reservation is voided' do
    response = method.authorize(10000, card, currency: card.currency)
    expect(method.void(response.authorization)).to be_success
    expect(card.reload.amount_remaining).to eq(500)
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

  it 'tells the customer what the order would forfeit' do
    order = create(:order_with_line_items, line_items_price: 100, line_items_count: 1, shipment_cost: 0, currency: card.currency)
    order.recalculate
    order.update!(gift_card_codes: [card.redemption_code])
    expect(order.gift_card_amount_forfeited).to eq(500 - order.total)

    card.update!(multi_use: true)
    expect(order.gift_card_amount_forfeited).to eq(0)
  end
end
