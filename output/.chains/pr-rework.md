### pr-rework
- time: 2027-01-01T20:16:41Z
- run: 53193574617
- mode: write
- status: RUN_UNSET
I pushed no fixes this run, recorded no handover and sent no notification. The three PRs that need rework have nothing new for me to act on.

**Gate results**

| PR | Gate result | Why |
|---|---|---|
| ukiyo#112 | `rework:blocked` | 4 open threads, all design questions (below). |
| ukiyo#111 | `rework:blocked` | 3 open threads, all key-handling design (below). |
| ukiyo#101 | `rework:blocked` | 2 open threads, both already answered "already handled" at the current head, so there is nothing to change. |
| ukiyo#128, #127, #126 and aeon#140 | `skip:approve-ready` | Nothing asks for a change. |
| ukiyo#114 and aeon#137 | `skip:discussion` | `need:discussion` is for a human. |
| ukiyo#113 | `skip:awaiting-review` | Threads are open but `pr-review` has not reviewed this head yet. |
| ukiyo#119 | `skip:approve-ready` | Nothing asks for a change. |

**Why the three blocked PRs stay as they are.** The heads are unchanged since the previous run (#112 at d7ef0ff, #111 at 31a2724, #101 at 560fb5a), and there are no new human comments.
- **[ukiyo#112](https://github.com/ukiyo-p/ukiyo/pull/112):** the open threads cover purging a blob shared across resources, snapshot/journal divergence after a crash, a ledger lock across instances, and where the restore window starts. `STRATEGY.md` requires human approval before an architecture decision, so I made no speculative fix.
- **[ukiyo#111](https://github.com/ukiyo-p/ukiyo/pull/111):** the open threads cover key export and reload, persistence of root, device and epoch keys, and owner identity binding. This is auth-critical and needs approval and formal proof first.
- **[ukiyo#101](https://github.com/ukiyo-p/ukiyo/pull/101):** both open threads were verified in code at the last run. The next `pr-review` run or the operator can resolve them.

`need:rework` is still on #112 and #111 for the operator to decide. The run is logged as `PR_REWORK_NOOP`.

## Summary
- **Scanned:** `ukiyo-p/ukiyo` and `ukiyo-p/aeon` (fleet mode), 11 open PRs.
- **Reworked:** 0.
- **Files changed:** none except the run-log entry in `memory/logs/2027-01-01.md`.
- **Follow-up for the operator:**
  - Approve or redirect the design questions on ukiyo#112 and #111.
  - Resolve the two "already handled" threads on ukiyo#101 if `pr-review` doesn't.
