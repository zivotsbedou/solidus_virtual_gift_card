# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Gift card purchase cancellations' do
  let(:order) { create(:order_ready_to_ship, line_items_attributes: [{ quantity: 2 }], shipment_cost: 0) }
  let(:item) { order.line_items.sole }
  let(:card) { create(:redeemable_virtual_gift_card, line_item: item, inventory_unit: item.inventory_units.first) }
  let(:gateway) { create(:gift_card_payment_method) }
  let(:cart) { create(:order, currency: card.currency) }

  it 'invalidates only the canceled unit, including a code already in another cart' do
    sibling = create(:redeemable_virtual_gift_card, line_item: item, inventory_unit: item.inventory_units.last)
    expect(sibling.inventory_unit).not_to eq(card.inventory_unit)
    expect(cart.apply_gift_card_code(card.redemption_code)).to be(true)
    expect { order.cancellations.short_ship([card.inventory_unit]) }.not_to change(Spree::Reimbursement, :count)
    expect(card.reload).to have_attributes(redeemable: false, deactivated?: true, amount_remaining: 0)
    expect(cart.matching_gift_cards).to be_empty
    expect(cart.apply_gift_card_code(card.redemption_code)).to be(false)
    expect(sibling.reload).to be_redeemable
    expect(cart.apply_gift_card_code(sibling.redemption_code)).to be(true)
  end

  it 'invalidates the cards sold by a canceled order exactly once' do
    unissued = create(:virtual_gift_card, line_item: item)
    code = card.redemption_code
    order.cancel!
    Spree::Bus.publish(:order_canceled, order: order)
    order.send_gift_card_emails

    [card, unissued].each do |voucher|
      expect(voucher.reload).to be_deactivated
      expect(voucher.events.where(action: 'invalidate').sole.amount_remaining).to eq(0)
    end
    expect(cart.apply_gift_card_code(code)).to be(false)
    expect(unissued.redemption_code).to be_nil
  end

  it 'does not issue the canceled unit when payment or the delivery job arrives later' do
    order.update!(payment_state: 'balance_due')
    2.times { create(:virtual_gift_card, line_item: item) }
    unit = item.inventory_units.first
    order.cancellations.short_ship([unit])
    order.reload.update!(payment_state: 'paid')
    2.times { order.reload.send_gift_card_emails }

    expect(unit.reload.gift_card).to have_attributes(deactivated?: true, redemption_code: nil, sent_at: nil)
    expect(order.gift_cards.purchased.sole.inventory_unit).to eq(item.inventory_units.last)
  end

  it 'rejects historical cancellations in carts, payments, store credit and mail before reconciliation' do
    expect(cart.apply_gift_card_code(card.redemption_code)).to be(true)
    card.inventory_unit.update_column(:state, 'canceled')
    expect(cart.matching_gift_cards).to be_empty
    expect(cart.apply_gift_card_code(card.redemption_code)).to be(false)
    expect(gateway.purchase(100, card, currency: card.currency)).not_to be_success
    expect(card.redeem(create(:user))).to be(false)
    expect(card.send_email(force: true)).to be_nil
    expect { Spree::GiftCardMailer.gift_card_email(card.reload).deliver_now }.not_to change(ActionMailer::Base.deliveries, :size)
  end

  it 'blocks capture of an earlier authorization but allows the hold to be released' do
    hold = gateway.authorize(100, card, currency: card.currency)
    expect(hold).to be_success
    order.cancellations.cancel_unit(card.inventory_unit)
    expect(card.reload.cancellation_needs_review?).to be(true)
    expect(gateway.capture(100, hold.authorization, currency: card.currency)).not_to be_success
    expect(gateway.void(hold.authorization)).to be_success
    expect(card.reload).to have_attributes(amount_authorized: 0, amount_used: 0, amount_remaining: 0)
  end

  it 'preserves captured value for review and does not restore spendability on a later credit' do
    payment = gateway.purchase(100, card, currency: card.currency)
    expect(payment).to be_success
    order.cancellations.short_ship([card.inventory_unit])
    expect(card.reload).to have_attributes(amount_used: 1, amount_remaining: 0, cancellation_needs_review?: true)
    expect(card.events.where(action: 'invalidate').sole.amount).to eq(card.amount - 1)
    expect(gateway.credit(100, payment.authorization, currency: card.currency)).to be_success
    expect(card.reload.amount_remaining).to eq(0)
  end

  it 'rolls back the deactivation together with a failed cancellation' do
    unit = card.inventory_unit
    Spree::InventoryUnit.transaction do
      unit.cancel!
      expect(card.reload).to be_deactivated
      raise ActiveRecord::Rollback
    end
    expect(card.reload).to be_available
    expect(card.events.where(action: 'invalidate')).to be_empty
  end

  it 'does not reimburse an already canceled unit on a later admin deactivation' do
    order.cancellations.short_ship([card.inventory_unit])
    expect { card.deactivate }.not_to change(Spree::Reimbursement, :count)
    expect(card.events.where(action: 'invalidate').count).to eq(1)
  end
end
