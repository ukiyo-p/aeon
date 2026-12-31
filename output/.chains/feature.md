### feature
- time: 2026-12-31T15:34:20Z
- run: 52988793987
- mode: write
- status: RUN_UNSET
# Feature skill - watched branch - 2026-12-31

`SKILL_VAR` was empty, so §A ran: sweep every watched repo (`ukiyo-p/ukiyo`, `ukiyo-p/aeon`), ship one open-issue PR per repo. One PR shipped, one repo skipped cleanly.

## ukiyo-p/aeon - PR #137 (shipped)

**Built:** SKILL.md frontmatter hook declarations for the eight skills that had private workflow steps, plus the five step bodies extracted into repo-owned scripts.

**Why:** open GitHub issue ukiyo-p/aeon#112 (tier `ai-build`), Phase 3 of #109. ADR-0001 is `accepted` and human-reviewed, and #111's runtime merged as #136 while this branch was in flight - so the contract was settled and the runtime was sitting unused because the scripts it names did not exist. #112 was the first candidate in picker order that is both uncovered by an open PR and buildable off main: #111 is covered by PR #136, and #113/#114/#115/#133 all need code that only exists once #113 lands.

**PR:** https://github.com/ukiyo-p/aeon/pull/137 - OPEN, `mergeable=MERGEABLE`, head `990667d1`, 17 files, +786/-2. `Closes #112` verified (`feature-open-pr.sh issue-open ukiyo-p/aeon 112` exits 0). Body ends with `<!-- aeon-model:qwen/qwen3.8-flash -->`; no `aeon-dispatch` marker, since neither dispatch id was set and the run prompt carried no correlation ID.

**What changed**

| file | change |
|---|---|
| `scripts/install-foundry.sh` | new - replaces three `uses: foundry-rs/foundry-toolchain` steps that floated on `version: stable`. Pins `v1.11.0`, verifies the per-arch sha256 published by that release, fails closed if `forge` is still absent |
| `scripts/stage-arc-studio.sh` | new - step 31's inline install, pin `1.1.3`, still fails if the binary does not run |
| `scripts/stage-weekly-card-rasterizer.sh` | new - step 34, with its `timeout-minutes: 5` moved inside as one `timeout 300` over both apt commands (ADR-0001 D4) |
| `scripts/memory-flush-idle-gate.sh` | new - step 10, still the only hook writing `skip=true` to `$GITHUB_OUTPUT` |
| `scripts/verify-vuln-scanner-evidence.sh` | new - step 42, the one post hook; reports, never gates |
| 8 `SKILL.md` files | `metadata.pre`/`post`/`cache`: 12 hook paths, 6 cache entries |
| `scripts/tests/test_skill_hook_scripts.sh` | new, 127 assertions, registered in CI lane 9 |
| `scripts/validate-config.test.js` | #136's `declared === 0` assertion was a #112 precondition; now pins `declared 8` / `checked 12` |
| `scripts/tests/ci-lanes.txt`, `CHANGELOG.md` | lane registration, one Added bullet |

The five existing `scripts/stage-*.sh` are untouched: they already self-guard on `$1`, and `skill-hooks.sh` passes the skill directory as `$1`, which is the same string for all five.

**Verification** - all re-run on the merged tree against the real `scripts/skill-hooks.sh`, not a copy:
- `test_skill_hook_scripts.sh` 127 assertions pass; `validate-config.test.js` 64 pass / 0 fail; `test_skill_hooks.sh` PASS; `test_skill_mode.sh` ALL PASS; `test_workflow_skill_alias.sh` 29/0
- `node scripts/validate-config.js` CLEAN on all 8 invariants, reporting `8 skill(s) declare frontmatter hooks, 12 hook path(s) validated`
- `run_ci_lane.sh --check` OK (121 suites, 10 lanes); `lint-shell.sh` OK; `shellcheck -x -S warning` clean on all 6 new shell files; `skill-scan.sh` exit 0 for all 8 skills
- `skill-hooks.sh check` passes for all 8; `cache` resolves the expected keys (`vuln-scanner-Linux-X64-v1`, `canister-audit-Linux-X64-v1-pocketic16.1.0`, `remotion-Linux-X64-v1-b211e5af7e42`)
- PR CI: 8 checks pass (test, gate, check x2, verify, shellcheck, skill-scan, advisory SARIF)
- Suite proven load-bearing by three reverted mutations: floating the Foundry pin, renaming the post hook, and inserting a 16th skill-conditioned `if:` into the workflow - the last is what stops a future per-skill step landing without a declaration
- No non-ASCII added; no new dependencies

**Findings reported for #113/#133**
1. The resolver emits `restore-keys = "$key-"` where `$key` already carries the key-file digest, so remotion's restore prefix is `remotion-Linux-X64-v1-b211e5af7e42-` instead of today's hash-free `remotion-${{ runner.os }}-v1-`. Any lockfile bump becomes a cold run of the cache the ADR itself names as the expensive one. Reported, not worked around in frontmatter - the declaration is what D2 specifies.
2. The three Foundry skills now each cache `~/.foundry` separately where the action shared one. Follows #109's migration map; consolidating needs a key without the dir prefix.
3. `weekly-card`'s legacy alias needs no check: hooks resolve from `skills/<dir>/SKILL.md`, so both dispatch keys reach the same hook, as ADR-0001 predicted.
4. `install-foundry.sh` deliberately has no skill-name self-guard - a guard would let a fourth declaration exit 0 having installed nothing.

## ukiyo-p/ukiyo - skipped, no notification

`feature-pick-issue.sh candidates` returned 11 open issues. Seven are covered by open PRs from this account (`covered` exit 0): #103/#113, #39/#111, #87/#112, #94/#114, #16/#101, #97/#109, #74/#119. Of the remaining four, re-verified fresh against `main` rather than carried from the log:

- **#44, #28, #30** - already satisfied on `main` (`storage-integrity` defines `WithheldQuarantine`/`apply_gated_scrub`/`BlobDeficit`; `storage-contract` and `tests/failure-injection` exist). Building them ships nothing.
- **#18** - its `## Dependencies` says "None", but open PR #114 states in its own body that #18 needs the catalog store #114 is building, so building now writes a second catalog store.

## ## Summary

**Outcome:** `FEATURE_OK` - 2 watched repos swept, 1 PR shipped, 1 repo skipped with reasons.

- Shipped ukiyo-p/aeon#137 for issue #112 (open, mergeable, CI green, not merged).
- Skipped ukiyo-p/ukiyo: no buildable open issue at current `main`.
- Logged through the writer: `bash scripts/skill-log.sh append --skill feature --mode write` wrote the `### feature` entry to `memory/logs/2026-12-31.md` (run `52988793987`, status `FEATURE_OK`); `verify --skill feature` exits 0.
- Notified once, for the shipped PR only (`./notify -f`, queued `b8ef5956`); no notification for the skipped repo.
- Files touched live only in the PR branch; no writes to the Diel Cloud workspace other than the log entry through its writer.

**Follow-ups for the operator:** #137 needs a CODEOWNER review. Findings 1 and 2 above are design questions for #113/#133, not defects in this branch. `memory/MEMORY.md`'s "Next Priorities" list still names aeon #42/#43/#46 and ukiyo #75/#77/#78 for review; #136 has since merged, so that line is stale.
