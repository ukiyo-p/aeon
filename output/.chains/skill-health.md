### skill-health
- time: 2027-01-02T10:31:16Z
- run: 53283328545
- mode: write
- status: SKILL_HEALTH_DEGRADED
**Skill Health - 2027-01-02**
HEALTH: DEGRADED(2)  [systemic: Three-record gate GATE_FAIL - 2 skills]

SKILL_HEALTH_DEGRADED

🟡 DEGRADED / FLAPPING
- feature - 9 failed runs (7d), 6 transitions - INVESTIGATE (Three-record gate) → ISS-002
- pr-rework - 3 failed runs (7d), 4 transitions - INVESTIGATE (Three-record gate) → ISS-002

🟢 HEALTHY: 11

Open issues: 1 · Resolved this run: 0

## Findings

- Health view across all 13 enabled skills in diel-cloud.yml (var empty, TARGET=all).
- HEALTHY (11): pr-review, auto-merge, prd-issues, issue-sweeper, github-monitor, skill-health, diel-cloud-doctor, self-improve, skill-repair, diel-cloud-update, heartbeat. Each has cron-state success_rate >= 0.8, consecutive_failures 0, and latest skill-health avg_score >= 3.33.
- FLAPPING (2): feature and pr-rework. In the 7-day Actions run window feature had 9 failed runs / 38 successes (6 success<->failure transitions) and pr-rework had 3 failed runs / 24 successes (4 transitions). Failures were mostly the Three-record gate step (GATE_FAIL: log/chain/notify records disagree - count facts, skip lines, stale run id when a run logged no entry), which runs after "Update cron state", so cron-state still showed healthy aggregates. feature also had 3 Run-step failures under the grok/qwen/vibe harnesses.
- SYSTEMIC: Three-record gate GATE_FAIL - 2 skills (feature, pr-rework) at flapping level; single gate failures also hit pr-review (2), prd-issues (1), skill-health (1), skill-repair (1), all inside the healthy success-rate band.
- Fixes already merged: PRs #146 (2027-01-01T10:22Z) and #152 (2027-01-01T12:30Z); no gate failures recorded after 2027-01-01T12:20Z.
- Issues: filed ISS-002 (high, config, affected skills feature, pr-rework; detected_at 2027-01-02T10:29:03Z) and added it to memory/issues/INDEX.md Open. No fix-pending issues to reconcile; resolved this run: none.
- Notification: sent (hash changed; previous notification 2026-12-30T10:17:46Z > 24h ago).

## Summary
- Ran the skill-health health view (var empty): 13 enabled skills classified - 11 HEALTHY, 2 FLAPPING (feature, pr-rework), 0 CRITICAL/DEGRADED/WARNING/NO DATA.
- Files: memory/issues/ISS-002.md (new), memory/issues/INDEX.md (Open row), memory/skill-health/last-report.json (hash, last_notified_at, classification), memory/logs/2027-01-02.md (entry appended via scripts/skill-log.sh).
- Follow-up: verify the Three-record gate stays green now that PRs #146 and #152 are merged, then resolve ISS-002.
