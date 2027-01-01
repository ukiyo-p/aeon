### pr-review
- time: 2027-01-01T17:33:39Z
- run: 53173566953
- mode: write
- status: RUN_UNSET
# PR Review, 2027-01-01

I checked 11 open PRs in the two watched repos. I reviewed 2 and skipped 9, because those 9 already have a review at their current head. Neither reviewed PR has any critical findings or issues.

## ukiyo-p/ukiyo#119: feat: give operators one view of protection, and one lever
**Verdict**: approve-ready - no blockers.
reviewed: 8443b79b34cf

- **What was checked:** the one new commit since the last approve-ready review, plus macmiranda's open **High** thread at `crates/storage/storage-operator/src/lib.rs:1109`. That thread says that after a successful repair, the same scrub report returned `ScrubNotApplied`, and that unreadable findings were never checked.
- **The fix holds.** The new `finding_reflected` accepts a scrub finding only in two cases:
  - the measured snapshot shows the damage, or
  - the replica's `last_write_unix` or `last_existence_check_unix` moved forward after the scrub.
- **Only real evidence moves those timestamps.** In `storage_integrity` they advance in just two places: `commit_repair` (lib.rs:525-529) and a later scrub that reads the copy as healthy (lib.rs:134). A clean read-back never marks a copy available again, so an unreadable finding can't be cleared without an actual repair.
- **Tests and CI:** 3 new tests cover a corrupt copy that was repaired, an unreadable finding that was never applied, and one that was applied. The `test` check passes.

## ukiyo-p/ukiyo#101: feat(export): carry an archive inventory and its durability promises off-box
**Verdict**: approve-ready - no blockers.
reviewed: 560fb5a02d48

- **The blocking finding is fixed.** The previous review blocked this PR because `Cargo.lock` had no entry for the new crate. At 560fb5a it has a `storage_export` 0.1.0 entry, and its dependencies (`storage_model`, `storage_policy`) match the crate's `Cargo.toml`. The `test` check (`cargo test --workspace --locked`) now passes.
- **Two older claims re-checked at this head.** macmiranda's threads were answered "already handled", and both hold in code:
  - Custom failure-domain kinds go through `check_labels` (lib.rs:759-785).
  - The replica minimum is parsed with `usize::try_from` (lib.rs:639).

## Skipped (already reviewed at this head)
- ukiyo-p/ukiyo#128, #127, #126, #114, #113, #112, #111
- ukiyo-p/aeon#140, #137

## Thread cleanup
- 2 threads resolved: 1 on ukiyo#119 (`storage-operator/src/lib.rs`) and 1 on ukiyo#101 (`Cargo.toml`).
- No threads resolved on the 9 skipped PRs.
- **Still open, needs you:** 2 threads by macmiranda on ukiyo#101. Their last reply says "already handled" rather than "fixed in", so the cleanup script leaves them open. I checked both fixes in the code; you can resolve them by hand.

GitHub wouldn't accept APPROVE on either PR because this account opened them. Both were posted as comments and recorded as approve-ready.

## Summary
- **Reviewed:** 2 PRs, 0 critical, 0 issues.
  - ukiyo-p/ukiyo#119 — https://github.com/ukiyo-p/ukiyo/pull/119 (review: https://github.com/ukiyo-p/ukiyo/pull/119#pullrequestreview-6584986434)
  - ukiyo-p/ukiyo#101 — https://github.com/ukiyo-p/ukiyo/pull/101 (review: https://github.com/ukiyo-p/ukiyo/pull/101#pullrequestreview-6584986804)
- **Skipped:** 9 PRs, all already reviewed at their current head.
- **Sent:** one combined notification ("Reviewed 2, skipped 9").
- **Logged:** status `PR_REVIEW_OK`, run 53173566953, in `memory/logs/2027-01-01.md`.
- **Files:** only scratch files under `/tmp`; no repo changes besides the log entry.
- **Follow-up:**
  - Resolve the 2 "already handled" threads on ukiyo#101.
  - ukiyo#119 and #101 are now approve-ready and need a code-owner review to merge.
