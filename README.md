# Solidus Virtual Gift Card

Maintained fork of `solidusio-contrib/solidus_virtual_gift_card` for Solidus 4.8,
Rails 8.1, Ruby 3.2–4.x and SQLite. The extension keeps its existing models,
payment method, legacy backend and migration history.

## Install

Add the gem from this repository, bundle, then run:

```sh
bundle exec rails g solidus_virtual_gift_card:install
```

Back up persistent data and rehearse migrations on a disposable copy first.
Create a Gift Card payment method, with customer/admin availability disabled and
auto-capture enabled. Mark a product as Gift Card in the legacy product editor.
Use variants for fixed denominations, disable inventory tracking, and configure
free shipping in a dedicated virtual-gift-card shipping category.

The application owns storefront forms. Pass recipient_name, recipient_email,
purchaser_name and gift_message under `gift_card_details` in the options hash to
`order.contents.add`. Apply codes through `order.apply_gift_card_code(code)`.
Authorize access to the current order before accepting any code. The extension
allocates gift payments on the transition to confirmation; Solidus processes them
at checkout. Bank/payment integrations must charge only their payment amount,
not the original order total.

## Behavior

- Each purchased unit creates one inactive card at the variant price.
- Solidus order-finalized/recalculated events enqueue activation only for paid,
  completed orders. Guest purchases work without an account.
- The recipient email defaults to the buyer. Messages and recipient names are
  available to mail views. Jobs check payment status again before activation.
- Delivery is enqueued once per card; staff can explicitly resend. `sent_at`
  records enqueueing, not confirmed receipt. Configure an Active Job backend.
- Gift-only shipments are shipped automatically after payment without a separate
  shipment email. Mixed shipments remain under normal fulfillment.
- Redemption supports multiple cards and a second payment for the remainder.
  Currency and card status are checked at payment time.
- Cards are single-use unless their product has **Can be spent across several
  orders** checked; each card keeps the setting it was bought with. A single-use
  card pays one order and never keeps a balance. `order.single_use_gift_card_leftover` says what an order would
  leave on its single-use cards. Such an order completes only if the customer
  agrees to leave exactly that amount unused, sent from the confirm step as
  `order[gift_card_unused_amount]`; otherwise Solidus takes no payment. Once
  the order completes, each single-use card it paid with is closed with
  `VirtualGiftCard#leave_unused!`, which records the rest in `amount_unused`
  and an `unused` event. What the unused value means to the shop, such as a
  donation, is up to the application.
  Single-use cards are charged before multi-use ones. Refunds return to the card
  as usual; a full refund also restores the unused amount. Cards issued before this
  setting existed stay multi-use.
- Gateway mutations lock the card. Captures and voids are idempotent; cumulative
  refunds cannot exceed a capture. Refunds restore the existing card by default.
- Canceling an inventory unit invalidates just its card, even before payment.
  Canceling an order invalidates every card the order sold. Solidus handles
  reimbursements separately. Cards used to pay for that order retain the normal
  refund behavior. An unpaid or canceled purchase cannot fund a new payment.

Run `bin/rails solidus_virtual_gift_card:reconcile_cancellations` to list cards
from historical cancellations. Run
`bin/rails 'solidus_virtual_gift_card:reconcile_cancellations[apply]'` to
invalidate those cards. Repeating the task is safe. It reports cards with
existing spending, reservations or store credit for manual review, even after
invalidation. It never issues a refund or reverses past spending.

If scheduled delivery is configured in the admin, run
`solidus_virtual_gift_card:send_current_emails` daily; it catches overdue unsent
cards too. If using authorization instead of immediate capture, schedule
`SolidusVirtualGiftCard::VoidExpiredAuthorizedEventsJob` to release expired
reservations through their matching Solidus payment.

Account store-credit redemption remains available. It locks the card and refuses
conversion while payment reservations are outstanding.

## Redemption codes

Codes use 30 characters that are hard to confuse (no 0/O, 1/I/L or U) and accept
any case, spaces and dashes when typed. The default length is 24. Printed cards
are easier with a short code; rate-limit redemption when you lower it:

```ruby
SolidusVirtualGiftCard::Config.redemption_code_length = 8 # about 6.6 × 10^11 codes
```

## Customer-chosen amounts

Check **Customer chooses the amount** on a gift card product. The storefront then sends
`gift_card_details[amount]` with the cart line; the line item costs that amount, each
card is worth it, and Solidus price recalculation leaves it alone. Set the allowed range
(either end may be `nil`):

```ruby
SolidusVirtualGiftCard::Config.open_amount_range = 100..10_000
```

An amount outside the range raises `ActiveRecord::RecordInvalid` and adds nothing.

## Card images

```ruby
SolidusVirtualGiftCard::Config.card_image = true
```

Each card is then drawn as a PNG, attached inline to its email, and downloadable at
`/gift_cards/:id/card?token=<order guest token>` once paid. `CardImage` draws the
amount, code, names and message onto the gift card product's image (the variant's
first image, else the product's), or onto a plain card of `card_image_size`.
`card_image_layout` places each field as fractions of the card's width and height;
a field may set `font` and `fontfile`, `align` its text `:low` (left), `:centre` or `:high`
(right, so an amount grows leftwards), or be left off the card with `hidden: true`. The amount
and its `currency` symbol are separate fields, so each can have its own size. An amount aligned right
ends at its box's right edge with the currency in its own box; any other amount carries the currency
right after it, on its baseline, in the currency's font and size. The amount stays on one
line and shrinks to its box when too wide; `card_amount_thousands_separator` (e.g. `"\u2006"`) sets
its thousands apart with a narrower space than the currency's. Field text comes from the
`solidus_virtual_gift_card.card_image.*` translations. It needs libvips and the
`ruby-vips` gem. Swap the renderer with `card_image_class`.

## Card designs

Card templates live under **Gift cards → Card templates**: artwork carrying the card's fixed
texts, and where each field (amount, QR code, code, recipient, message) is drawn on it with its
font (one of `card_image_fonts`), size and colour, set by dragging frames on a live preview and
stored in the template's `layout` over `card_image_layout`. Each gift card variant picks a
template on its edit page; customers choose the variant, so Solidus handles the choice, order
and availability.

A `:qr` field (`x`, `y`, `size`) draws a QR code in its `color` on its `background` for
`Config.card_qr_url`, a callable given the gift card:

```ruby
SolidusVirtualGiftCard::Config.card_qr_url = ->(card) { "https://shop.example/redeem/#{card.redemption_code}" }
```

## Delivery

`gift_card_details[delivery]` is `recipient` (default: the recipient email, or the
buyer when it is blank) or `purchaser`, which sends the card to the buyer to print
and hand over.

## Development

```sh
mise trust
mise exec -- bundle install
mise exec -- bundle exec rake extension:test_app
mise run test
```

The test app uses Solidus 4.8, Rails 8.1 and SQLite. Admin browser tests require
Chrome. The legacy backend uses Deface; no CoffeeScript dependency is required.
The generated Solidus storefront and new SolidusAdmin require application-owned
integration; this gem does not install a second frontend.
