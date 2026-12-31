## feature - watched branch (SKILL_VAR empty) - 2026-12-31

Swept both watched repos (`memory/watched-repos.md`), shipped one PR each. Picks came from `./scripts/feature-pick-issue.sh` only; every candidate was checked with `./scripts/feature-open-pr.sh covered` before cloning.

### ukiyo-p/ukiyo - ADR-0008: HPKE for device key wrapping

**Issue #116** (low-s, P1, S, no blockers, filed at the operator's request yesterday). PR **https://github.com/ukiyo-p/ukiyo/pull/118** - **merged by `macmiranda` at 11:25:49Z** (commit `026e508`), `validate`/`test`/`certify` all green, `Closes #116` verified against the live issue before the merge; the certification commit `6420c16` set the ADR to `status: accepted`, `human_reviewed: true`. One file: `docs/decisions/ADR-0008-hpke-device-key-wrapping.md`, 156 lines, docs-only.

Decision recorded: **adopt RFC 9180 HPKE in base mode**, `KEM_X25519_HKDF_SHA256` + `KDF_HKDF_SHA256` + `AEAD_EXPORT_ONLY` (HPKE derives the wrapping key and seals nothing, so the envelope keeps XChaCha20-Poly1305, its 24-byte nonce and its existing AAD); one fresh ephemeral keypair per envelope, never reused across a `KeyGrant` fan-out; zeroization adopted; post-quantum deferred with the cost measured (ML-KEM-768 ct = 1088 B, ~1.09 GB of catalog bytes for 100k objects x 10 devices). On the wire it is a new `CryptoSuite` (2), **not** a `PROTOCOL_VERSION` bump - #106 already built that field and `UnsupportedCrypto`.

The load-bearing rejection: `mode_auth` folds `DH(sk_s, pk_r)` into the shared secret, so a later theft of the sender's long-term key recovers the key exactly as today - the option that looks stronger is the one that undoes the purchase. Forward secrecy is stated as sender-side only; a stolen recipient secret still opens that device's inbound mail. No certified document was edited; `security-architecture.md`, `threat-model.md` and `metadata-exposure.md` are named as human edits, following ADR-0007.

Ruled out first, with fresh evidence: **#103** and **#39** already covered by open PRs #113/#111; **#44** already satisfied on `main` at `c1efbba` (`WithheldQuarantine` l.167, `BlobDeficit` l.180, `apply_gated_scrub` l.239, `already_quarantined` l.204, tests at l.1040 and l.713). #93/#59 dropped out of the picker - their PRs merged at 09:57Z today. #28, #87, #94, #16, #18, #30, #74, #97 stayed on the board (one PR per repo).

### ukiyo-p/aeon - one log writer for both modes

**Issue #105** (`#90.4`, `enhancement`+`ai-build`). PR **https://github.com/ukiyo-p/aeon/pull/108** - open, `mergeStateStatus=CLEAN`, **every CI check SUCCESS** (gate, shellcheck, skill-scan, verify, nine harness smokes). 19 files, +212/-55, two commits.

Measured at pick time, not assumed: **none of the 13 enabled core skills mentioned `scripts/skill-log.sh`**, 12 instructed a direct write, and the read-only guard built its entry with inline `printf` - so read-only entries carry no `- time:`/`- run:`/`- mode:`/`- status:` (today's `auto-merge`, `github-monitor`, `skill-health` entries are bare). Changes: guard calls `skill-log.sh append --mode read-only` with explicit `RUN_FAILURE`/`RUN_CANCELLED`/`RUN_NO_OUTPUT` tokens; `append` gains `--log FILE`; `append` no longer deletes a caller-named `--body-file`; CLAUDE.md + regenerated AGENTS.md forbid the hand-built path; all 13 core `SKILL.md` Log instructions name the command.

Verification: `test_readonly_guard_log.sh` 11 -> 23 assertions, ALL PASS; `test_skill_log.sh` 36 ok / 0 FAIL, exit 0 (`main`: 29 ok / 1 FAIL / exit 1); plus `test_readonly_failure_commit`, `test_commit_results_feature_branch`, `test_git_push_retry`, `test_dry_run`, `test_memory_prep.py`, `test_skill_mode`, `test_skill_requires`, `test_skill_scan_calibration`, `test_skill_aliases`, `test_config_name_readers` all pass; `shellcheck -x -S warning` clean; workflow YAML parses; zero non-ASCII introduced.

### Two findings for the operator

1. **CI runs almost none of the test suites.** `scripts/tests/ci-lanes.txt` lists 123 suites and `run_ci_lane.sh` executes them, but no workflow references either - `ci-tests.yml` was deleted deliberately in `1e9cc64e` (2026-12-08) and nothing replaced the runner. Of 122 files in `scripts/tests/`, the only one any workflow runs is `harness_cli_smoke.sh` (`ci-harness-cli.yml:96`). That is why `test_skill_log.sh` has been failing at `main` (pre-#90 `prd-issues` record counted as "enveloped" from its first line alone) and merged anyway. Needs a decision: re-wire the lanes, or declare these suites local-only.
2. **The missing review gate is fixed.** Ruleset 28335391 now reads `require_code_owner_review: true` and `required_review_thread_resolution: true` (yesterday's run recorded both as false/absent). `do-not-merge` on #118 did not block the operator, as with #115 - it reads as an attention flag, not a wall.

Also confirmed in production during this run: the deployed writer deleted this run's `--body-file` after appending, so a retry failed on a missing file rather than on run-id dedupe - the exact defect #108 fixes.

## Summary

- **Did:** ran the watched branch end to end - read MEMORY.md and 7 days of logs, re-read live PR/issue/ruleset state (several PRs merged today, changing the candidate pool), picked per-repo through `feature-pick-issue.sh`, checked coverage with `feature-open-pr.sh`, built and shipped one PR per repo, verified both `Closes #N` claims, notified once per repo, logged through the writer.
- **Shipped:** ukiyo `docs/decisions/ADR-0008-hpke-device-key-wrapping.md` (PR #118, merged, ADR accepted, #116 closed); aeon PR #108 (guard + writer + 2 test suites + CLAUDE.md/AGENTS.md + 13 core SKILL.md files, open, CI green).
- **Files changed in the Diel Cloud repo:** `memory/logs/2026-12-31.md` (one `### feature` entry, envelope complete, deduped to this run id).
- **Follow-ups:** operator decision on re-wiring the test lanes into CI; aeon #108 needs review (it also closes #105, leaving #102/#103/#104/#106/#107 for later runs); ukiyo #74 has never been evaluated by any run and is the one unknown left on its candidate list; ADR-0008's named human edits (`security-architecture.md`, `threat-model.md`) and its follow-up implementation issues (#17 on suite 2, crypto ephemeral/export API, zeroization pass, suite-keyed vectors) are now unblocked.
