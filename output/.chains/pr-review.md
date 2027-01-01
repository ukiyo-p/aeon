### pr-review
- time: 2027-01-01T21:00:31Z
- run: 53198686537
- mode: write
- status: RUN_UNSET
I reviewed ukiyo-p/ukiyo#113 at its new head, 08c64f1, and posted a discussion-needed verdict: all 12 claimed fixes hold, but I found one new issue in the test harness.

**Verdict**: discussion-needed
The conformance harness can leave test blobs under the archive prefix, and a persistent bucket then keeps them across runs.
reviewed: 08c64f1eef10

**Findings** (also posted as inline comments):
- [ISSUE] crates/storage/adapters/s3/tests/conformance.rs:60 - each rule writes under `conformance-<rule>-<n>`, and that prefix repeats from run to run because the counter restarts at 0 in every process. It also sits inside the archive's own prefix (`UKIYO_S3_PREFIX`). When a rule fails, its cleanup never runs. On any bucket that is reused between runs, such as the planned CI wiring in #104:
  - one failure makes later runs fail too (`put_is_create_only` gets `AlreadyExists`, and the list-order rule sees extra entries);
  - the real archive's `list()` reports the leftover test blobs as stored blobs.

  Suggested fix: add the process id and a timestamp to the prefix (as the connect probe's key already does), or use a test prefix outside the archive's, and clean up in a `Drop` guard so it still runs when a rule fails.

**Claimed fixes at 08c64f1** (all 12 threads marked fixed by pr-rework hold):
- A missing bucket is reported as `Unavailable` in get, sync and delete.
- `Debug` hides both credentials.
- `durable_reopen`, addressing style and backend name are now config fields.
- The connect-time double-write probe works under `{prefix}/.probe/` and never shows up in `list`.
- In `sync`, a failed or non-404 follow-up GET is now `Unavailable` instead of `NotFound`; tests for the 404 and 500 cases were added.
- The module docs now say where the probe key lives.

**Other checks:** the skip helper returned `review:bot-different-model`. No other bot reviewer had posted in the last 30 minutes, so nothing was skipped. After the review was posted, the thread-cleanup script resolved 3 outdated threads.

## Summary
- Reviewed 1, skipped 0. ukiyo-p/ukiyo#113 — https://github.com/ukiyo-p/ukiyo/pull/113: discussion-needed - 0 critical, 1 issues (review: https://github.com/ukiyo-p/ukiyo/pull/113#pullrequestreview-6586028392).
- Resolved 3 review threads on #113.
- Sent the notification through `./notify` and added the log entry to `memory/logs/2027-01-01.md` (status PR_REVIEW_OK).
- Scratch files: `/tmp/pr113-body.md`, `/tmp/pr113-comments.json`, `/tmp/pr-review-notify.md`, `/tmp/pr-review-log.md`.
- Next step: pr-rework fixes the conformance prefix and cleanup, then this PR gets another review. Merging still needs a CODEOWNER, and its `Cargo.toml` members line will conflict with #100, #101 and #112.
