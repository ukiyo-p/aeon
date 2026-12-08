Implemented issue #9 in `ukiyo-p/ukiyo`. Policies now use typed failure-domain kinds, reject duplicate domain requirements and empty class allowlists, and report whether requirements are satisfied, still achievable, or unsatisfiable with reasons. I also fixed the placement crate’s compile errors so it can be built.

The four policy tests passed, along with formatting and diff checks. Changes are committed and pushed as `8daef2c` on [`feat/configurable-durability-policies`](https://github.com/ukiyo-p/ukiyo/tree/feat/configurable-durability-policies).

I couldn’t open the PR: GitHub returned HTTP 403 because the token lacks `createPullRequest` permission. I also tried the REST API; it returned the same denial. The run outcome is recorded in [today’s log](/home/runner/work/aeon/aeon/memory/logs/2026-12-08.md).

## Summary

- Built and pushed the durability policy changes.
- Tests: `cargo test -p storage_policy -p storage_placement` — passed.
- Follow-up: grant PR creation permission and open a PR closing issue #9.
