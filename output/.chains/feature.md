✅ Feature built - ukiyo-p/aeon

*Feature Built - 2026-12-24 - ukiyo-p/aeon*

Shared actor-resolution helper extraction

Three scripts that resolve which GitHub login the current token acts as now share one copy of the primitives instead of three. `valid_login()` (login shape guard) and `auth_status_login()` (awk parse of `gh auth status` stderr) moved into `scripts/lib/actor.sh`; each consumer sources the lib and keeps its own error-handling semantics.

Why this matters:
#29, #30 and #33 each independently fixed the same root cause - the token's own login was resolved wrong under a GitHub App installation token - and each named the extraction as the follow-up once their blockers merged. All three PRs have merged, the three copies are now byte-identical, and a future change to the resolution logic would have to be made in three places or drift. This closes that gap with zero behavior change.

What was built:
- `scripts/lib/actor.sh`: new shared library providing `valid_login()` and `auth_status_login()`
- `scripts/feature-open-pr.sh`: sources the lib, replaces inline awk parse with `auth_status_login`
- `scripts/dev-loop-review.sh`: sources the lib, removes local `valid_login` and `auth_status_login`
- `scripts/state_store.sh`: sources the lib, removes local `valid_login` and `auth_status_login`

How it works:
The shared library provides two primitives. `valid_login()` is a regex that rejects anything that is not a plausible GitHub login (alphanumeric with hyphens, bots ending in `[bot]`). `auth_status_login()` parses `gh auth status` stderr for the active account, with the first-listed account as fallback when none is marked active. Each consumer's full resolver (try `/user`, fall back to auth status, fall back to `github-actions[bot]`) stays in place because the error semantics differ: `review_actor()` fails closed on non-403 errors, `actor_login()` does not, and `feature-open-pr.sh` inlines the chain. The lib is sourced via `HERE/lib/actor.sh` using each script's own `HERE` variable.

What's next:
No further follow-up needed - the extraction is the end state #29/#30/#33 named. Future scripts that need actor resolution source `scripts/lib/actor.sh` instead of copying the pattern.

PR: https://github.com/ukiyo-p/aeon/pull/37