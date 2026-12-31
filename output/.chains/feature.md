## Feature — watched sweep (var empty) — 2026-12-31

Swept both watched repos from `memory/watched-repos.md` (`ukiyo-p/ukiyo`, `ukiyo-p/aeon`). One PR shipped, one repo skipped with a logged hand-off.

### ukiyo-p/ukiyo — shipped: operator protection view and repair lever

**Pick:** open issue [#74](https://github.com/ukiyo-p/ukiyo/issues/74) (tier `low-s`, P2, complexity M, no labels). It became eligible only this morning: its `## Dependencies` blockers #59 and #43 closed when PRs #107 and #100 merged, so `feature-pick-issue.sh` returned it for the first time. `feature-open-pr.sh covered ukiyo-p/ukiyo feat/operator-protection-status 74` → exit 1 (nothing covered it).

**PR:** https://github.com/ukiyo-p/ukiyo/pull/119 — open, `mergeable=MERGEABLE`, `mergeStateStatus=BLOCKED` (CODEOWNER), +2494/-0, 1 commit (`98f0cd2`). `Closes #74` verified: `issue-open` exits 0.

**What it does.** Five crates already produce the facts an operator needs — deficits (`storage-requirement`), withheld quarantines (`storage-integrity`), drain deadlines (`storage-migration`), held-back copies (`storage-scheduler`, `storage-replication`). Nothing reconciled them. `crates/storage/storage-operator` assembles one view: per-blob standing, per-copy counting, resource inventory, drain/migration progress, owed repair, and a deterministic `render()` for the future CLI or dashboard (#95, #73 are stubs).

Two findings belong to no subsystem and were invisible before: `Gap::Unclaimed` (a short blob that no restore action, planned copy or held copy names — nothing in flight will close it) and `Gap::Unpinned` (copies with no requirement pinned, which `RequirementLedger::outstanding` cannot see because it iterates pinned blobs only).

**Design load-bearing to review:**
- It measures, never relays. A plan's `satisfied` flag cannot mark a still-short object healthy; `StatusError::ScrubNotApplied` refuses a scrub report whose corrupt findings the measured snapshot doesn't carry (added mid-build when the suite caught that contradiction — it rendered one copy as both counted and corrupt).
- Repair is inert. `trigger_repairs` returns the same list `proposed_repairs` shows, gated on `Grant::Repair`; an `Observe` requester is refused by name; a blank principal cannot be a requester at all. Nothing is written, so the next read is the only record.
- Disclosure gate: control-escaped (a reason cannot forge a `repair:` line), bounded to 200 chars, key-shaped runs replaced and **counted**, `-----BEGIN` fields replaced whole, names containing key words withheld (whole-word match, so `feedback`/`monkey` pass). Capability names and failure-domain *values* are never surfaced — only counted.

**Verification:** `cargo test -p storage_operator` 27 pass (7 unit + 20 integration); `cargo test --workspace` 396 pass, 0 fail; `cargo fmt --all --check` clean; `cargo clippy --no-deps -p storage_operator --all-targets -- -D warnings` clean. Two guards mutation-tested and reverted: disabling the key-material name refusal fails `a_capability_name_and_a_domain_value_are_never_surfaced`; disabling the scrub check fails `a_scrub_whose_findings_were_never_applied_is_refused`. Strictly additive — no existing crate file edited (all are owned by open PRs #101/#109/#111–#114), no `docs/**` touched so no OKF `human_reviewed` reset, `Cargo.lock` left uncommitted.

### ukiyo-p/aeon — skipped

`feature-pick-issue.sh` returns 13 `ai-build` candidates and aeon has one open PR (#116, unrelated), so this is not a coverage skip — it is wall clock. Walking in order:

- **#109** ruled out: its own body states "Decisions required before implementation… per STRATEGY.md, sign off on (1) the `metadata.pre/post/cache` schema, (2) `uses:` handling…" — building it is an unapproved architecture decision. #111–#115 are that chain's implementation phases, gated on #110's sign-off.
- **#110** (the ADR that produces the decision) is buildable but was left: it is a second unreviewed architecture proposal landing while seven ukiyo PRs and aeon #116 already wait on a human.
- **#90** ruled out: the umbrella whose units are #102/#103/#104/#106/#107; PR #100 merged 10:58Z and shipped its writer.
- **#104** ruled out as already satisfied: all three capture assertions in `scripts/tests/test_skill_log.sh` pass against `diel-cloud.yml`'s `Capture skill output` step — including the one its body records as failing on main.
- **#102** is genuinely open (`covered … feat/skill-log-fact-parity 102` → exit 1) and is the next run's first job: its criteria are "update core skills and the runner so all three records agree", and `grep skill-log.sh skills/*/SKILL.md` returns zero of 89 files — every skill still hand-writes its log entry. That is visible as live drift: `verify --skill prd-issues` fails on `memory/logs/2026-12-30.md` (has `- time:`, missing `- run:`/`- status:`, mode `create (…)`), and `test_skill_log.sh` FAILs on main for the same reason. A parity gate over a 13-file skill conversion plus the workflow that dispatches this agent did not fit the 25 minutes left after the ukiyo build; the 2026-12-29 pass declined the same job on the same grounds.

## Summary

- Read `memory/MEMORY.md`, today's and the last 7 days of `memory/logs/`, `memory/watched-repos.md`; ran the repair/`build:` interceptions (no `var` supplied → watched branch).
- **Shipped** ukiyo-p/ukiyo #74 as PR [#119](https://github.com/ukiyo-p/ukiyo/pull/119) (new crate `storage-operator`, 27 tests, workspace green). Open, not merged — CODEOWNER review required.
- **Skipped** ukiyo-p/aeon with the per-candidate reasons above; hand-off recorded to start next run at #102.
- **Logged** one consolidated `### feature` block in `memory/logs/2026-12-31.md` via `scripts/skill-log.sh` (status `FEATURE_OK`); `skill-log.sh verify --skill feature` reports the records agree.
- **Notified** once, rich per-repo message for the shipped PR (`./notify -f`, queued `b811be29`). No notification for the skipped repo, per §A10.
- Follow-ups for the operator: review throughput is the binding constraint (7 open bot PRs on ukiyo, all `BLOCKED`; #119 is +2494 lines so auto-merge will gate it on `SKIP:size-cap`), and aeon PR #116 should merge so future runs stop rediscovering the fresh-clone git-identity/`gh auth setup-git` prerequisites this run needed again.
