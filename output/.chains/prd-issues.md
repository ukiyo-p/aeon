# PRD → Issues: preview (PRD_ISSUES_PLAN_ONLY)

**Mode:** plan-only (`var` empty, no `--create`) — no GitHub writes performed.
**Watched repos checked:** `ukiyo-p/ukiyo` (from `memory/watched-repos.md`).
**PRD source:** `docs/product/PRD.md` on `main`, read completely. It is the only document under `docs/prd/` or `docs/product/`.
**Queue inspected:** 27 open + 9 closed issues, matched by meaning against issue bodies.

## Proposed new issues: 0

Every PRD requirement is already covered by an existing issue. Full coverage map:

| PRD requirement | Existing coverage |
|---|---|
| Goal: mobile/web browsing; automatic phone upload | #19 (upload/browse), #21 (auto upload), #45 (backup client) |
| Goal: personal/shared albums, family access | #18, #22 |
| Goal: E2EE, user-controlled keys | #37 (primitives), #17 (object encryption/wrapping), #39 (key hierarchy), #60 (DEK contract) |
| Goal: future-only revocation | #40 (epoch rotation), #23 (removed-member access) |
| Goal: policy-based placement/replication | #41 ✅ closed, #42 (planner), #15 (hysteresis/budgets), #43 (replication worker) |
| Goal: integrity, repair, recovery reporting | #14 (scrub/repair), #44 (quarantine), #47 (verify-before-commit), #59 (no silent relaxation), #16 (export), #32 (restore drills) |
| Story: search and organize | #20 |
| Story: operator inspect/repair/migrate | #13 ✅, #12 ✅, #59, #14, #54 (drain) |
| Story: documented recovery | #16, #32 |
| Security: client-side keys, per-object DEKs, versioned wrapping, fresh epochs, no custom crypto | #37, #17, #60, #39, #40 |
| Security: metadata leakage documented | #38 ✅ closed today (PR #62) |
| REQ-STO-001, 008 (policies, failure domains) | #9 ✅ |
| REQ-STO-002, 003 (verified-only counting, separate tracking) | #10 ✅, #47, #43 |
| REQ-STO-004, 005 (copy-verify-commit-retire; journaled jobs) | #12 ✅, #11 ✅, #47 |
| REQ-STO-006, 007 (deficits visible, no relaxation; ephemeral excluded) | #13 ✅, #59 |
| REQ-STO-009 (scrub/repair) | #14, #44 |
| REQ-STO-010 (hysteresis/budgets/concurrency) | #15 |
| REQ-STO-011 (safe drain/retirement) | #54 |
| REQ-STO-012 (exportable inventory/recovery metadata) | #16 |
| Acceptance: local backend contract tests | #28, #46; adapter #29 ✅ |
| Acceptance: simulated fault/latency backend | #25 ✅ |
| Acceptance: deterministic planning | #42 |
| Acceptance: failures never reduce verified count; interrupted migrations reconcile | #30, #31, #47, #59 |
| Acceptance: corrupt copies quarantined; restore drills | #44/#14; #32 |

## Flags and observations

- **Human review (unchanged from earlier runs today):** the goal "Mobile and web browsing experience" has no web-specific issue; open #19 is platform-agnostic and may be the intended coverage. Not filed — uncertain duplicate per skill rules.
- Today's merges (#56, #58, #61 → closing #25, #29; #62 → closing #38) opened no coverage gap; the queue is otherwise identical to the previous plan-only run.
- Out of PRD scope, not planned: threat-model open items (supply chain, malicious updates, key/client compromise) have no issues, but the PRD does not require them — nothing invented.
- #35 (release artifacts) explicitly declares no PRD source; left untouched.

No notification sent (preview-only, nothing created).

## Summary

- Executed `skills/prd-issues/SKILL.md` in plan-only mode against `ukiyo-p/ukiyo`.
- Read `docs/product/PRD.md` completely; inspected 27 open + 9 closed issues with body-level meaning matching.
- Result: 0 new issues planned, 0 created, 0 skipped, 0 deferred — full duplicate coverage of every PRD requirement. Exit: `PRD_ISSUES_PLAN_ONLY`.
- Modified: `memory/logs/2026-12-19.md` (appended `### prd-issues` entry).
- Follow-up for operator: decide whether the web browsing goal needs a dedicated issue or is covered by #19; several open issues (#28, #46) are now closeable by a human since their backing PRs merged.
