*Feature Built - 2026-12-12 - ukiyo-p/ukiyo*

Durable storage job journal
The scheduler can now record job progress in a durable, append-only journal and restore it after a process restarts. Repeating the same checkpoint is safe, and an interrupted final write is discarded during recovery so completed records remain usable.

Why this matters:
Issue #11 calls for storage operations to survive process interruption without losing progress or repeating unsafe work. The repository had an empty scheduler boundary, so this adds the durable record and replay foundation on which job execution can build.

What was built:
- `crates/storage/storage-scheduler/src/lib.rs`: versioned journal events, ordered replay, durable appends, idempotent event IDs, transition validation, and torn-final-record recovery.
- `docs/architecture/storage-resilience-core.md`: persistence contract, safe checkpoint guidance, and current limits.

How it works:
Each event is stored as a versioned line with a sequence number and event ID. Appends are synchronized before returning; replay validates event order and state transitions. Retrying an identical event ID returns its original sequence, while conflicting reuse fails. Recovery truncates only an incomplete final line and rejects malformed complete records.

What's next:
The journal is a single-process persistence primitive. Job execution, cross-process coordination, operation-specific side-effect reconciliation, and end-to-end failure injection remain follow-up work, so this PR relates to #11 without closing it.

PR: https://github.com/ukiyo-p/ukiyo/pull/27