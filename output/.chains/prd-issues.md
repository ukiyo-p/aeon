## prd-issues — 2026-12-21

**Mode:** create (`--create`) · **Watched repos checked:** `ukiyo-p/ukiyo`, `ukiyo-p/aeon`

### PRD discovery
| Repo | PRD source | Result |
|------|-----------|--------|
| ukiyo-p/ukiyo | `docs/product/PRD.md` (main, read completely) | Planned against |
| ukiyo-p/aeon | none — full recursive tree (`truncated=false`) has no files under `docs/prd/` or `docs/product/` | Clean skip |

This is the first `prd-issues` run to sweep both watched repos; `ukiyo-p/aeon` was added to the watch list after the 2026-12-20 runs.

### Plan: 0 new issues — full coverage already exists

Live queue: **25 open + 11 closed**, the identical set the 2026-12-20 20:00 run independently re-verified against the PRD. No issues opened or closed since (today's merges were PRs, not issue closures; #46/#28 remain open). Requirement → issue mapping:

- **Goals / User stories / Security** → open #17 (object encryption + versioned wrapping), #39 (key hierarchy/epochs), #60 (per-object DEK contract), #40 (epoch rotation), #23 (removed-member access), #18 (personal albums), #22 (shared albums/family), #19 (upload/browse), #20 (search/organize), #21 (phone upload), #45 (backup client), #42 (deterministic planner), #43 (replication worker); closed #37 (vetted crypto), #38 (metadata-leakage docs), #41 (placement engine).
- **REQ-STO-001…012** → closed #9–#13 (policies/failure domains, verified-count, integrity/availability split, migration, journaled jobs, deficits/ephemeral exclusion) or open #59 (never silently relaxed), #14 (scrub/repair), #47 (verify-before-commit), #44 (quarantine), #15 (hysteresis/budgets), #54 (drain/retirement), #16 (export inventory).
- **Initial acceptance** → open #28/#46 (contract suite + CI), #42 (deterministic planning), #44 (verified-count preservation), #30 (failure injection), #32 (restore drills); closed #25 (simulated backend), #29 (local-fs adapter), #31 (migration reconciliation).
- Non-goals generate no work; #35 (GitHub Releases) is a pre-existing operator enhancement, untouched.

### Flags
- **Human review (fourth run carrying it):** the "Mobile and web browsing experience" goal has no web-specific issue; #19 is platform-agnostic and may be the intended coverage. Not filed — uncertain duplicate.
- No duplicates skipped, no deferred items, no failures, no GitHub writes performed.

**Exit: `PRD_ISSUES_NO_NEW_WORK`** — no notification sent (no issues created, no partial failure), per the skill's notify-only-on-signal rule.

## Summary
- Read `skills/prd-issues/SKILL.md`, memory, and watched repos; ran in create mode (`--create`).
- Read `ukiyo-p/ukiyo` `docs/product/PRD.md` completely; `ukiyo-p/aeon` has no PRDs (clean skip).
- Re-checked the live issue queue (25 open + 11 closed, unchanged) — every PRD requirement is already covered; planned 0, created 0, skipped 0, deferred 0.
- Appended the run record to `memory/logs/2026-12-21.md` under `### prd-issues` (only file modified).
- Follow-up for a human: decide whether the web-browsing goal needs its own issue or #19 covers it.
