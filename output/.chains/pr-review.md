### pr-review
- time: 2027-01-02T08:12:41Z
- run: 53270534656
- mode: write
- status: RUN_UNSET
I reviewed ukiyo-p/aeon#178 and blocked it. The blocker is a security problem: the change would let any automated skill run on `main` push directly to `main`, past its protection rules.

**Verdict**: blocked: model skill runs can mint a reviewer token that bypasses the main ruleset
reviewed: f207c7eb9939

- [CRITICAL] docs/CONFIGURATION.md:208 - The PR gives the reviewer App write access to code (Contents: write), and its checklist adds the App to the bypass list of the `main` ruleset. The problem is elsewhere: `diel-cloud.yml` runs have `id-token: write`, the `Run` step still gets `ACTIONS_ID_TOKEN_REQUEST_URL`/`_TOKEN`, and the reviewer App trusts `diel-cloud.yml@main`. So any model-driven skill run on `main` can get this token and push straight to `main`. The PR body says this holds "until #165", but #165 was closed as a duplicate and nothing in the repo removes those two variables. This widens a token flow, which the strategy says cannot ship without a formal proof.
- [ISSUE] apps/dashboard/lib/secrets-catalog.ts:263 - The dashboard setup text, and "add the same federation policy" in `docs/CONFIGURATION.md:208`, mention only the `diel-cloud.yml` policy. Certification also needs its own policy for `okf-review-metadata.yml`. An operator who follows these steps will have certification refused, and every document will stay `proposed`.

The PR was eligible for review: it was written by a person and had no earlier review. Moving the workflow to `pull_request_target` is safe, because it checks out only `main` and runs no code from the pull request. The new test checks exactly that.

## Summary
- Reviewed ukiyo-p/aeon#178 — https://github.com/ukiyo-p/aeon/pull/178: blocked, 1 critical, 1 issue. The review is posted as "request changes" with two inline comments at `f207c7eb9939`.
- Reviewed 1, skipped 0. The thread cleanup step resolved 0 threads.
- Sent one notification and added the `pr-review` entry to `memory/logs/2027-01-02.md` (status `PR_REVIEW_OK`).
- **Next step:** there are two fixes: certify with a separate App, or keep the model step from requesting an OIDC token. Pick one before adding the ruleset bypass. Then name the `okf-review-metadata.yml` policy in both places that describe the reviewer App setup.
