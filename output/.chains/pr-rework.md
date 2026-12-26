⚠️ PR Rework - 2026-12-26

**PR Rework - 2026-12-26**

Found 1 PR with unresolved review findings.

Reworked 1: ukiyo-p/ukiyo#80 (head `7277008` → `859ac04`, pushed to `feat/journal-field-round-trip`)

Skipped 2: ukiyo-p/ukiyo#79 (approve-ready), ukiyo-p/ukiyo#77 (approve-ready)

Finding addressed - 1 critical, 0 issues:
- [CRITICAL] `crates/storage/storage-scheduler/src/lib.rs:250` - `encode_field` rejected any field containing `%`. `main` encoded `%` to `%25` and `decode_field` still decodes `%25`, so checkpoints like `disk 95% full` could no longer be journaled. Restored the `%25` escape, corrected the comment that claimed `%25` was never written, and replaced the percent-refusal assertion with a round-trip test.

Verification: `cargo test --workspace` and `cargo fmt -- --check` clean.

🔗 https://github.com/ukiyo-p/ukiyo/pull/80