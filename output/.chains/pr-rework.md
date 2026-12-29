ℹ️ PR Rework - 2026-12-29

**PR Rework - 2026-12-29**

Found 1 PR needing rework (1 with unresolved findings, 0 with the needs-rework label). Reworked 1: ukiyo-p/ukiyo#90. Skipped 10 (already approved / no current receipt).

**ukiyo-p/ukiyo#90** - `fix: keep simulated latency accounting past u32::MAX calls`
- [ISSUE] `crates/storage/adapters/simulated/src/lib.rs:257` - yesterday's rework only added a zero-delay early return, so a 1ns delay with a call count near `u64::MAX` still folded the count a `u32` at a time (~4.3e9 passes).
- Fix: `accounted_latency` now takes the product in `u128` nanoseconds in one step and builds the `Duration` from it, clamped at `Duration::MAX`; the zero-delay branch is subsumed. New test `a_tiny_delay_with_a_full_count_answers_in_one_step` fails by hanging (45s timeout) with the old fold restored.
- Pushed 5a19b04 → 9fe292a on `fix/simulated-latency-accounting`. `cargo test --workspace` 249 pass, fmt and clippy clean.