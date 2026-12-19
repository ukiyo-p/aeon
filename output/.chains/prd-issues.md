**Execution mode:** create (`--create`). **Watched repos checked:** `ukiyo-p/ukiyo` (only entry in `memory/watched-repos.md`).

**PRD source:** `docs/product/PRD.md` on `main` — read completely. It is the only file under `docs/prd/` or `docs/product/`.

## Plan: 0 new issues filed

Prior runs of this skill have already filed against this PRD exhaustively. I read all 30 open and 24 closed issues and matched every PRD requirement by meaning. Every requirement has an existing issue; filing anything would create duplicates, which the skill forbids.

### Coverage map

| PRD requirement | Existing issue(s) |
|---|---|
| Goals: upload/browse media | #19 (open) |
| Goals: mobile + web browsing / automatic phone upload | #21, #45 (open) — see flag below |
| Goals: personal/shared albums, family access | #18, #22 (open) |
| Goals: E2EE, user-controlled keys | #37, #39, #17, #60 (open) |
| Goals: future-only revocation | #23, #40 (open) |
| Goals: policy-based placement/replication | #41 (closed, completed), #42, #43, #48 (closed) |
| Goals: integrity verification, repair, recovery reporting | #14, #44, #50 (open), #32 (open) |
| REQ-STO-001 (replica/failure-domain config) | #9 (closed, completed), #48 |
| REQ-STO-002 (only verified replicas count) | #47 (open), #10 (closed) |
| REQ-STO-003 (integrity vs availability tracking) | #10 (closed, completed), #26 |
| REQ-STO-004 (copy-verify-commit-retire) | #12 (closed, completed), #33 |
| REQ-STO-005 (idempotent journaled jobs) | #11 (closed, completed), #27 |
| REQ-STO-006 (deficits visible, never relaxed) | #13 (closed), #59 (open, enforcement half) |
| REQ-STO-007 (ephemeral excluded) | #13 (closed, completed), #53 |
| REQ-STO-008 (failure-domain model) | #9 (closed, completed), #24 |
| REQ-STO-009 (scrub and repair) | #14 (open), #50 |
| REQ-STO-010 (hysteresis, budgets, concurrency) | #15 (open), #52 |
| REQ-STO-011 (safe drain/retirement) | #54 (open), #56 |
| REQ-STO-012 (exportable inventory) | #16 (open) |
| Initial acceptance: contract tests / CI | #28, #46 (open), #34 (closed) |
| Initial acceptance: simulated fault backend | #25 (open), #58 |
| Initial acceptance: local backend | #29 (open), #61 |
| Initial acceptance: deterministic planning | #42, #51 |
| Initial acceptance: quarantine corrupt copies | #44 (open) |
| Initial acceptance: restore drills | #32 (open) |
| Security: metadata leakage documented | #38 (open) |

### Flagged for human review (not filed)

- **"Mobile and web browsing experience"** — the PRD names two clients, but no issue is platform-specific. Open #19 ("Upload and browse personal media") is platform-agnostic and may be the intended coverage for both. This is an uncertain duplicate match, so per the skill's constraints I excluded it from creation. If the operator wants a dedicated web-client issue, that is a one-line follow-up.

No duplicates were skipped mid-filing because nothing was proposed; no creation failures occurred. No notification sent (nothing created, no failure needing attention).

## Summary

- Ran prd-issues in create mode against the single watched repo `ukiyo-p/ukiyo`; PRD at `docs/product/PRD.md`.
- Read all 54 open+closed issues; produced a full requirement-to-issue coverage map; proposed 0 new issues because the tracker already covers every PRD requirement (most via prior runs of this skill).
- Flagged one ambiguous-duplicate candidate (web browsing vs platform-agnostic #19) for human review instead of filing it.
- Created log entry `memory/logs/2026-12-19.md`; no notification (no signal).
- Follow-up for the operator: decide whether a separate web-client browsing issue is wanted alongside #19.
