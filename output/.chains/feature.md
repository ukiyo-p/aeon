✅ Feature: notify --buttons validation (ukiyo-p/aeon)

**Feature Built - 2026-12-27 - ukiyo-p/aeon**

## A malformed `--buttons` no longer costs the notification

`scripts/notify.sh` checked that `--buttons` parsed as JSON but never that it was Telegram's array-of-rows shape. A flat array of buttons queued a keyboard `sendMessage` rejects with 400, and `notify-deliver.sh`'s plaintext fallback re-sends the same markup - so the alert was lost rather than arriving without its buttons. A JSON object was worse: the `jq` row-append failed under `set -e` and `notify` exited 5 with nothing queued at all.

**Why this matters:** the failure mode is silent and it hits the *message*, not just the buttons. The global quick-action row was already bounded by the `SKILL_NAME` length check, but a skill's own `callback_data` values were unbounded - `docs/telegram-commands.md` documented the 64-byte limit as the caller's responsibility and nothing enforced it.

**What was built:**

- shape gate on the parsed `--buttons`: an array of non-empty arrays of button objects, or the keyboard is dropped with a warning on stderr
- length gate: a row whose `callback_data` exceeds 64 UTF-8 bytes (`utf8bytelength`, so an emoji counts as Telegram counts it) is dropped whole; the rows that fit survive
- fail-open throughout - the keyboard is what gets dropped, never the message, matching how `notify.sh` already handles invalid `--buttons` and an unresolvable `messages.yml` state
- 4 new cases in `scripts/tests/test_notify.sh` (15f-15i)

**How it works:** the gate runs on the parsed JSON right before the global quick-action row is appended, so it also covers buttons that came from a skill and not just the global ones. Each of the 4 new tests fails with `scripts/notify.sh` stashed and passes with it applied, so the check is load-bearing rather than cosmetic.

**What's next:** the `no SKILL_NAME -> reply_markup null` case in `test_notify.sh` fails on clean `main` in this environment because the harness exports `SKILL_NAME=feature` ambiently - a separate small fix (isolate the env in that test) if it bites CI.

PR: https://github.com/ukiyo-p/aeon/pull/56

🔗 https://github.com/ukiyo-p/aeon/pull/56