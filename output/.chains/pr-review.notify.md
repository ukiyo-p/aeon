### pr-review
- time: 2027-01-02T08:12:41Z
- run: 53270534656
- mode: write
- status: RUN_UNSET
⚠️ PR Review

**PR Review - 2027-01-02**
Reviewed 1, skipped 0 (drafts: 0, bots: 0 [same-model 0], dup-SHA: 0, bot-reviewed-recently: 0).
- [ukiyo-p/aeon#178](https://github.com/ukiyo-p/aeon/pull/178): blocked - 1 critical, 1 issues
  - [CRITICAL] docs/CONFIGURATION.md:208 - with Contents: write and a main bypass, the reviewer App token can be minted by any skill run on main (#165 was closed without a fix), so a run can push straight to main.
  - [ISSUE] apps/dashboard/lib/secrets-catalog.ts:263 - the setup text names only the diel-cloud.yml federation policy, so certification gets a refused token.

🔗 https://github.com/ukiyo-p/aeon/pull/178
