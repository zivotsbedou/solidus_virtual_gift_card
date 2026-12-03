require 'spec_helper'

RSpec.describe 'Single-use gift cards' do
  let(:method) { create(:gift_card_payment_method) }
  let(:card) { create(:redeemable_virtual_gift_card, :single_use, amount: 500) }

  # Each payment attempt loads the card afresh, as Solidus does for each request.
  def purchase(amount) = method.purchase(amount * 100, Spree::VirtualGiftCard.find(card.id), currency: card.currency)

  it 'records only part of its own balance as unused, and only when single-use' do
    expect(card.record_unused(BigDecimal(500))).to be(false)
    expect(card.record_unused(BigDecimal(100))).to be_truthy
    expect(card.reload.amount_remaining).to eq(400)
    expect(card.cancel_unused(BigDecimal(100))).to be_truthy
    expect(card.reload.amount_remaining).to eq(500)
    card.update!(multi_use: true)
    expect(card.record_unused(BigDecimal(100))).to be(false)
  end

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

    def complete_payments = order.send(:process_payments_before_complete)

    it 'completes only once the customer agrees to leave the rest of the card unused' do
      shortfall = 500 - order.total
      expect(order.gift_card_single_use_shortfall).to eq(shortfall)
      order.add_gift_card_payments
      expect(complete_payments).to be(false)
      expect(order.errors.full_messages.join).to include('spent in full')
      expect(card.reload.amount_remaining).to eq(500)

      order.errors.clear
      order.update!(gift_card_unused_amount: shortfall)
      expect(complete_payments).to be(true)
      card.reload
      expect(card.amount_used).to eq(order.total)
      expect(card.amount_unused).to eq(shortfall)
      expect(card.amount_remaining).to eq(0)
      expect(card.events.find_by(action: 'unused')).to have_attributes(amount: shortfall, originator: order)
    end

    it 'refuses an unused amount that does not match what the card would keep' do
      order.add_gift_card_payments
      order.update!(gift_card_unused_amount: 1)
      expect(complete_payments).to be(false)
      expect(card.reload.amount_remaining).to eq(500)
    end

    it 'restores the unused amount when the payments fail' do
      order.add_gift_card_payments
      order.update!(gift_card_unused_amount: 500 - order.total)
      order.update_column(:state, 'confirm')
      allow(order).to receive(:process_payments!).and_return(false)
      expect(complete_payments).to be(false)
      card.reload
      expect(card.amount_unused).to eq(0)
      expect(card.amount_remaining).to eq(500)
      expect(card.events.where(action: %w[unused unused_cancel]).count).to eq(2)
    end

    it 'gives the whole card back, unused amount included, when the order is refunded' do
      order.add_gift_card_payments
      order.update!(gift_card_unused_amount: 500 - order.total)
      complete_payments
      payment = order.payments.gift_cards.completed.sole
      expect(method.credit((order.total * 100).to_i, payment.response_code, currency: card.currency)).to be_success
      card.reload
      expect(card.amount_unused).to eq(0)
      expect(card.amount_remaining).to eq(500)
    end

    it 'lets a multi-use card pay part of its balance' do
      card.update!(multi_use: true)
      expect(order.gift_card_single_use_shortfall).to eq(0)
      expect(order.add_gift_card_payments).not_to be(false)
      expect(order.payments.gift_cards.checkout.sum(:amount)).to eq(order.total)
    end

    it 'drops the consent to leave value unused once the order spends the card in full' do
      order.update!(gift_card_unused_amount: 500 - order.total)
      card.update!(amount: order.total)
      order.add_gift_card_payments
      expect(complete_payments).to be(true)
      expect(order.gift_card_unused_amount).to be_nil
      expect(card.reload.amount_unused).to eq(0)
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
