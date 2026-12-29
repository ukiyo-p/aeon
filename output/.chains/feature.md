✅ Feature Built - ukiyo-p/aeon #98

**Feature Built - 2026-12-29 - ukiyo-p/aeon**

Optional mise dev environment (`.mise.toml`)

A fresh clone can now get its toolchain and its task entry points from one file. `mise
install` gives you the Node version CI actually uses, and `mise run bootstrap`, `mise run
lint`, `mise run test` and friends do exactly what the matching `npm run` does. Nothing is
forced: npm keeps working untouched, and CI does not read mise at all.

Why this matters:
The local setup story was split across a root `package.json` that fans out over four standalone
apps, each deliberately pinned differently (dashboard on typescript@6, mcp-server on
typescript@7, and apps/cli borrowing the dashboard's `node_modules` on purpose), with shell
scripts and Python helpers alongside - so setting up a new machine meant discovering and
installing toolchains by hand, and local could silently differ from the gate. Triggered by
open GitHub issue #86. This is also the repo that dispatches this agent, so keeping its own
checkout reproducible is load-bearing.

What was built:
- .mise.toml: `[tools] node = "22"` (what the biome/format and webhook lanes install),
  `[env] _.file = ".env"` for secrets, and `[tasks]` covering all eight root scripts
  (bootstrap, lint, lint:shell, typecheck, build, test, format, format:check).
- apps/dashboard/.mise.toml, apps/mcp-server/.mise.toml: `[tools] node = "24"`, the version
  those two `ci-apps.yml` jobs install, so working inside an app uses that app's CI runtime.
- .gitignore: `.mise.local.toml` ignored, next to the existing `.env*` rules.
- scripts/tests/test_mise_config.sh (new, lane 1): 12 assertions - the file parses as TOML,
  every script has a task and every task names a real script, each task delegates to
  `npm run <name>`, every Node pin appears in `ci-apps.yml`, the two app pins equal their own
  job's `node-version` read from the workflow rather than hardcoded, and the override files
  stay gitignored.
- README.md: a "Local development" section - the plain npm path first, then mise setup and
  activation. CHANGELOG.md: one entry under Unreleased/Added.

How it works:
Each task body is literally `npm run <name>`, so the command text stays in package.json and
cannot drift into a second copy - the test enforces that shape instead of comparing two
duplicated strings. Apps stay standalone with their own pins and lockfiles; mise merges config
from the current directory upward, which is how one repo gets two Node versions without a
root workspace. Python is deliberately *not* pinned: no workflow or manifest in this repo
declares a Python version (CI uses the runner's `python3`), so pinning one would assert a
requirement nothing checks.

Honest gap: `mise` is not installed on this runner, so issue #86's criterion "mise install &&
mise run bootstrap brings a fresh checkout to a working state" is NOT demonstrated by this PR -
what is demonstrated is that the config is valid TOML, mirrors the npm scripts exactly, and
matches the CI Node pins.

Verified: `bash scripts/tests/test_mise_config.sh` 12 ok; `shellcheck -x -S warning` clean. The
suite fails when a task stops delegating to its npm script (proven by mutation, reverted before
the commit). One unrelated pre-existing failure: `test_validate_readme_catalog.sh` fails on this
branch and identically on clean main, because `validate-readme-catalog.mjs` expects a
`.github/README.md` this repo does not have - worth its own issue.

What's next:
If mise proves out locally, a follow-up can add app-level tasks (`mise run build` inside an app)
and a `ci` composite task; CI migration is explicitly out of scope for now.

PR: https://github.com/ukiyo-p/aeon/pull/98