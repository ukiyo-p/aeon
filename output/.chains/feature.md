✅ Feature Built - ukiyo-p/ukiyo #109

**Feature Built - 2026-12-30 - ukiyo-p/ukiyo**

**A redaction chokepoint for observability (`crates/observability`)**

Every service and worker now has exactly one way to say anything: a single component that emits structured log lines, metrics and trace context, built so that a record physically cannot carry plaintext, key material, encrypted envelope bytes or the sensitive metadata the design document says the server must never see. A service cannot write a log line on its own, and if it tries, the build fails.

Why this matters:
`docs/architecture/overview.md` requires that "observability must exclude plaintext, secrets and sensitive metadata", and `metadata-exposure.md` goes further - it names the exact leak risk: `JobEvent::Failed { reason }` is an unconstrained `String` that gets written into a durable, append-only journal. Until today the requirement lived only in prose, enforced by reviewer attention, and no component emitted anything at all, so every service that comes next would have invented its own `format!` call. This came from open GitHub issue #97 (low-s tier, P2, complexity M, no blockers). It turns a documented rule into a type, before the three services that would break it exist.

What was built:
- `crates/observability/src/lib.rs`: `Observer` (the emitter), `Draft` (the builder that ends at one chokepoint), `Record::line` (the only log formatter in the workspace), `Sink`/`Clock` traits, `StdoutSink`, `Recorder`, `TraceContext`, plus the closed vocabularies - 8 event kinds, 24 metric names, `Label` projections of the real domain enums, and 12 `ReasonCode` causes. Seven domain reports: `report_policy`, `report_scrub`, `report_gated_scrub`, `report_repairs`, `report_journal`, `report_migration_step`, `report_migration_progress`.
- `tests/redaction.rs` (12 tests): every text-accepting slot is offered a passphrase, a 256-bit key as hex, a base64 envelope, a plaintext media path, a PEM header and a 4 KB string. Each is refused, or emitted without the text.
- `tests/reporting.rs` (16 tests): the PRD's metric families reported from the real types - verified replicas against policy, open deficits, job outcomes, scrub results, migration progress - and the trace link from an orchestrator run into the jobs it dispatches.
- `tests/no_bypass.rs` (4 tests): fails the build when any file outside the crate mentions `println!`/`eprintln!`/`print!`/`dbg!`/`stdout`/`stderr`/`tracing::`/`log::*`, when a manifest declares a logger dependency, or when the crate grows a second stream writer.
- `Cargo.toml`: one `members` line. Nothing else in the repo was touched.

How it works:
There is no constructor that takes "a name and a string". Field names come from enums, so a caller cannot name a field after a user-visible title. Identifiers are shape-checked - refused if empty, over 96 bytes, containing a byte outside `[A-Za-z0-9_.:-]` (a path, a filename with a space, a base64 envelope, a PEM header), or an unbroken run of 32+ hex characters, which is how a key or a content digest shows up when someone logs it "as an id". A reason is classified into a code and its original sentence dropped, with `reason_bytes` kept so a reader can tell a terse code from a swallowed paragraph. A payload contributes its length only - no function formats bytes into a record. If any slot carries something unrepresentable, the whole record is dropped rather than written with a hole, and the drop is counted in `Observer::refusals`, so a service that has gone quietly blind is detectable. Two REQ-STO-006 details matter: `report_policy` writes `replica_deficit` on every call including a compliant one, and an unmeasured value renders as `"unmeasured"` rather than `0` - "no deficit" and "not measured" cannot be confused. Trace ids derive from the run's own token plus a per-parent counter (`run-7` to `run-7.s1`), so a dispatched job's records name the span that scheduled them and a fault-injection scenario can assert on them without a random source.

Verified: `cargo test -p observability` 32 pass; `cargo test --workspace` **333 pass, 0 fail** across 44 suites (32 are the new crate, no existing test modified); `cargo fmt --all --check` clean; `cargo clippy --no-deps -p observability --all-targets -- -D warnings` clean. Both guards were proven load-bearing by mutation and reverted before the commit. No new dependency, no `docs/**` file touched (so no OKF `human_reviewed` reset). CI on the PR is green.

Honest limits, stated in the PR body too: shape-based refusal stops the documented failure mode, not a caller who deliberately hides a secret in a short alphanumeric job id; the bypass lint is textual, so a deliberately obfuscated writer would slip past it; and #97's adoption across the API shell, the storage orchestrator and the replication worker lands with those services - PR #100's `services/replication-worker` formats no output of its own, so nothing breaks when it merges.

What's next:
Adoption is #97's remaining slice - the replication worker in PR #100 is the first caller. The `ai-build` issues #103/#104 stay excluded by the candidate picker on a false positive (its "Related, not blocking" bullets parse as open blockers), which is worth filing as a `feature-pick-issue.sh` bug.

PR: https://github.com/ukiyo-p/ukiyo/pull/109