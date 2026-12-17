✅ Feature built: ukiyo-p/ukiyo simulated storage backend

*Feature Built - 2026-12-17 - ukiyo-p/ukiyo*

**Simulated storage backend with fault and latency injection**

Ukiyo's storage layer can now be tested against a resource that lies, stalls and loses data on command. The `adapters/simulated` crate implements the same `BlobBackend` interface a real disk or provider adapter would, but keeps everything in memory and adds a control panel: a test can take one resource offline, make the next two writes fail and the third succeed, silently rot a stored file, or make reads cost 250ms without the test actually waiting 250ms.

Why this matters:
The backend contract and conformance suite landed this morning (#34 merged at 03:56Z), and until now the only thing that satisfied them was the in-memory reference implementation - a backend that by design never fails, never delays and never loses data. Every failure path in the storage stack (replication, migration, integrity scrub, drain) was therefore untestable without a real provider, which is why #30, #31 and the last criterion of #54 were all parked behind this issue. This is sequence item 4 in the architecture doc's implementation plan, and it unblocks the whole test tier above it.

What was built:
- `crates/storage/adapters/simulated/src/lib.rs`: `SimulatedStore` (shared payloads, fault programme, counters) and `SimulatedBackend` (a handle over it, implementing `BlobBackend`). Faults come in two shapes - `Fault::outage` fails every matching call until cleared, `Fault::transient(op, n, reason)` spends itself after `n` calls so a retry survives - and can be scoped to a single blob with `.on_blob(id)`. `corrupt(blob, bytes)` and `lose(blob)` damage stored data from outside the handle that reads it. `set_latency` plus `stats` account the delay a slow resource would have cost.
- `crates/storage/adapters/simulated/tests/conformance.rs`: the full eight-rule contract suite run against the simulator, so it is held to exactly the same observable behaviour as a real adapter.
- `crates/storage/adapters/simulated/tests/placement.rs`: executes a real `storage_placement::plan` against three simulated resources, reads every copy back, and lets `storage_policy::evaluate` judge the snapshot the writes actually produced - under an outage, a transient fault, silent corruption, a lost replica and configured latency.
- `crates/storage/adapters/simulated/Cargo.toml`: path dependencies on `storage_backend` and `storage_model`, with the contract, core, placement and policy crates as dev-dependencies. No new external crates.

How it works:
Every handle over one store shares its payloads, faults and counters, which is what lets a test break a resource from outside the code path that observes the consequence. A fault is matched before the store is touched, so a rejected operation writes nothing and counts nothing, and it is reported as `BackendError::Unavailable` - the same error a real adapter returns for an unreachable or full resource. Latency is accounted arithmetically (`calls x configured_latency`) instead of slept, so the suite stays deterministic and runs in milliseconds; a faulted call accounts none. The store declares `durable_reopen: false` because its payloads are in memory, which means the conformance suite skips the reopen rule for it rather than passing it by accident, and a simulated replica can never be counted as durable.

What's next:
Sequence item 5 is the local filesystem adapter (#29), the first backend that actually persists bytes; #30 and #31 (failure-injection and migration reconciliation suites) and the drain coverage #56 left open are now buildable on this simulator. The PR suggests, but deliberately does not make, the one-paragraph edit to `docs/architecture/storage-resilience-core.md`, since touching it would reset an accepted document's OKF certification inside a code PR.

PR: https://github.com/ukiyo-p/ukiyo/pull/58 (CI `test` green in 10s, MERGEABLE/CLEAN, 30 new tests, workspace 83 passing / 0 failing)

🔗 https://github.com/ukiyo-p/ukiyo/pull/58