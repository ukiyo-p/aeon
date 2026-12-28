⚠️ Heartbeat

🔴 FAILED: aeon-update (failed 2026-12-28 18:30 UTC - `cmd: error: harness cmd exited 8`)

1 consecutive failure, success rate 75% (9/12), last success 2026-12-23 20:20 UTC. Legacy `aeon-update` state entry (alias of `diel-cloud-update`, which succeeded at 18:27 UTC today); health issue aeon#74 filed 18:30 UTC.

Everything else is clean: no stuck dispatches, no API degradation (no skill at ≥3 consecutive failures), no chronic failures, heartbeat self-check fine (last success 18:18 UTC). No new stalled PRs beyond those already reported (ukiyo #79-#83, #85, #86 open >24h - awaiting CODEOWNER review); no urgent issues; every enabled skill is inside 2x its schedule interval.