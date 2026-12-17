# prd-issues run — 2026-12-17

**Mode:** `--create`. Watched repos: `ukiyo-p/ukiyo` (default branch `main`). PRD source: `docs/product/PRD.md` — the only document under `docs/prd/` or `docs/product/`.

## Result: no new issues filed — complete coverage, nothing to file

Every requirement in the PRD already maps to an existing issue (rechecked open + closed immediately before filing, per step 7). Filing anything would have duplicated the queue, which the skill's constraints forbid.

### Requirement coverage map (all verified against live issues)

| PRD item | Existing issue(s) | State |
|---|---|---|
| REQ-STO-001 replica/failure-domain config | #9 | closed |
| REQ-STO-003 integrity vs availability tracking | #10 | closed |
| REQ-STO-005 journaled crash-recoverable jobs | #11 | closed |
| REQ-STO-004 copy-verify-commit-retire migration | #12 | closed |
| REQ-STO-006 deficit visibility / no silent relaxation; REQ-STO-007 ephemeral exclusion | #13 | closed |
| REQ-STO-008 failure-domain model / placement | #41, #9 | closed |
| REQ-STO-010 hysteresis/budgets/concurrency | #15, #42 | open |
| REQ-STO-002 verified-only replicas at commit | #47 | open |
| REQ-STO-009 scrub and repair (+ quarantine #44) | #14 | open |
| REQ-STO-011 safe drain and retirement | #54 | open |
| REQ-STO-012 exportable inventory/recovery metadata | #16 | open |
| Initial acceptance: contract tests, fault backend, deterministic planning, reconciliation | #28, #29, #25, #42, #30, #31, #46 | open |
| Documented restore drills | #32 (+#16) | open |
| Crypto/security goals (client-side keys, versioned wrapping, epochs, no custom crypto, leakage docs) | #17, #37, #38, #39, #40, #23 | open |
| User stories: upload/browse/search, albums, shared membership, phone auto-upload | #18–#22, #45 | open |
| Release artifacts | #35 | open |

Adjacent support work (#43 replication-worker reconciliation) is also already queued. I considered splitting #41's scope around the newly closed placement engine, but its dependents (#15, #42, #47, #54) all exist with dependencies intact — so no gap there either.

### Plan preview

Empty set of genuinely-new tasks; topological plan would be ∅. No repos without PRDs (single watched repo had a readable PRD). No deferred items beyond the cap — total warranted new work was 0, well under 25.

### Assumptions flagged

- Closed foundational issues (#9–#13, #41) are treated as delivered; their dependents reference them by URL where needed. If any were closed without full implementation, that's worth a manual check — the health loop scores this.

No notification sent: per the skill, clean/no-change runs notify nothing. Logged to `memory/logs/2026-12-17.md` under `### prd-issues` (`PRD_ISSUES_NO_NEW_WORK`).

## Summary

- Read `skills/prd-issues/SKILL.md`, resolved target repo from `memory/watched-repos.md` → `ukiyo-p/ukiyo`.
- Found and fully read `docs/product/PRD.md` (12 storage requirements + initial acceptance).
- Enumerated all 30 open and 6 closed issues; cross-matched every PRD requirement and acceptance criterion by meaning.
- **Created: 0 issues** — complete duplication avoidance; no gaps warrant new work. Skipped duplicates: entire queue mapped (see table). No failures.
- Files modified: `memory/logs/2026-12-17.md` (log entry appended via Edit).
- Follow-up: none required; optionally re-run after #41-era merges if the operator expects newly unblocked decomposition.
