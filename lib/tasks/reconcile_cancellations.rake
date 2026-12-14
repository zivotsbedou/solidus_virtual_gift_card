# frozen_string_literal: true

namespace :solidus_virtual_gift_card do
  desc 'List cards from canceled purchases. Pass [apply] to invalidate them without reimbursement.'
  task :reconcile_cancellations, [:mode] => :environment do |_, args|
    apply = args[:mode] == 'apply'
    cards = Spree::VirtualGiftCard.left_joins(:order, :inventory_unit)
      .where('spree_orders.state = :state OR spree_inventory_units.state = :state', state: 'canceled')

    cards.find_each do |card|
      next if card.deactivated? && !card.cancellation_needs_review?

      if apply && !card.deactivated?
        card.with_lock { card.invalidate! if card.purchase_canceled? }
      end
      status = card.deactivated? ? 'inactive' : 'would invalidate'
      review = ' (manual review)' if card.cancellation_needs_review?
      puts "Card ##{card.id} on #{card.order&.number}: #{status}#{review}"
    end
  end
end
