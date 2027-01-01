### pr-review
- time: 2027-01-01T19:44:11Z
- run: 53189587128
- mode: write
- status: RUN_UNSET
I reviewed ukiyo-p/ukiyo#113 and it's blocked: the create-only write can silently overwrite a payload that was already confirmed as stored.

The new head (`13fc5dc`) is a rebase of the previously reviewed `2329e0d`, and none of the maintainer decisions recorded on the open review threads have been implemented yet. GitHub doesn't let this account request changes on its own PR, so the review went up as a comment, and the helper handles the `need:rework` label in that case (I didn't check the label).

**Verdict**: blocked: create-only can silently overwrite a confirmed payload
reviewed: 13fc5dc9a402

**Findings** (also posted as inline comments):
- [CRITICAL] crates/storage/adapters/s3/src/lib.rs:497 - If the provider ignores `If-None-Match`, two writers racing on the same key both get `Ok` from the read-back check, and the first writer's stored copy is lost. The check the maintainer agreed on (at connect time, write a throwaway key twice and require the second write to be refused with `412`) isn't there, and the docs still say the rule holds on any provider.
- [ISSUE] crates/storage/adapters/s3/src/lib.rs:490 - `durable_reopen: true` is hardcoded for every endpoint, so a provider nobody has checked counts as a durable replica. The agreed fix, an `S3Config` field defaulting to `false`, is missing.
- [ISSUE] crates/storage/adapters/s3/src/lib.rs:143 - `S3Config` derives `Debug`, which prints `secret_key`. Any `{:?}` of the config puts the credential in logs.
- [ISSUE] crates/storage/adapters/s3/src/lib.rs:406 - A `NoSuchBucket` 404 is treated as `NotFound` in `get`/`sync` and as success in `delete`. A missing bucket therefore makes every blob look absent instead of reporting `Unavailable`, which is what issue #103 asks for.
- [ISSUE] crates/storage/adapters/s3/scripts/local-s3.sh:77 - The `.md5` checksum is downloaded from the same release as the binary the script then runs. It catches a corrupted download but not a replaced file. The expected digest should be pinned in the script.

I didn't repeat the reviewer's claim about the 60 s request timeout as a finding because I couldn't confirm it from the diff. That thread is still open. I found no threads with a `**Rework**: fixed in` claim to check.

## Summary
- **Reviewed:** ukiyo-p/ukiyo#113 — https://github.com/ukiyo-p/ukiyo/pull/113: blocked, 1 critical and 4 issues, at head `13fc5dc9a402` ([review](https://github.com/ukiyo-p/ukiyo/pull/113#pullrequestreview-6585657733)).
- **Reviewed 1, skipped 0** (drafts: 0, bots: 0 [same-model 0], dup-SHA: 0, bot-reviewed-recently: 0) of 1 PRs. The skip check returned `review:bot-different-model`, and no bot had reviewed in the last 30 minutes.
- **Threads:** the cleanup helper resolved 0. All open threads are the reviewer's own and are still valid at this head.
- **Files:** appended the `pr-review` entry to `memory/logs/2027-01-01.md` (status `PR_REVIEW_OK`, run 53189587128). Scratch files are in `/tmp`.
- **Notification:** one summary sent via `./notify`.
- **Follow-up:** the PR needs rework for the maintainer decisions: the connect-time `412` check, a durability field defaulting to `false`, addressing style and backend name as config fields, and correcting the create-only claim in the docs and README. It also needs fixes for the `Debug` leak, the `NoSuchBucket` handling and the checksum.
