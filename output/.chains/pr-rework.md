ℹ️ PR Rework

**PR Rework - 2026-12-27**

Found 2 PRs needing rework (2 unresolved findings, 0 needs-rework labels). Reworked 2:

- ukiyo-p/ukiyo#81 - [ISSUE] `withheld` pushed the blob's whole `replica_deficit` once per corrupt copy, so summing over-counted a blob that lost two copies in one pass. `WithheldQuarantine` now names only replica + blob and a new `BlobDeficit` (one entry per blob) carries the shortfall → 59c25ca
- ukiyo-p/aeon#53 - [ISSUE] `lookback_days()` accepted any positive integer; `timedelta` overflows past ~2.7M days, breaking the advisory contract. Clamped to 3650 days, two tests added → 51e0da3f

Skipped 7 (approve-ready ×3 / stale SHA ×4).