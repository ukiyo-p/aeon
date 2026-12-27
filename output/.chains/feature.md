✅ Feature built - ukiyo-p/aeon

**Feature Built - 2026-12-27 - ukiyo-p/aeon**

A button Telegram cannot parse no longer costs the notification
`./notify` can attach extra Telegram buttons to a skill alert. A button row that Telegram cannot parse was still queued. Telegram then rejected the whole message, and the plain-text retry sent the same buttons again, so the alert never arrived.

Why this matters:
An earlier fix stopped a flat array, a JSON object, and an over-long callback from losing the alert. A row of objects still passed. A button with no label, an empty label, or neither a link nor a short callback is the same rejection, one field further in. The operator's alert was the thing that disappeared.

What was built:
- scripts/notify.sh: a row is kept only when every button has a non-empty label and exactly one action, a link or a callback of 1 to 64 bytes. Anything else is dropped, with a warning, and the message still queues with the global quick-action row.
- scripts/tests/test_notify.sh: a link button stays; a missing label, an empty label, and a button carrying both a link and a callback are dropped.
- CHANGELOG.md: notes the fix under Unreleased.

How it works:
The check runs in the same jq pass that already dropped over-long callbacks, before the keyboard is written into the queue. Telegram's send rejects the whole keyboard, so a bad button is removed as a whole row rather than left half-drawn. A first draft of the filter used a jq binding that does not hold inside an `if`, and a button with both actions slipped through; the rewrite names each check as its own function. The same four rows through the previous script queued five keyboard rows. The fix queues two: the link row and the global row.

What's next:
Other Telegram button actions (web app, login, switch-inline) are still dropped, because this script only documents link and callback buttons. Adding one of those is a separate change, with its own length and field rules.

PR: https://github.com/ukiyo-p/aeon/pull/63