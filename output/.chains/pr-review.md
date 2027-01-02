### pr-review
- time: 2027-01-02T15:05:06Z
- run: 53314444368
- mode: write
- status: RUN_UNSET
I reviewed the 5 open PRs in the two watched repos. Two had new commits and got reviews: ukiyo#101 is approved, and ukiyo#114 still has one open issue. The other three were already reviewed at their current commits and were skipped. ukiyo-p/aeon has no open PRs.

## ukiyo-p/ukiyo#101: carry an archive inventory off-box
**Verdict**: approve-ready - no blockers.
reviewed: 252131692955

- The fix claimed in the earlier discussion-needed review is real. Surviving copies the export never recorded used to pass without a size check. They are now checked against the blob's recorded size, and two new tests cover copies with new IDs at the wrong size and at the right size.
- Of the two older threads from macmiranda, one is outdated. The other is already handled in the code: custom domain kinds go through `check_domain_kind`, and a test covers it.
- CI is green.

## ukiyo-p/ukiyo#114: store the archive catalog behind one persistence boundary
**Verdict**: discussion-needed
The membership replay-ordering finding is still open with no fix; the migration-name, metadata-append and catalog_migrate findings are fixed at this head.
reviewed: 061112260b23

- [ISSUE] crates/catalog/catalog-store/src/lib.rs:347 - membership history is re-sorted by time then event ID before it is checked, and nothing refuses a new event dated earlier than the last stored one. Two consequences:
  - A backdated role change is accepted after a revocation.
  - A revocation in the same second as its grant can be refused, so the member keeps access.

The three fixes claimed since the last review hold:
- **Migration tool output:** `catalog_migrate` now has a file-by-file exception in the observability `no_bypass` test.
- **Replaced migrations:** `apply` and `reverse` now refuse a migration whose name on disk differs from the recorded one (`NameMismatch`).
- **Metadata after the fact:** a new `BEFORE INSERT` trigger refuses metadata rows for an object written in an earlier transaction. The object write is a single top-level transaction, so this check is sound.

Both new tests ran and passed in the "Catalog persistence (PostgreSQL)" CI job.

## Skipped (already reviewed at the current commit)
- ukiyo-p/ukiyo#126
- ukiyo-p/ukiyo#112
- ukiyo-p/ukiyo#111

## Summary
- Reviewed 2, skipped 3 (drafts: 0, bots: 0 [same-model 0], dup-SHA: 3, bot-reviewed-recently: 0) of 5 PRs; 1 issue, 0 critical in total.
  - ukiyo-p/ukiyo#101 — https://github.com/ukiyo-p/ukiyo/pull/101: approve-ready - 0 critical, 0 issues
  - ukiyo-p/ukiyo#114 — https://github.com/ukiyo-p/ukiyo/pull/114: discussion-needed - 0 critical, 1 issues
- Review threads:
  - Closed 1 fixed thread on ukiyo-p/ukiyo#101.
  - None closed on the other four. On ukiyo-p/ukiyo#114, the three fixed threads stay open because the thread-closing script only closes threads GitHub marks as outdated, and these aren't.
- Sent one notification and added the log entry to `memory/logs/2027-01-02.md` (status `PR_REVIEW_OK`). No repo files changed.
- **Follow-up:** the replay-ordering fix on ukiyo-p/ukiyo#114 is left to pr-rework or the operator. Someone needs to close the three fixed #114 threads by hand, or a new commit will mark them outdated.
