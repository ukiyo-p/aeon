### pr-rework
- time: 2027-01-01T12:53:58Z
- run: 53140732934
- mode: write
- status: RUN_UNSET
## PR Rework - 2027-01-01

I reworked 2 of the 4 PRs that needed it and pushed fixes to their branches. The other two need a human decision. `cargo test` passes for both reworked crates: `storage_operator` 36, `storage_export` 25.

**Reworked**
- **ukiyo #119** (efe05ba, 6 issues fixed):
  - Key redaction now catches `dek-<hex>`, `0x<hex>` and `AGE-SECRET-KEY-` runs.
  - Control characters in IDs are escaped when the report renders.
  - An unsatisfiable blob keeps its counts and gets an Unclaimed gap.
  - Withheld capability and domain names are redacted when a reason quotes them.
  - A replication plan targeting an ineligible resource is refused as stale.
  - Aborted or retired migrations no longer show as in flight.
  - The stray `Cargo.lock` is untracked.
- **ukiyo #101** (cf6936b):
  - Exports now end with a `T` trailer carrying the record count. The parser also requires a final newline, so a truncated export is refused. The docs are updated.
  - A copy whose size changed is left out of the policy evaluation, so a blob where every copy has the wrong size is reported short.
  - The other two threads (custom-kind key check, `usize::try_from`) were already handled at the head, and I replied saying so.
- I posted a `**Rework**: fixed in <sha>` reply on each thread a push fixed. I recorded the handover and cleared the label on both.

**Needs a human**
- **ukiyo #111** (key-hierarchy): its three High findings concern epoch-key sharing, key persistence and owner-identity binding in a critical component. They are API design calls and need human approval plus formal proof under STRATEGY.md.
- **ukiyo #112** (janitor): its findings involve multi-resource deletes, shared-blob pins, crash consistency and ledger locking, which are design calls.
- **ukiyo #119**: the ScrubNotApplied thread is still open. A report reused after a repair can't be told apart from one that was never applied, so the fix needs a design decision.

**Skipped by the gate:** 10 PRs (approve-ready, discussion, no current decision).

## Summary
- Reworked ukiyo #119 and #101, pushed efe05ba and cf6936b to their PR branches, and posted thread replies.
- Did not touch ukiyo #111 and #112 (human decision) or the gate-skipped PRs.
- Logged via `skill-log.sh` (`PR_REWORK_OK`) and sent a warn-level notification.
- Follow-up: the operator decides the ScrubNotApplied behaviour on #119 and the design direction for #111 and #112. Then `pr-review` should re-verify #119 and #101.
