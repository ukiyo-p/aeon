### feature
- time: 2026-12-31T13:26:09Z
- run: 52971304450
- mode: write
- status: FEATURE_OK
Ran the `feature` skill (mode `write`, `${var}` empty) on the **watched** branch: swept both entries in `memory/watched-repos.md`, shipped one PR on the repo that had eligible work.

## Shipped: ukiyo-p/aeon - ADR-0001, SKILL.md frontmatter hooks

PR: https://github.com/ukiyo-p/aeon/pull/126 (open, not merged)
Issue: ukiyo-p/aeon#110, tier `ai-build` - `Closes #110` verified with `feature-open-pr.sh issue-open`, which exits 0.
Branch `docs/adr-0001-skill-frontmatter-hooks`, commit `d3b6dc12`, docs-only.

**Why this issue.** #110 is the first sub-issue of #109, which wants the per-skill setup steps in `diel-cloud.yml` moved into `SKILL.md` frontmatter. #109 itself says four architecture decisions must be signed off before its Phase 2-4 work lands, and `STRATEGY.md` forbids an architecture decision proceeding without human approval. So #111-#115 were blocked on an artifact that did not exist. #110 is the only step in that sequence that is not itself gated on approval, because it produces the thing approval attaches to.

**What the ADR decides.** A flat-list `metadata.pre`/`post`/`cache` schema; cache keys derived by a resolver rather than declared; `foundry-rs/foundry-toolchain` converted to a pinned fail-closed installer with the three cache steps collapsed into one generic step; failure and timeout semantics kept inside the scripts instead of the schema; the post hook held at its current position so it cannot mutate the record the scorer grades; and hooks honored for repo-owned skills only, with a community-pack hook as a validation error.

**Three findings that changed the design**, each verified against the files rather than assumed:

1. #109's proposed contract is not implementable as written. It puts `key: foundry-${{ runner.os }}-v1` in frontmatter, but GitHub expands `${{ }}` only in the workflow file, so a key carried through a step output reaches the cache action as literal text. Hence derived keys.
2. The repo has no YAML parser in either language. `skill_mode.sh` reads frontmatter with an awk scalar reader, `skill_requires.sh` reads a flat list of scalars, and `validate-config.js` imports only `fs` and `path`. A list-of-mappings schema would need a parser invented twice, which is what forced flat lists rather than a style preference.
3. Blanket cache `restore-keys` would be a correctness bug. Two of the three cache steps omit it deliberately, on the stated grounds that an older install is the wrong binary, so a generic step that always emitted prefix restore keys would hand `canister-audit` a PocketIC server that does not match its pin. Restore keys are therefore opt-in.

**Inventory counted live, not taken from the issue:** 66 `- name:` steps in the single `run` job, 15 conditioned on a skill name across 8 skills, and every step index cited in the ADR table was checked against the file. `Run` at line 931 and `Checkout repo` at line 301 were independently confirmed by the validator's own PASS output.

**Gates run on the branch:** `node scripts/validate-config.js` CLEAN; `bash scripts/tests/run_ci_lane.sh --check` reports 119 suites in 10 lanes with 5 excluded; the file is ASCII-only per the strategy constraint. No new test file, so no `ci-lanes.txt` change.

**CI on the PR:** the only workflow that fires on a docs-only change is `CI Gate`, and it passes on `d3b6dc12`. `ci-tests`, `ci-shellcheck`, `ci-agents-md` and `ci-harness-cli` are path-filtered to `scripts/`, `bin/`, `skills/`, `harness-adapter/` and the workflow files, none of which this PR touches, so they did not run. The two local commands above are the substance those lanes would have covered for this change.

## Skipped: ukiyo-p/ukiyo

FEATURE_SKIP: ukiyo-p/ukiyo - no buildable issue. The picker returned 11 open issues. Seven are covered by open PRs from this account, confirmed with `feature-open-pr.sh covered` (exit 0 each): #103 as PR #113, #39 as PR #111, #87 as PR #112, #94 as PR #114, #16 as PR #101, #74 as PR #119, #97 as PR #109. The remaining four were checked against `main` at `6420c16` in a fresh clone rather than from memory:

- #44 already satisfied - `storage-integrity` defines `WithheldQuarantine` and `apply_gated_scrub`, reports `already_quarantined`, and tests both the withheld and the digest-mismatch cases.
- #28 already satisfied - `crates/storage/storage-contract` holds the conformance suite, both adapters run it, and `tests/storage-contract/README.md` replaces the stub.
- #30 already satisfied - `tests/failure-injection/README.md` maps every acceptance criterion to a live suite across the local-fs, simulated and migration crash-point tests.
- #18 blocked in a way the picker cannot see. Its `## Dependencies` says "None", but open PR #114 states in its own body that #18 is one of the queued behaviours needing the catalog store #114 is building. Shipping album CRUD now would invent a second catalog store that #114 then has to absorb, so it was ruled out rather than built.

No notification for the skipped repo, per the skill's gating rule.

## Summary

- **Branch run:** watched, both watched repos swept.
- **Shipped:** ukiyo-p/aeon PR https://github.com/ukiyo-p/aeon/pull/126 - `docs/decisions/ADR-0001-skill-frontmatter-hooks.md` (new) plus a `CHANGELOG.md` entry, closing #110. Open, awaiting operator sign-off in the ADR's approval table.
- **Skipped:** ukiyo-p/ukiyo - every candidate covered by an open PR, already satisfied on `main`, or blocked on #114.
- **Notification:** one sent, for the shipped PR only.
- **Log:** appended through the writer - `skill-log: appended feature run=52971304450 status=FEATURE_OK to memory/logs/2026-12-31.md`, verified on the file.
- **Follow-up for the operator:** fill in the approval block at the end of ADR-0001. Until then #111-#113 should not merge.

FEATURE_OK
