# frozen_string_literal: true

require 'spec_helper'
require 'rake'

RSpec.describe 'solidus_virtual_gift_card:reconcile_cancellations' do
  around do |example|
    Rake.with_application do
      Rake::Task.define_task(:environment)
      load SolidusVirtualGiftCard::Engine.root.join('lib/tasks/reconcile_cancellations.rake')
      example.run
    end
  end

  it 'previews by default, flags usage, and only invalidates canceled purchases once' do
    task = Rake::Task['solidus_virtual_gift_card:reconcile_cancellations']
    unit_card = create(:redeemable_virtual_gift_card)
    unit_card.inventory_unit.update_column(:state, 'canceled')
    order_card = create(:redeemable_virtual_gift_card, amount_used: 5)
    order_card.order.update_column(:state, 'canceled')
    other = create(:redeemable_virtual_gift_card)

    expect { task.invoke }.to output(/Card ##{unit_card.id} .*would invalidate.*Card ##{order_card.id} .*manual review/m).to_stdout
    expect(unit_card.reload).not_to be_deactivated
    expect(order_card.reload).not_to be_deactivated

    expect do
      expect do
        task.reenable
        task.invoke('apply')
      end.to output(/Card ##{unit_card.id} .*inactive/).to_stdout
      task.reenable
      expect { task.invoke('apply') }.to output("Card ##{order_card.id} on #{order_card.order.number}: inactive (manual review)\n").to_stdout
    end.not_to change(Spree::Refund, :count)
    [unit_card, order_card].each do |card|
      expect(card.reload).to be_deactivated
      expect(card.events.where(action: 'invalidate').count).to eq(1)
    end
    expect(other.reload).to be_available
  end
end
