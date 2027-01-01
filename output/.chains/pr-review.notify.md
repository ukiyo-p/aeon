### pr-review
- time: 2027-01-01T22:21:54Z
- run: 53208458536
- mode: write
- status: RUN_UNSET
**PR Review - 2027-01-01**
Reviewed 1, skipped 0 (drafts: 0, bots: 0 [same-model 0], dup-SHA: 0, bot-reviewed-recently: 0).
- [ukiyo-p/ukiyo#134](https://github.com/ukiyo-p/ukiyo/pull/134): [blocked] - 1 critical, 0 issues
  The s3-conformance skip guard greps a log that only has stdout, but the skip line goes to stderr. Skipped rules still count as passed, so a run that skips everything would go green. Fix: `2>&1 | tee` plus `shell: bash`.
