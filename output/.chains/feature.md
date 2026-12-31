### feature
- time: 2026-12-31T14:59:29Z
- run: 52982405980
- mode: write
- status: RUN_UNSET
Ran the **watched** branch (`var` empty): swept both watched repos, shipped one PR on the repo that had eligible work.

## ukiyo-p/aeon — SKILL.md frontmatter hook runtime (PR #136)

**Built:** the runtime that reads and executes `metadata.pre` / `metadata.post` / `metadata.cache`, so a skill's toolchain staging lives beside the skill instead of in a conditional step of the runner's core workflow.

**Why:** open GitHub issue ukiyo-p/aeon#111 (tier `ai-build`), Phase 2 of #109. It was gated because #109 lists four architecture decisions needing human sign-off and `STRATEGY.md` forbids unapproved architecture. ADR-0001 was accepted and certified on main today (v2, `human_reviewed: true`, reviewer macmiranda), which fixes the contract and unblocks the runtime. `feature-open-pr.sh covered ukiyo-p/aeon feat/skill-hooks-runtime 111` exited 1 before the build, so nothing already open covered it.

**What was built** — 9 files, +1239/-4, two commits:
- `scripts/skill-hooks.sh` (new, 507 lines) — `pre`/`post` run the declared scripts in order, each in its own log group, skill directory as `$1`, failing closed: a non-zero exit stops the sequence and the job. `cache` resolves the map to one `path`/`key`/optional `restore-keys` step output, deriving the key as `<skill>-<RUNNER_OS>-<RUNNER_ARCH>-<salt>[-<first-12-of-sha256(key-file)>]`. `check` and `records` report what a skill declared.
- `scripts/validate-config.js` — invariant 8: hook paths must match `^scripts/[a-zA-Z0-9_./-]+\.sh$`, exist in the checkout, carry no `..` and no `${{ }}`; cache attributes limited to the four the ADR names; a pack-imported skill may not declare hooks at all.
- `apps/dashboard/lib/frontmatter.ts` + upload route — an uploaded skill declaring any of the three keys is rejected before any file is written.
- `scripts/tests/test_skill_hooks.sh` (new, 261 lines, 56 assertions, lane 6), +13 tests in `scripts/validate-config.test.js`, +7 in `apps/dashboard/lib/frontmatter.test.ts`, `ci-lanes.txt`, `CHANGELOG.md`.

**How it works:** the key is derived, not declared, because GitHub expands `${{ }}` in the workflow file and not in data — a key written in frontmatter reaches the cache action as literal text. The resolver substitutes the runner facts itself and digests the lockfile itself, since `hashFiles()` is a workflow expression a shell cannot call. `restore-keys` stays absent unless asked for: two of today's cache steps omit it deliberately, and a prefix restore would hand canister-audit a PocketIC server that does not match its pin. Hooks inherit the step's `$GITHUB_PATH`/`$GITHUB_ENV`/`$GITHUB_OUTPUT` untouched, which is the whole reason hooks are workflow steps.

**Verification:** `node scripts/validate-config.js` CLEAN on all 8 invariants; `node --test scripts/validate-config.test.js` 64 pass 0 fail (51 pre-existing); `bash scripts/tests/run_ci_lane.sh --check` OK (120 suites, 10 lanes, 5 excluded); `shellcheck -x -S warning` clean on both new scripts. All 8 CI checks pass on the PR head, including the new suite running in lane 6. The first head failed `format - biome` on two TS files and therefore `gate`; a biome `format --write` touched only the added lines.

**Proven load-bearing, not assumed:** a fixture skill declaring a missing script, an inline-shell hook and an unknown cache attribute made `validate-config.js` exit 1 with three precise FAIL lines and `skill-hooks.sh check` reject the same three. The fixture was then removed.

**Findings worth recording:**
- ADR-0001 D2 accepts two scoped readers (awk in the runtime, JS in the gate) instead of a YAML dependency. That only holds while they parse identically, so the suite feeds all 20 fixtures through both and compares the parsed surface — a drift now fails lane 6 rather than surfacing as a hook CI accepted and the runner ignored.
- The ADR's own pattern is not sufficient alone: the `.` inside its character class lets `scripts/../../etc/x.sh` through, so traversal and expressions are rejected separately before the anchor.
- A negated bracket pattern needs its trailing star. `*[!A-Za-z0-9._-]` only tests the last character, so a skill directory named `a/b` passed until fixed — caught by the test, not by review.

**Not in scope:** the workflow file is untouched. Extracting the 15 step bodies is #112; swapping the conditional steps for generic ones is #113. The runtime is inert by construction — no skill declares the keys today, and nothing calls the subcommands until #113 rewires the workflow.

## ukiyo-p/ukiyo — skipped, no buildable issue

`feature-pick-issue.sh candidates` returned 11 open issues. 7 are covered by open PRs from this account: #103 as #113, #39 as #111, #87 as #112, #94 as #114, #16 as #101, #74 as #119, #97 as #109. The remaining 4 were checked against `main` at `6420c16` — still HEAD, confirmed over the API rather than from memory:
- #44 already satisfied: `crates/storage/storage-integrity/src/lib.rs` defines `WithheldQuarantine` (l.167), `apply_gated_scrub` (l.239), reports `already_quarantined` (l.204).
- #28 already satisfied: `crates/storage/storage-contract` holds `src` and `tests`.
- #30 already satisfied: `tests/failure-injection/README.md` exists.
- #18 blocked in a way the picker cannot see: its `## Dependencies` says "None", but open PR #114 states the album behaviours need the catalog store it is building, so building now invents a second catalog for #114 to absorb.

## Summary

- Repos swept: 2. PRs opened: 1. Repos skipped: 1.
- Shipped: ukiyo-p/aeon#111 → **https://github.com/ukiyo-p/aeon/pull/136** — open, not merged. `Closes #111` verified (`issue-open` exits 0). Body ends with `<!-- aeon-model:qwen/qwen3.8-flash -->`; no `aeon-dispatch` marker, since `AEON_DISPATCH_ID` is unset, `DIELCLOUD_DISPATCH_ID` is empty, and the run prompt carried no Workflow correlation ID.
- Skipped: ukiyo-p/ukiyo, with the per-issue evidence above. No notification sent for it.
- Logged through the writer: `### feature` at `memory/logs/2026-12-31.md:236`, run 52982405980, `FEATURE_OK`.
- Notified: one per-repo message via `./notify -f`, queued as `6f4ec369`.
- Deduped against today's earlier feature runs (11:33Z, 12:25Z, 13:26Z); none re-reported.

Two things for you: PR #136 needs a CODEOWNER review, and `scripts/skill-log.sh verify --skill feature` currently reports a mismatch only because `output/.chains/feature.md` still holds the previous run's artifact — it regenerates from this output, so the records should agree after the run.
