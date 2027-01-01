### pr-rework
- time: 2027-01-01T18:17:20Z
- run: 53179019485
- mode: write
- status: RUN_UNSET
⚠️ PR Rework

**PR Rework - 2027-01-01**
Found 3 PRs needing rework (3 blocked by review). Reworked 0: the remaining findings are design decisions, not fixes.
- [ukiyo-p/ukiyo#112](https://github.com/ukiyo-p/ukiyo/pull/112): 4 open threads in janitor (per-resource backends on purge, crash-safe DeletePending journaling, cross-instance ledger lock, restore window start). Each needs an API or architecture call.
- [ukiyo-p/ukiyo#111](https://github.com/ukiyo-p/ukiyo/pull/111): 3 High threads in key-hierarchy (epoch key sharing, key export/reload, unpinned owner identity in from_agreement). Key handling needs formal proof and approval first.
- [ukiyo-p/ukiyo#101](https://github.com/ukiyo-p/ukiyo/pull/101): 2 threads already answered as handled; waiting on pr-review to resolve them.
Comment on the PRs with the direction you want and the next run will act on it.
