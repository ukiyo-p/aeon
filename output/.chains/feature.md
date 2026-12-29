✅ Feature built: replication worker (ukiyo #43)

**Feature Built - 2026-12-29 - ukiyo-p/ukiyo**

The replication worker

Ukiyo can now actually carry out its own repair plan. A new service,
`services/replication-worker`, takes the list of copies the durability policy says
the archive is missing, works out which of them are allowed to start right now
given the load and the budget, copies each blob to its destination, reads the copy
back to prove it matches, and only then writes it into the ledger as a verified
replica. If the process is killed halfway through, the next run picks up exactly
where it stopped instead of copying twice or leaving a copy unmade.

Why this matters:
Until today `services/replication-worker` was a one-line README stub, so every
planner in the repo could describe the work and nothing could execute it - issue
#43 is the piece that closes the loop between "this blob is one copy short" and
"this blob has the copies it needs". It matters most under failure: the archive's
whole promise is that a hardware loss never silently costs you redundancy, and
that promise is unprovable while no component performs replication. It also picks
up where the in-flight quarantine gate (PR #81) leaves its report, so a withheld
quarantine finally has a consumer.

What was built:
- `services/replication-worker/src/lib.rs`: `Worker::run`, one pass of the service - plan, admit, copy, read back, commit - returning a report that names every copy taken up, every copy a limit held back and why, and what policy says about the archive afterwards.
- `services/replication-worker/tests/convergence.rs`: 13 tests run over both storage backends the repo ships, including the three states a killed process really leaves behind.
- `services/replication-worker/Cargo.toml` and the root `Cargo.toml`: the crate joins the workspace.
- `services/replication-worker/README.md`: the stub replaced with what a pass guarantees and how the journal works.

How it works:
It delegates rather than reinventing: `storage_replication::plan` decides which
copies the policy needs, `storage_scheduler::admit` decides which may start under
concurrency, budget, pause and residence limits, and
`storage_replication::commit_verified_copy` is the only way a copy enters the
ledger - so a destination that would not raise the verified count is refused, and
the worker never deletes, demotes or rewrites a replica that already counts. A copy
is identified by the plan (blob plus destination) rather than by a generated id,
and its progress lives in the durable job journal, so a restart repeats the copy it
cannot prove finished, lands on the same replica identifier, and cannot spend the
same budget twice. A read-back that does not match is removed - unless something
already counts those bytes - because leaving them would make every later attempt
collide with them forever. Sources are chosen by the same trust rule policy
evaluation uses, so a corrupt or unavailable copy is never read from, and a source
that will not answer falls back to the next trusted one.

What's next:
The quarantine report from PR #81 can now feed this worker directly instead of
staying in flight, and #44's remaining criterion (re-replication restoring the
target count) is covered here. The worker is a library pass, so wiring it to a
schedule and to the resource inventory is the follow-up.

PR: https://github.com/ukiyo-p/ukiyo/pull/100

Also this sweep: `ukiyo-p/aeon` shipped nothing. Its only eligible open issues are
#78 (finish the Diel Cloud rename cleanup) and #77 (add the OrcaRouter gateway);
neither is covered by an existing PR, but #78 means rewriting the runner workflow
that dispatches this agent, and the time left after the ukiyo pass was not enough
to diff both ~700-line workflows and re-verify `eyebrow verify` plus the alias and
migration gates before touching it. Logged for the next run rather than rushed.