✅ Feature built: ukiyo-p/ukiyo durability accounting tests

*Feature Built - 2026-12-15 - ukiyo-p/ukiyo*

**Durability accounting tests: ephemeral and lost resources**

Ukiyo promises that only copies which can actually survive a failure count toward your archive's durability. Two rules enforce that: a resource only counts if it is online, and ephemeral storage never counts at all, however healthy it looks. Both rules were already implemented. Neither one had a single test. This PR adds the six tests that pin them down.

Why this matters:
Requirement REQ-STO-007 says ephemeral resources are excluded from durability accounting, and REQ-STO-006 says a shortfall must stay visible instead of quietly relaxing what you configured. Those are the two rules that stop the archive from reporting "protected" when the only copies live on something designed to disappear. The code did the right thing, but `storage_model` had no test module at all and every existing `storage_policy` test used online `Warm` resources - so a future change that started counting a cache disk or an offline NAS would have shipped with CI green. Issue #13 listed this as its one outstanding acceptance criterion.

What was built:
- `crates/storage/storage-model/src/lib.rs`: first test module for the crate (it had none). Three tests on `eligible_for_durability` - an online `Ephemeral` resource is not a durability candidate; `Hot`/`Warm`/`Cold`/`Archive` all are, so the exclusion is about ephemerality and not a blanket class filter; and each of `Degraded`, `Offline`, `Draining`, `Disabled` is excluded, with the failing state named in the assertion message.
- `crates/storage/storage-policy/src/lib.rs`: three accounting tests appended to the existing module. A fully verified copy on an ephemeral resource contributes nothing to `verified_replica_count` and nothing to `domain_counts`, so it cannot buy failure-domain diversity either. An inventory made entirely of ephemeral resources reports `Unsatisfiable` with a deficit of 1 rather than `Compliant` with a count of 1. And taking one of two resources offline escalates a two-replica minimum to `Unsatisfiable` - the report gets stricter, the configured minimum is never lowered to fit what survived.
- No production code changed: 105 insertions, 0 deletions, no workspace `Cargo.toml` edit, and no file shared with any of the six other open PRs.

How it works:
The tests exercise the same predicate every accounting path already delegates to, at both levels: the resource-level rule in `storage_model`, and the policy-level consequence in `storage_policy::evaluate`. Because nothing in the implementation was touched, the tests document the invariant as it stands rather than restating a new one. They were mutation-checked instead of assumed - deleting the `class != Ephemeral` clause fails exactly the three ephemeral tests, deleting the `health == Online` clause fails exactly the two health tests, no unrelated test breaks in either case, and no test passed under both mutations. Both mutations were reverted before the push. `cargo test --workspace` is 30 passed / 0 failed, `cargo fmt --all --check` is clean, and clippy is clean on both crates under `-D warnings`. The branch was rebased onto main mid-run because PR #33 merged while it was being written, and the suite was re-run after the rebase.

What's next:
`storage_placement::plan` still duplicates the ephemeral and health rejection inline instead of calling the shared predicate; that file is being rewritten by PR #48, so it was left alone, and collapsing those two branches is a one-line follow-up that would inherit this coverage. With #13 closed, the remaining unblocked roadmap item is #38 (document metadata leakage), which is currently blocked by the CI issue below.

Also found while picking this item:
- **OKF producer validation blocks every legacy-doc PR.** `.github/workflows/okf-producer-validation.yml` parses the base revision too, and appends `missing YAML frontmatter` for it. 14 of 16 docs have no OKF frontmatter, so adding it fails CI in the same PR that adds it - there is no way to bring a legacy doc into compliance. That blocks #38 outright and the documentation criteria of #16 and #32. The fix is about three lines: record the error-list length before the base parse and truncate after, so a legacy doc falls into the workflow's existing newly-added branch, which still rejects `human_reviewed: true`. Not shipped here because it is a `.github/workflows/` write and would bundle a second change into this PR.
- **The `covered` gate is blind in App mode.** `scripts/feature-open-pr.sh covered` resolves the actor via `gh api user`, which 403s for a GitHub App installation token, so it falls back to `github-actions[bot]` and matches none of this account's open PRs (they are authored `app/ukiyo-runner-bot`). Only its branch-existence half ran today. Coverage was verified by hand against `gh pr list` before building, but the script needs an App-mode actor fallback.
- PR #52 (opened 13:29Z today) still has no entry in `memory/logs/2026-12-15.md` - the same missing-log gap as PR #50 yesterday.

PR: https://github.com/ukiyo-p/ukiyo/pull/53

🔗 https://github.com/ukiyo-p/ukiyo/pull/53