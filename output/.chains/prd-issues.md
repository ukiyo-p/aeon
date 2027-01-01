### prd-issues
- time: 2027-01-01T20:07:44Z
- run: 53191766003
- mode: write
- status: RUN_UNSET
## prd-issues — 2027-01-01T20:07Z

**Watched repos checked** (from `memory/watched-repos.md`, `var` empty → PRD discovery):

| Repo | PRD found | Result |
|---|---|---|
| ukiyo-p/ukiyo | `docs/product/PRD.md` — read completely via the contents API; recursive tree `truncated=false`, still the only document under `docs/prd/` or `docs/product/` | planned 0, created 0 |
| ukiyo-p/aeon | none — no `docs/prd/`, no `docs/product/` (recursive tree, zero matches) | clean skip, nothing filed |

**Exit: `PRD_ISSUES_NO_NEW_WORK`** — planned 0, created 0, skipped duplicates 0, failures 0. No GitHub writes of any kind: no issues created, no existing issue edited, closed, assigned or labelled, no labels ensured (`prd-ensure-labels.sh` runs only before a create). No notification sent, per the skill's clean-run rule.

### The plan is empty because the delta is already owned

Queue read immediately before deciding: **36 open issues** (#16–#23, #28, #30, #32, #35, #39, #40, #44–#46, #54, #72–#74, #76, #84, #87, #88, #94–#96, #103, #104, #121–#125, #131), **24 closed**, **9 open PRs** (#101, #111–#114, #119, #126, #127, #128) matched to the issues they close. Matched by meaning, not title.

The PRD has not moved: the only commits ever touching it are `ad1d0186`, `a5f81acf` (#102, the S3 first-provider amendment) and `ed96e44b` (certification), all planned by the 2026-12-29 run. Since the last prd-issues run (2026-12-31T20:20Z) four commits landed on ukiyo `main` — #109 (observability redaction chokepoint, closing #97), #129 (CI fails on a stale `Cargo.lock`), **#130 (ADR-0006 v3)**, and a certification commit — plus one new issue, **#131**, filed by the operator at 19:40Z.

**ADR-0006 v3** (`accepted`, `human_reviewed: true`, reviewer macmiranda, 2027-01-01) is the only new source material. Its new clause: more than one S3-compatible backend may be in use at once, from different providers, and "nothing may assume that one backend's guarantees or properties hold for another." Each consequence maps to an existing owner:

- first provider adapter → #103 (PR #113); conformance suite in CI against a live store → #104 (blocked by #103)
- "a later provider must sit in an independent failure domain" → #88
- placement/replication across heterogeneous resources → #96, plus closed #9, #41, #42, #15
- how several backends are configured, where credentials live, how a backend is named, which properties are configured versus probed at startup → **#131, the operator's own open decision issue** (no `ai-build` label). PR #113's 19:50Z rework deferred exactly this to #131. Filing implementation ahead of that decision would duplicate #131 and breach STRATEGY's human-approval rule for architecture.
- the non-assumption property is already structural on `main`, not a gap: `BackendCapabilities` is reported per backend instance (`crates/storage/storage-backend/src/lib.rs:88`), the contract suite gates rules on the declared capability (`storage-contract/src/lib.rs:151`), `FailureDomainKind` is per resource (`storage-model/src/lib.rs:10`), and `docs/architecture/storage-resilience-core.md:22` defines a resource as a "configured backend instance, with capacity, capabilities and failure-domain attributes".

No document on `main` contradicts ADR-0006 v3 (grepped a shallow clone for single-provider / one-backend phrasing), so there is no #121-style docs correction to file. ADR-0007/ADR-0008 follow-ups re-checked and all owned by the 2026-12-31 issues: #125 derivatives, #123 HPKE export-only schedule (PR #126), #124 zeroization, #121 README gate (PR #127), #122 device re-keying (PR #128; ADR-0009 is still `proposed` and off `main`, so nothing is fileable from it). ADR-0008's "suite-keyed golden vectors" is half done on `main` — vectors are suite-keyed and an unknown suite is refused in `crates/protocol/tests/golden_vectors.rs`; the suite-2 set cannot exist before `CryptoSuite` 2 does, which ADR-0008 assigns to #17.

### Deliberately not filed

- **Multi-backend configuration / credential storage** — owned by #131, an open human decision.
- **A second S3-compatible backend adapter** — same observable outcome as #88; duplicate by meaning, excluded and flagged below rather than filed.
- **Client-side content-derived search index** — #125's body already records that "#20 owns its index strategy"; uncertain duplicate, excluded and flagged.
- **Composing the S3 provider into a running service** — #95, #96, #87 (PR #112) and #94 (PR #114) each own their composition root.
- **Unchanged deferrals, no PRD support** — `infrastructure/` deployment scaffolding, `tools/` developer utilities, a clippy CI gate (partly mooted by #129's `--locked` gate), accessibility as a standalone issue (contrast belongs in #73/#84 acceptance criteria).

### For the operator (this skill never edits existing issues)

1. Decide **#131** — it gates multi-backend configuration and credential storage; the implementation slices become fileable the moment it is answered.
2. Rescope **#88** to the later, independent-failure-domain provider, and record that ADR-0006 v3 now lets that provider be a second S3-compatible backend from a different operator (its body still says the provider is undecided).
3. Add ADR-0008's **suite-2 golden-vector set** to **#17**'s acceptance criteria.
4. Fold ADR-0007's "derivatives may be permanently absent" and the design guide's WCAG contrast targets into **#73** and **#84**.
5. **Process finding:** the 2026-12-31T20:20Z prd-issues run created #121–#125 but left no `### prd-issues` entry in `memory/logs/2026-12-31.md`, and `output/.chains/prd-issues.md` still holds the 2026-12-30 output — that run has one record of three, so the three-record gate cannot verify it. Reported for skill-health, not repaired here.
6. ukiyo is **review-bound, not planning-bound**: 9 open PRs await CODEOWNER review and the backlog already spans the whole PRD.

## Summary

- **Did:** read `memory/watched-repos.md`; confirmed and read ukiyo's only PRD in full; confirmed aeon has no PRD directory (clean skip); inspected 36 open + 24 closed issues and 9 open PRs; enumerated every commit since the last run; read ADR-0006 v3, ADR-0007, ADR-0008, #131, #125, #123, #20; verified the per-backend capability model in `storage-backend`/`storage-contract`/`storage-model` and the suite-keyed protocol vectors in a shallow clone of `main`.
- **Planned / created / skipped / failed:** 0 / 0 / 0 / 0. No GitHub writes.
- **Files modified:** `memory/logs/2027-01-01.md` (appended `### prd-issues` through `scripts/skill-log.sh append`, run 53191766003, status `PRD_ISSUES_NO_NEW_WORK`). Scratch: `/tmp/prd-issues-log-body.md`; read-only clone left at `/tmp/prd-issues-ukiyo` (`rm` is not granted).
- **Notification:** none — a clean zero-new-issues run returns in the skill output rather than sending.
- **Follow-ups:** the six operator items above, chiefly deciding #131 and reviewing the 9 blocked PRs.
