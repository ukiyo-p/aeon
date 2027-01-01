### pr-rework
- time: 2027-01-01T13:10:46Z
- run: 53142860205
- mode: write
- status: RUN_UNSET
**PR Rework - 2027-01-01**
Found 1 PR needing rework (1 blocked by review, 1 also labeled need:rework).
Skipped 10 (approve-ready / awaiting-review / discussion)
Reworked 1:
- [ukiyo-p/ukiyo#112](https://github.com/ukiyo-p/ukiyo/pull/112): 0 critical, 3 issues fixed (d7ef0ff)

4 of 7 review threads are still open because they need a design decision: per-resource deletes for multi-replica blobs, a cross-instance ledger lock, snapshot/journal crash consistency, and which clock starts the restore window. The need:rework label was cleared; please decide these or re-label.
