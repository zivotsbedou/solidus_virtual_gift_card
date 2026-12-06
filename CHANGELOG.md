# Changelog

## Unreleased

- Staff can send a card again from its page, which the card list now opens; it
  goes to the card's delivery address after a confirmation naming it.
- The gift card email attaches the card image as a file to save and print, as well
  as showing it in the message. Its subject names the store through the
  `%{store}` placeholder of `spree.gift_card_mailer.gift_card_email.subject`, so
  a translation can leave the name out (it showed the store object).
- The template editor previews sample texts that staff type in (the amount, the
  recipient and any other text field on the card); they are never saved.
- The amount's `currency_after` setting draws the currency right after the amount,
  whatever its alignment; without it, an amount not aligned right carries it as
  before. The editor offers it as a checkbox on the currency, whose box then shows
  grey: it still sets the currency's font, size and colour.
- The amount on a card stays on one line, shrinking to its box when too wide;
  `card_amount_thousands_separator` sets its thousands separator. An amount not
  aligned right carries its currency right after it.
- Card templates can align a field's text left, centred or right, and leave any
  field (such as the message) off the card. The amount and its currency symbol
  are separate fields with their own size; the default layout right-aligns the
  amount so longer amounts grow leftwards.
- Card templates: artwork plus each field's box, font, size and colour, placed on
  a live preview. Gift card variants pick a template. Card images can carry a QR
  code.
- Configurable redemption code length; codes avoid look-alike characters and
  ignore case, spaces and dashes when typed.
- Customer-chosen amounts for gift card products, within a configured range.
- Optional card images drawn with libvips, attached to the email and downloadable
  by the buyer with the order token.
- Deliver a card to the recipient or to the buyer to print.

## 2.0.0

- Support Solidus 4.8, Rails 8.1, Ruby 4 and SQLite.
- Activate and email cards only after payment; support guest purchasers.
- Generate codes with SecureRandom; validate recipient email and redemption.
- Fix duplicate cards with legacy promotions and synchronize cart quantities.
- Capture gift payments directly, reject inactive cards, make capture/void
  idempotent and cap cumulative refunds.
- Lock account-credit conversion and reject outstanding reservations.
- Match expiry to the correct payment authorization.
- Preserve the legacy admin with a native date field and explicit email resend.
- Preserve upstream migrations and existing tests, updating their payment and
  authentication assumptions. Add safety regression tests.

Earlier history: https://github.com/solidusio-contrib/solidus_virtual_gift_card/releases
