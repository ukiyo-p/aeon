### pr-rework
- time: 2027-01-01T13:10:46Z
- run: 53142860205
- mode: write
- status: RUN_UNSET
I reworked one PR, ukiyo#112, and fixed 3 of its 7 open review threads. The other 4 need a design decision, so those threads are still open.

The gate scanned 11 open PRs across ukiyo-p/ukiyo and ukiyo-p/aeon. Only ukiyo#112 was eligible (blocked by unresolved threads and also labeled `need:rework`). The other 10 were skipped:
- **approve-ready:** ukiyo#128, #127, #126 and aeon#140.
- **awaiting-review:** ukiyo#119, #111 and #101.
- **discussion:** ukiyo#114, #113 and aeon#137.

**What I fixed in [ukiyo#112](https://github.com/ukiyo-p/ukiyo/pull/112)** (pushed as `d7ef0ff`, three replies posted):
- **Shared-blob pin:** an object pin on any entry that shares a blob now blocks purging that blob, even after the pinned entry was released.
- **Retry after restore:** retrying a request whose release was restored is now refused with a new `RequestClosed` error. Before, it left a phantom release that blocked later cleanup passes.
- **Ledger file names:** the ledger prefix and suffix are now stripped once, so a request id starting `ukiyo-janitor-` reopens its ledger.

`cargo test -p janitor` passes (8 + 15 tests), and `cargo fmt` is clean. Clippy is clean for janitor; its one warning is in the `storage_scheduler` crate. I added three tests for the fixes.

**What I did not fix, and why.** `STRATEGY.md` says no architecture decision proceeds without human approval:
- **Multi-replica deletion:** `backend.delete` removes one payload per blob, so copies on two resources need a per-resource delete.
- **Cross-instance ledger lock:** a second janitor instance can purge content after the first restores it, and there is no lock to prevent that.
- **Crash consistency:** after a crash the snapshot and journal can diverge, and `DeletePending` is never recorded despite the README.
- **Restore window start:** the window starts at `requested_at_unix`, so a queued request can be purgeable at once. The fix adds a `now_unix` argument to `release()`, which touches about 40 call sites.

The skill clears the `need:rework` label after a push, so the label is gone even though 4 threads remain. An operator needs to decide those four or re-label the PR. I sent this as a warn-level notification.

## Summary
- Reworked [ukiyo-p/ukiyo#112](https://github.com/ukiyo-p/ukiyo/pull/112): fixed 3 of 7 threads in `services/janitor/src/lib.rs` and `services/janitor/tests/retention.rs`, pushed `d7ef0ff`.
- Recorded the handover, cleared the label and replied on the 3 fixed threads.
- Appended the log entry to `memory/logs/2027-01-01.md` (status `PR_REWORK_OK`) and sent the notification.
- Follow-up: the operator decides the 4 open design threads on #112.
