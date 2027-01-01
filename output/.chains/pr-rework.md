### pr-rework
- time: 2027-01-01T11:15:57Z
- run: 53130057742
- mode: write
- status: RUN_UNSET
The rework pass is partial: I pushed fixes to four PRs, and ukiyo#112 and ukiyo#101 got no code change. Several threads on the four are left open, and the `need:rework` labels stay because the handover step was blocked.

Subagents were denied Bash, so I did all of it inline in throwaway clones.

| PR | Pushed | Fixed | Left open |
|---|---|---|---|
| ukiyo#109 | `aafca18` | `no_bypass` lint now skips `tests/`; the gated-scrub record reports the larger of the policy deficit and the per-blob deficits; a refused scrub record no longer suppresses the policy and deficit records | custom-domain refusal and identifier refusal: the documented "drop the whole record" contract, pinned by existing tests |
| aeon#140 | `3888edcb` | tabs and newlines can no longer forge records; top-level hooks now run first; unclosed fence, BOM and non-mapping `metadata` are handled; a non-UTF-8 `SKILL.md` no longer crashes the batch | `FM_CACHE` memoisation in `skill-hooks.sh`: I reverted my change because the shell tests couldn't be run here |
| ukiyo#111 | `d995364` | genesis endorsement must not name a previous version | key export/reload, `from_agreement` identity pinning and `WrappingKey` accessors: these need architecture approval per `STRATEGY.md` |
| ukiyo#119 | `3ba3b62` | `Deleted` replicas no longer block `ready_to_retire`; an unknown drain deadline renders as unknown | six threads: scrub report reuse, `Unsatisfiable` blobs, stale replication plan, key redaction bypasses, ID newlines, aborted migrations |

- **ukiyo#112:** not attempted this run. Its threads are janitor locking and crash-consistency design.
- **ukiyo#101:** no change. Two threads were already fixed at the current head. Truncation detection needs an export-format change, and the `SizeChanged` finding contradicts a test that pins the current behaviour.
- **Tests:** all new tests pass, except that the bash suite `test_skill_hooks.sh` could not be run here.
- **Replies:** each fixed thread got a `**Rework**: fixed in <sha>` reply. I resolved no threads and dismissed no reviews.
- **Handover blocked:** `scripts/handover.sh record` and `answered` were refused for lack of approval. The `need:rework` labels stay on, and the next run will see the remaining threads.
- **Leftover clones:** `rm` isn't permitted, so the clones remain under `/tmp/pr-rework-*`.

## Summary
- **Reworked:** ukiyo#109, ukiyo#111, ukiyo#119 and aeon#140. Thread replies are posted.
- **Skipped:** ukiyo#112 (not reached), ukiyo#101 (no safe fix), ukiyo#114/#113 and aeon#137 (discussion or awaiting review), ukiyo#128/#127/#126 (no current decision).
- **Files:** `memory/logs/2027-01-01.md` (log entry, status `PR_REWORK_PARTIAL`); notification queued.
- **Follow-up:**
  - A human should decide the contract and architecture threads listed above.
  - Approve `handover.sh` so labels clear.
  - Run `pr-rework` again for ukiyo#112 and the remaining ukiyo#119 threads.
