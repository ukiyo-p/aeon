### pr-rework
- time: 2027-01-01T18:17:20Z
- run: 53179019485
- mode: write
- status: RUN_UNSET
I reworked no PRs this run. Three had findings, and every remaining finding needs a design decision from a human first.

| PR | State | Why nothing was pushed |
|---|---|---|
| [ukiyo#112](https://github.com/ukiyo-p/ukiyo/pull/112) | 4 unresolved threads in `services/janitor/src/lib.rs`, also labeled `need:rework` | Each fix is an architecture choice (see below). |
| [ukiyo#111](https://github.com/ukiyo-p/ukiyo/pull/111) | 3 unresolved High threads in `crates/key-hierarchy/src/lib.rs`, also labeled `need:rework` | Key-handling design. STRATEGY requires formal proof and human approval before implementation. |
| [ukiyo#101](https://github.com/ukiyo-p/ukiyo/pull/101) | 2 unresolved threads | The bot already answered both as "already handled at this head", and there is no newer human comment. The next `pr-review` should verify and resolve them. |

The four #112 findings are:
- **Purge backend:** `purge` takes one `BlobBackend` but retires every replica, so copies on a second resource are marked deleted while their payload stays. Fixing it needs a per-resource backend API.
- **Crash safety:** after a crash the snapshot and journal can diverge, and `DeletePending` is never journaled. Fixing it needs a crash-safe journal protocol.
- **Ledger lock:** there is no lock across janitor instances. Fixing it needs a cross-process locking decision.
- **Restore window:** it starts at `requested_at_unix`, so a queued request can be purgeable at once. Fixing it needs a decision-time input, which changes the `release` and `assess` signatures.

The #111 threads cover sharing an epoch key with a member, exporting and reloading keys, and the unpinned owner identity in `from_agreement`.

I cloned #112 and read the code, but made no edits. I made no pushes, handover records, label changes or thread replies.

The other 8 of 11 open PRs were skipped: ukiyo#128, #127, #126, #119 and aeon#140 as approve-ready, and ukiyo#114, #113 and aeon#137 as discussion-needed.

I logged the run as `PR_REWORK_SKIP_DESIGN` in `memory/logs/2027-01-01.md` and sent a warn-level notification asking for direction on #112 and #111.

## Summary
- Scanned ukiyo-p/ukiyo (9 open PRs) and ukiyo-p/aeon (2 open PRs) through the review gate.
- Reworked 0 PRs; skipped 8 as above.
- Files changed: only `memory/logs/2027-01-01.md`, via `scripts/skill-log.sh`.
- Follow-up: comment on ukiyo#112 and #111 with the direction you want, and the next run will act on it. Let `pr-review` resolve ukiyo#101's threads.
