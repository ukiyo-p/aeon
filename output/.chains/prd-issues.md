## prd-issues — 2026-12-29 (mode: create, `var` empty)

**Watched repos checked** (from `memory/watched-repos.md`): `ukiyo-p/ukiyo`, `ukiyo-p/aeon`

| Repo | PRD discovery | Result |
|---|---|---|
| `ukiyo-p/ukiyo` | `docs/product/PRD.md` — only doc under `docs/prd/` or `docs/product/`; recursive tree `truncated=false`; 42 lines read completely via contents API | planned **0**, created **0** |
| `ukiyo-p/aeon` | no entries under `docs/prd/` or `docs/product/` (recursive tree `truncated=false`) | clean skip, no writes |

**Existing queue inspected:** 36 open issues with full bodies (#16–#23, #28, #30, #32, #35, #39, #40, #43–#46, #54, #59, #72–#76, #84, #87, #88, #91–#97, #99) plus 16 closed (all `COMPLETED`: #9–#15, #25, #29, #31, #37, #38, #41, #42, #47, #60). Matching was by meaning, not title.

### Plan: zero new issues (topologically empty — nothing to file)

Every PRD clause already has an owner. Coverage re-derived clause-by-clause:

- **Vision** (recoverable across device loss, provider failure, accidental deletion, infrastructure change) → #76, #88, #87, #16, #32
- **Goal: mobile + web browsing, automatic phone upload** → #73, #84, #21, #45, #19, #95
- **Goal: personal/shared albums, family multi-user** → #18, #22, #72, #91
- **Goal: E2E encryption, user-controlled keys** → #17, #39, #93; completed #37, #38, #60
- **Goal: future-only revocation** → #23, #40
- **Goal: policy-based placement/replication across heterogeneous resources** → #43, #88, #96; completed #9, #41, #42
- **Goal: integrity verification, repair, recovery reporting** → #44, #59, #74, #97, #32; completed #10, #13, #14
- **User stories** (upload/browse/search/organize, albums + membership, removed members, operator inspect/repair/migrate, documented recovery) → #19, #20, #18, #22, #23, #40, #74, #54, #96, #76, #32, #16; completed #12
- **Security** (client-side key ops, per-object DEKs, versioned wrapping, fresh epochs, metadata leakage documented, no custom crypto) → #17, #39, #40, #93, #97; completed #37, #38, #60
- **REQ-STO-001…012** → completed #9 (001/008), #10 (002/003), #11 (005), #12 (004), #13 (006-visibility/007), #14 (009), #15 (010); open #59 + #96 (006 enforcement), #43 (002/003), #54 (011), #16 (012), #88 (001/008 second failure domain)
- **Initial acceptance** → contract tests #28/#46 (completed #29); simulated fault/latency backend (completed #25); deterministic planning (completed #42); *"failures never reduce verified replica count"* #59 (its Source section cites that exact clause) + #44 + #30; interrupted migrations reconcile (completed #31); corrupt-copy quarantine #44; documented restore drills #32

Every PRD-linked stub in the tree is owned: `apps/web` #73, `apps/mobile` #84/#21/#45, `services/api` #95, `services/janitor` #87, `services/replication-worker` #43, `services/storage-orchestrator` #96, `migrations/` #94, `crates/protocol` #93, `crates/archive-core` #91 (PR #98 in flight), `tests/storage-contract` #28/#46, `tests/failure-injection` #30, `tests/recovery` #32, `tests/migration` completed #31.

### Deferred and flagged (not filed)

- **No PRD support** (unchanged from 2026-12-27): `infrastructure/` deployment scaffolding, `tools/` developer utilities, a clippy CI gate (`docs/operations/development.md` asks for clippy — dev hygiene, not a PRD requirement), accessibility work (the PRD never mentions it).
- **Human-gated:** `services/media-worker` implementation. #92's acceptance criteria require *"A human operator approves the ADR before any implementation work is filed or started"*, and STRATEGY.md bars implementing an unapproved architecture decision — so no media-worker slice was created.
- **Operator observation, deliberately not actioned** (the skill forbids editing/labelling existing issues): the PRD backlog #91–#97 and #16–#88 carries no `ai-build` / `effort:*` labels — only #99 (issue-sweeper) does. Issues this skill creates now always carry both, so `feature`'s ai-build tier can prefer and size them; the pre-2026-12-29 batch stays invisible to that tier until a human labels it.
- No duplicate-uncertain items arose this run; #95 vs #19 boundary remains as recorded in #95's body from the 2026-12-27 run.

### Writes

- `./scripts/prd-ensure-labels.sh` not run (no creates → no label prerequisite).
- No issue created, edited, closed, assigned or labelled on either repo.
- Log appended: `memory/logs/2026-12-29.md` under `### prd-issues`.
- **No notification sent** — a clean zero-new-issues run is returned in the skill output per step 7.

`PRD_ISSUES_NO_NEW_WORK planned=0 created=0 skipped=0 deferred=4 failed=0 repos=1`

## Summary
- Ran `skills/prd-issues/SKILL.md` with an empty selector across both watched repos; found one PRD (`ukiyo-p/ukiyo/docs/product/PRD.md`, read in full) and a clean skip for `ukiyo-p/aeon` (no `docs/prd/` or `docs/product/`).
- Re-derived PRD coverage clause-by-clause against 36 open + 16 closed issues: every goal, user story, security requirement, REQ-STO-001…012 and initial-acceptance criterion already has an owner, so the plan is empty and **0 issues were created** (under the 25 cap).
- Deferred (no PRD support): `infrastructure/`, `tools/`, clippy CI gate, accessibility. Human-gated: media-worker implementation behind ADR #92.
- Files modified: `memory/logs/2026-12-29.md` (created, `### prd-issues` entry). No repo writes, no notification.
- Follow-up for the operator: label the pre-existing PRD backlog (#91–#97, #16–#88) with `ai-build` + `effort:*` if you want `feature` to pick it up, and approve/close ADR #92 to unblock media-worker work.
