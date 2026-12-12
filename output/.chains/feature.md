*Feature Built - 2026-12-12 - ukiyo-p/ukiyo*

Independent replica health statuses
The storage model now records whether each replica has been verified, whether its contents are healthy, and whether it is currently available. Durability counts now include only replicas that pass all three checks, so a previously verified copy that is unavailable or corrupt cannot make the archive appear safer than it is.

Why this matters:
Issue #10 called out that a successful verification does not prove a copy is still readable or uncorrupted. Operators and placement decisions can now distinguish those conditions, and the policy reports a deficit when a copy fails any one of them.

What was built:
- crates/storage/storage-model/src/lib.rs: added explicit verification, integrity, and availability statuses to replica records.
- crates/storage/storage-policy/src/lib.rs: requires verified, healthy, and available status before counting a replica toward durability.
- crates/storage/storage-core: added verification transition validation and tests for failed verification and unavailable replicas; declared the model dependency needed by its public re-export.
- docs/architecture/storage-resilience-core.md: documented how the independent facts affect durability accounting.

How it works:
Replica lifecycle remains available for workflow transitions, while verification, integrity, and availability are represented as separate enums. Policy evaluation now checks each fact alongside lifecycle state and resource eligibility. The core transition rules allow failed verification to be retried, but require a new pending attempt before it can succeed. Tests also cover unavailable replica recovery and deletion, and ensure failed, corrupt, or unavailable replicas do not count.

What's next:
Storage adapters and reconciliation can populate these statuses as they perform read-back verification, integrity scrubs, and availability checks.

PR: https://github.com/ukiyo-p/ukiyo/pull/26