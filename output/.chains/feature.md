✅ Feature Built - ukiyo-p/aeon - config-name readers gate

**Feature Built - 2026-12-28 - ukiyo-p/aeon**

A gate that keeps the config readers understanding both `aeon.yml` and `diel-cloud.yml`
Diel Cloud's operator config was renamed from `aeon.yml` to `diel-cloud.yml`, and every reader was supposed to accept either name - the legacy file while it exists, the new one after. Issue #72 asked for that to be confirmed for the three readers that matter (the chain runner, the run-step script, and the MCP server's skill executor). It is confirmed, and now it is locked: a new test suite extracts each reader's config-resolution block straight out of the source and runs it against throwaway checkouts, so the answer is produced by executing the code rather than by reading it.

Why this matters:
The confirmation passed - all three readers already resolve both names - but the coverage behind it did not. The rename resolver itself has tests, and the MCP server has its own test that prefers a legacy `aeon.yml`, yet nothing asserted that the two shell readers actually *use* the resolver: only a grep checking that chain-runner mentions a `$CONFIG_FILE` variable somewhere. A fork that still runs `aeon.yml` is exactly the case the bridge exists for, and a future edit that inlines a literal `diel-cloud.yml` - the natural thing to do once the rename feels finished - would have passed today's suite and silently broken every such fork. This came from open GitHub issue #72, tier `ai-build`, effort S, which the issue sweeper filed from MEMORY.md's Next Priorities.

What was built:
- `scripts/tests/test_config_name_readers.sh` (new): 19 checks. For chain-runner's "Run chain" step and for `scripts/run-skill.sh` it asserts a checkout holding only `aeon.yml` reads `aeon.yml`; one holding both reads `aeon.yml` (legacy wins while it exists); one holding only `diel-cloud.yml` reads `diel-cloud.yml`; and `DIELCLOUD_CONFIG=other.yml` overrides both.
- Same suite: the runner-workflow pick is pinned too - `diel-cloud.yml` when that workflow exists, `aeon.yml` for a checkout mid-sync - and that `run-skill.sh` reads `model:` from the file it just resolved, including when the workflow hands it a `CONFIG_FILE` outright.
- Same suite: the TypeScript reader is checked to still prefer `aeon.yml` and to open the config only through `configPath()`, plus that `config-path.test.mjs` still covers both names, so the MCP server cannot lose its half of the bridge quietly.
- `scripts/tests/ci-lanes.txt`: the suite joins lane 1 (the lightest lane, 10 suites).

How it works:
The interesting constraint is that a workflow YAML is not runnable. The test pulls the relevant lines out of `.github/workflows/chain-runner.yml` and `scripts/run-skill.sh` by literal anchor, strips the step indentation, and executes the result inside a temp directory seeded with the real `scripts/lib/names.sh` - so it is the shipped block being judged, not a paraphrase of it. Two guards keep it honest: if an anchor moves, the extraction yields no `dielcloud_config_path` call and the suite fails rather than quietly passing on nothing; and the config-name environment (`CONFIG_FILE`, `DIELCLOUD_CONFIG`, `AEON_YML`, `AEON_YML_PATH`) is cleared before each probe, because a scheduled run exports `CONFIG_FILE` - without that scrub the legacy-name cases tested the wrong thing, which is the same class of ambient-variable trap as the `SKILL_NAME` failure noted in an earlier log. Verification: 19 pass, 0 fail; hardcoding both readers to a literal `diel-cloud.yml` turns the run into 10 pass / 9 fail (reverted before committing), so the gate bites; `bash scripts/lint-shell.sh` reports no finding at or above error and nothing on the new file; the PR's `gate` and `shellcheck` checks are green.

What's next:
The bridge can now be retired deliberately instead of accidentally: when the operator drops `aeon.yml` support, this suite is the thing to delete. It also clears the #34 follow-up that has been sitting in MEMORY.md's Next Priorities since 2026-12-23.

PR: https://github.com/ukiyo-p/aeon/pull/75