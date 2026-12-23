✅ aeon-update: sync 35 commits → PR #28

**aeon-update - 2026-12-21**

Synced 35 upstream commits → PR #28.

Upstream `aeonfun/diel-cloud` is 35 commits ahead (`d18f17c..8597ffa`). Applied **493** files cleanly, **44** need review.

This range is the **Aeon → Diel Cloud rename**: new runner `.github/workflows/diel-cloud.yml`, `qwen` as the 11th harness, and three new skills (`diel-cloud-doctor`, `diel-cloud-update`, `weekly-card`). A rename bridge (`scripts/lib/names.sh`) keeps `aeon.yml` in charge while it exists.

Two things fail on the branch as merged (verified):
- `test_all_secrets_allowlist.sh` - `messages.yml` is missing `GSC_SERVICE_ACCOUNT_JSON`
- `test_workflow_shim.sh` - 16 failed; your `aeon.yml` is still the full runner, not upstream's legacy shim

Also, `scripts/fetch_tweets_idle.py` was deleted upstream while your `aeon.yml` idle-gate step still calls it.

Manual: `aeon.yml` (upstream deleted it in favour of `diel-cloud.yml`), `scripts/resolve-harness.sh`, `harness-adapter/{run-harness,harnesses.json}`, `apps/dashboard/lib/constants.ts`, `skills/feature/SKILL.md` - 44 conflicts listed in the PR.

PR: https://github.com/ukiyo-p/aeon/pull/28

🔗 https://github.com/ukiyo-p/aeon/pull/28