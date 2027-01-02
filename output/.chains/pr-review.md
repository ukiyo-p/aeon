### pr-review
- time: 2027-01-02T15:25:28Z
- run: 53317101433
- mode: write
- status: RUN_UNSET
PR #139 is blocked. The new CodeQL workflow doesn't run on `merge_group`, and `main` uses a merge queue that needs CodeQL results, so once default setup is turned off, nothing would be able to merge.

ukiyo-p/ukiyo#139 "ci: run CodeQL without Rust test code" (human author: macmiranda)

**Verdict**: blocked: missing merge_group trigger stalls the merge queue
reviewed: ac66e9644f8b

- [CRITICAL] .github/workflows/codeql.yml:5 - The `on:` block only lists `push`, `pull_request` and `schedule`. The `main` ruleset has a merge queue (60-minute check timeout) and a `code_scanning` rule that requires CodeQL results. With your own workflow instead of default setup, commits in the merge queue only get CodeQL results if the workflow also runs on `merge_group`. Without it, every queue entry would wait on CodeQL until the timeout and then be dropped. The fix is to add `merge_group:`, as `cargo-test.yml` already does.

I checked the rest of the change and found no other problems:
- **Excluding test code:** `CODEQL_EXTRACTOR_RUST_OPTION_CARGO_CFG_OVERRIDES: '-test'` handles inline `#[cfg(test)]` modules, and `paths-ignore: **/tests/**` handles integration tests.
- **Permissions:** each job gets only the access it needs (`security-events: write` and `contents: read`).
- **Author's evidence:** the PR says Rust results went from 16 to 0 with no extraction errors.

No `**Rework**: fixed in` threads were waiting to be checked. The thread cleanup ran and closed 0 threads.

## Summary
- Reviewed 1 PR, skipped 0 (the skip check returned `review:human`; there were no earlier reviews).
  - ukiyo-p/ukiyo#139 — https://github.com/ukiyo-p/ukiyo/pull/139: blocked, 1 critical, 0 issues. It was posted as a request-changes review with one comment on the line: https://github.com/ukiyo-p/ukiyo/pull/139#pullrequestreview-6590762433
- Sent one notification with the review summary.
- **Files changed:** `memory/logs/2027-01-02.md` got the `pr-review` entry (status `PR_REVIEW_OK`). Scratch files are in `/tmp`.
- **Next step:** the author adds `merge_group:` to the workflow triggers. The next run will review the new commit.
