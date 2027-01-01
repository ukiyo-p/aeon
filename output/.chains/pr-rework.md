### pr-rework
- time: 2027-01-01T16:19:40Z
- run: 53164446901
- mode: write
- status: RUN_UNSET
PR_REWORK_OK: I reworked two PRs and pushed fixes to their branches. I left two more for a human, because their findings need architecture decisions.

I gated 11 open PRs across `ukiyo-p/ukiyo` and `ukiyo-p/aeon`. Four needed rework, and nine were skipped (details under Skipped).

## Reworked
- **[ukiyo-p/ukiyo#119](https://github.com/ukiyo-p/ukiyo/pull/119)** (8443b79, 1 issue): after a repair, the same scrub report returned `ScrubNotApplied` and nothing rendered. A scrub finding now counts as reflected once a repair or reconciliation wrote to that copy after the scrub. Unreadable findings that were never applied are now refused (they used to be accepted). `cargo test -p storage_operator` passes, with three new tests covering these cases. I replied on the thread.
- **[ukiyo-p/ukiyo#101](https://github.com/ukiyo-p/ukiyo/pull/101)** (560fb5a, 1 critical): `Cargo.lock` had no `storage_export` entry, so `cargo test --workspace --locked` failed. I committed the lockfile update and ran `cargo test --locked -p storage_export`, which passes. I replied on the thread. The two other open threads on #101 already had an earlier "already handled at this head" reply, so I left them alone.

## Left for a human (no push)
- **[ukiyo-p/ukiyo#112](https://github.com/ukiyo-p/ukiyo/pull/112)** has four open threads that need design decisions:
  - Purging a blob with copies on several resources removes only one payload, because `BlobBackend` has no per-resource addressing. Every copy is still marked deleted.
  - The snapshot and the journal can diverge after a crash, and `DeletePending` is never recorded.
  - There is no ledger lock across instances.
  - The restore window starts at `requested_at_unix`, so a queued request can be purgeable at once. Fixing this means changing the `release` API in about 40 call sites and the record format.
- **[ukiyo-p/ukiyo#111](https://github.com/ukiyo-p/ukiyo/pull/111)** has three high-severity threads: key export and reload API, persistence of root, device and epoch keys, and `from_agreement` accepting any `DeviceIdentity`. This is auth-critical, so it needs human approval and a formal proof first.

## Skipped
- **Approve-ready:** ukiyo #128, #127, #126 and aeon #140.
- **Discussion:** ukiyo #114, #113 and aeon #137.

## Summary
- **Mode:** fleet, write.
- **Log:** I appended the `pr-rework` entry to `memory/logs/2027-01-01.md` through the writer. Run 53164446901, status `PR_REWORK_OK`.
- **Notification:** sent via `./notify`.
- **Handover:** I recorded and cleared the `need:rework` label on #119 and #101.
- **Follow-up:** the operator needs to decide the design questions on #112 and #111 before any rework can proceed.
