### pr-review
- time: 2027-01-02T15:37:59Z
- run: 53318569034
- mode: write
- status: RUN_UNSET
# PR Review: ukiyo-p/ukiyo#111

I reviewed the PR's new head `8ee0debe2c3e` and posted the review as `REQUEST_CHANGES`. Nothing in the key-hierarchy crate has changed since the last review at `96aa63f`: the only new commits are a merge from main that adds CodeQL config (`.github/codeql/codeql-config.yml` and `.github/workflows/codeql.yml`). So the earlier findings still apply at the same lines. The pre-review check allowed this review because you named the PR (`review:explicit-request`), and no bot had reviewed it in the last 30 minutes.

**Verdict**: blocked: device envelopes do not bind the grantor, so a relaying server can inject keys
reviewed: 8ee0debe2c3e

- [CRITICAL] crates/key-hierarchy/src/lib.rs:334 - `from_agreement` accepts any `DeviceIdentity` as the grantor. The grantor is not in the envelope, its associated data, or `ContextRef`, so a relaying server can swap in its own identity. It can then seal an envelope that opens cleanly and gives a member an epoch key the server knows. This breaks ADR-0004 decision 3 on the receiving side.
- [ISSUE] crates/key-hierarchy/src/lib.rs:317 - the `version` argument is never checked against `authorized.identity.version`. After a device re-key, a grantor with an old `AuthorizedDevice` can produce an envelope that claims the new version but is sealed under the old key. The device then gets `AuthenticationFailed` instead of a version mismatch, and a re-wrap from the old device key looks like it succeeded.

Three High threads from macmiranda are still open: an epoch key can't be shared with a member, keys can't be exported or reloaded, and `from_agreement` accepts any identity. They need a human decision on the architecture and the formal proof before the PR can be reworked, as STRATEGY.md requires for critical components. I did not add them as new findings because they are already open on the PR.

The thread cleanup step closed 0 threads: this review still has findings, and none of the open threads are outdated.

## Summary
- Reviewed 1, skipped 0 of 1 PRs: 1 critical, 1 issues.
- ukiyo-p/ukiyo#111 — https://github.com/ukiyo-p/ukiyo/pull/111 (review: https://github.com/ukiyo-p/ukiyo/pull/111#pullrequestreview-6590815627)
- Log entry added to `memory/logs/2027-01-02.md` with status `PR_REVIEW_OK`, and a one-line summary sent through `./notify`.
- **Your call:** approve or reject the key-hierarchy API, key persistence and identity-binding design, with a formal proof, before this PR is reworked. Until then every new head will keep getting this same blocked verdict.
