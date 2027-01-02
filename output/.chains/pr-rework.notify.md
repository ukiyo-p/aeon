### pr-rework
- time: 2027-01-02T14:18:58Z
- run: 53309109231
- mode: write
- status: RUN_UNSET
**PR Rework - 2027-01-02**
Found 5 PRs needing rework (5 blocked by review, 0 labeled needs-rework).
Skipped 4 (approve-ready / architecture-gated / CodeQL test-key threads)
Reworked 2:
- [ukiyo-p/ukiyo#101](https://github.com/ukiyo-p/ukiyo/pull/101): 0 critical, 1 issue
- [ukiyo-p/ukiyo#114](https://github.com/ukiyo-p/ukiyo/pull/114): 0 critical, 2 issues

Needs you on [ukiyo#114](https://github.com/ukiyo-p/ukiyo/pull/114): the CRITICAL that `catalog_migrate` prints outside crates/observability, which the no_bypass test refuses. Fixing it means new observability events or a test allowance. Also the replay-ordering threads. DB-backed tests did not run here; CI will.
