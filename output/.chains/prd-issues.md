ℹ️ prd-issues: 11 issues filed for ukiyo-p/ukiyo

## prd-issues: 11 issues filed for ukiyo-p/ukiyo

Source: `docs/product/PRD.md`. Existing issues #9-#35 cover the outcome-level requirements; this run filed the missing foundational slices (crypto crate, replication worker, contract-suite CI, and enforcement/rotation mechanisms).

**Crypto & keys**
- [#37](https://github.com/ukiyo-p/ukiyo/issues/37) Vetted crypto primitives layer - P0/L
- [#38](https://github.com/ukiyo-p/ukiyo/issues/38) Metadata leakage & key-boundary docs - P1/M
- [#39](https://github.com/ukiyo-p/ukiyo/issues/39) Key hierarchy + versioned epochs - P0/M (blocked by #37)
- [#40](https://github.com/ukiyo-p/ukiyo/issues/40) Future-only epoch rotation on membership change - P0/M (blocked by #39, #22)

**Storage resilience**
- [#41](https://github.com/ukiyo-p/ukiyo/issues/41) Policy-based placement engine - P1/M
- [#42](https://github.com/ukiyo-p/ukiyo/issues/42) Deterministic replication planner - P1/M (blocked by #41)
- [#43](https://github.com/ukiyo-p/ukiyo/issues/43) Replication-worker reconciliation service - P1/M (blocked by #42)
- [#44](https://github.com/ukiyo-p/ukiyo/issues/44) Quarantine corrupt copies, preserve verified count - P1/S (blocked by #14)
- [#47](https://github.com/ukiyo-p/ukiyo/issues/47) Verify replica integrity before commit - P1/M

**Client & CI**
- [#45](https://github.com/ukiyo-p/ukiyo/issues/45) Automatic phone backup client - P1/M (blocked by #19, #17)
- [#46](https://github.com/ukiyo-p/ukiyo/issues/46) Storage contract suite runs in CI - P1/S (blocked by #28)

Suggested start: #37 (crypto) and #41/#46 (storage/CI) - no unmet dependencies. Possible overlap with #14, #17, #21, #23, #28 worth a human skim.