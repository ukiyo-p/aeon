# PRD Issues run — `PRD_ISSUES_PLAN_ONLY`

**Mode:** plan-only (`var` empty, no `--create`). **Watched repos checked:** `ukiyo-p/ukiyo` (the only entry in `memory/watched-repos.md`). **PRD source:** `docs/product/PRD.md` on `main`, read completely.

## Result: 0 new issues planned — full coverage by the existing tracker

I read the PRD end to end (Vision, Goals, Non-goals, User stories, Security, REQ-STO-001..012, Initial acceptance), then matched every requirement against all 27 open and 9 closed issues by meaning, not title. Every requirement already maps to an existing or completed issue:

| PRD requirement | Existing coverage |
|---|---|
| Storage REQ-STO-001..008 (replica/failure-domain config, verified-only counting, separate tracking, migration, journaled jobs, deficit visibility, ephemeral exclusion) | Closed #9, #10, #11, #12, #13; open #47, #43, #59 |
| REQ-STO-009 (scrub/repair, quarantine) | #14, #44 |
| REQ-STO-010 (hysteresis, budgets, concurrency) | #15 |
| REQ-STO-011 (drain/retirement) | #54 |
| REQ-STO-012 (export inventory/recovery metadata) | #16 |
| E2E encryption, user-controlled keys, per-object DEKs, versioned wrapping, no custom crypto | #37, #39, #17, #60 |
| Future-only revocation / membership epochs | #40, #23 |
| Albums, family membership | #18, #22 |
| Upload/browse/search, automatic phone upload | #19, #20, #21, #45 |
| Policy-based placement (incl. deterministic planning) | Closed #41; open #42 |
| Initial acceptance (contract tests, fault backend, reconcile, quarantine, restore drills) | #28, #46, closed #25/#29, #30, #31, #32 |

No requirement exists without an issue, so there is nothing to propose — filing anything would be a duplicate, which the skill forbids. (This independently confirms the earlier `--create` run logged today at 2026-12-15/19, which also planned 0.)

## Flagged for human review (not filed)

- **"Mobile and web browsing experience"** (PRD Goals) has no web-specific issue. Open #19 "Upload and browse personal media" is platform-agnostic and may be the intended coverage; if a dedicated web client work item is wanted, that is a judgment call for the operator, not an unambiguous PRD gap.
- **Out-of-scope observation:** `docs/threat-model/threat-model.md` lists supply chain, malicious updates, key compromise, and client compromise as explicitly open security areas with no issues behind them. The PRD does not require these, so I invented nothing — but they are the most plausible future sources of new issues.

## Deferred

Nothing deferred — the plan is empty, well under the 25-issue cap.

Logged to `memory/logs/2026-12-19.md` under `### prd-issues`. No GitHub writes, no notification (preview-only runs report via output only).

## Summary
- Mode: plan-only; 1 watched repo checked; PRD read completely from `docs/product/PRD.md`.
- Planned 0, created 0, skipped 0 — every PRD requirement already maps to an existing open or closed issue.
- Flagged the web-browsing goal (#19 may be intended coverage) and the threat-model's open security areas as human-review items.
- Follow-up: none required from this run; if the operator wants web-client or threat-model-area work tracked, that would be a new PRD or an explicit operator request.
