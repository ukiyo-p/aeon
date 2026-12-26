🚨 Heartbeat: prd-issues failing (5x, 402 credits)

# Heartbeat - fleet check 2026-12-26 15:48 UTC

**Overall:** 🔴 DEGRADED

## 🔴 FAILED - prd-issues (5 consecutive failures, last at 2026-12-26 12:33 UTC)

`last_success` 2026-12-25 09:30 UTC - it has not completed a run since. Every dispatch
in between died on the same error:

| Run (UTC) | Result |
|-----------|--------|
| 2026-12-25 21:55 | failure |
| 2026-12-26 02:14 | failure |
| 2026-12-26 08:59 | failure |
| 2026-12-26 12:04 | failure |
| 2026-12-26 12:33 | failure |

**Root cause:** the fleet's default harness was `grok` (native `XAI_API_KEY`). Every
one of those runs exited at the very first turn with
`API error (status 402 Payment Required): personal-team-blocked:spending-limit -
You have run out of credits or need a Grok subscription`, surfacing as
`grok: error: harness grok exited 1`.

**Fix already landed:** commit `d38f7b78` (2026-12-26 12:37 UTC, three minutes after the
last failure) switched `diel-cloud.yml` to `harness: vibe` +
`model: deepseek/deepseek-v4.1-flash-1214`. Nothing has exercised that path for
prd-issues yet - the next scheduled run at **20:00 UTC** is the confirmation. If it
passes, the streak resets.

Lifetime success is 25/31 (81%); issue [#45](https://github.com/ukiyo-p/aeon/issues/45)
`health: prd-issues` already carries five `run_failed` regression comments from the
same streak.

## Not re-notified (deduped, reported in the last 48h)

- ukiyo-p/ukiyo #77 and #79 are still open past 24h (30h and 26h), both waiting on
  CODEOWNER review - reported 2026-12-25 16:50 UTC. #77 was reworked today
  (6839e8b, `needs-rework` label removed) and is now CLEAN.
- ukiyo-p/ukiyo #80 (23h) is under the 24h bar. ukiyo-p/aeon has no open PRs.

## Everything else green

6 of 8 enabled skills show ✅ success with `consecutive_failures = 0`; success rates
82-100%; heartbeat self-check fine; every enabled skill has a cron-state entry and is
inside 2x its schedule interval.