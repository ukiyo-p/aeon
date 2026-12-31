### feature
- time: 2026-12-31T14:59:29Z
- run: 52982405980
- mode: write
- status: RUN_UNSET
✅ Feature Built - ukiyo-p/aeon #136

**Feature Built - 2026-12-31 - ukiyo-p/aeon**

SKILL.md frontmatter hooks: one runtime

A skill on Diel Cloud can now say, inside its own definition file, what it needs installed before it runs and what must be verified after it finishes. Until now that information lived in the runner's core workflow file, as one of fifteen conditional steps that only fire for a particular skill. This adds the code that reads the new declarations and runs them: it loads each setup script in the order the skill listed, stops the whole run if one of them fails, and works out a cache address for the tool the skill wants to keep between runs. Nothing changes for any skill today, because no skill has started declaring hooks yet.

Why this matters:
The workflow file is the one file an operator edits by hand, and every new skill that needs a toolchain made it bigger. #109 counted 66 steps, 15 of which exist only because one specific skill needs something. This is Phase 2 of that move. It was blocked before today: #109 says four architecture decisions need human sign-off first, and STRATEGY.md does not allow unapproved architecture. ADR-0001 was accepted and certified on main at 14:11Z, which settled the contract and unblocked the runtime. The trigger is open GitHub issue ukiyo-p/aeon#111.

What was built:
- `scripts/skill-hooks.sh` (new, 507 lines): the reader and executor. `pre` and `post` run the declared scripts in order, each in its own log group, passing the skill directory as the first argument. `cache` turns the declared cache attributes into one path, one key, and optionally one restore pattern. `check` and `records` report what a skill declared, for debugging and for the drift test.
- `scripts/validate-config.js`: invariant 8. A declared hook must be a real script inside `scripts/`, with no path traversal and no GitHub expression in it, and a skill imported from a community pack may not declare hooks at all.
- `apps/dashboard/lib/frontmatter.ts` and the upload route: an uploaded skill that declares any of the three keys is rejected with a clear 400 before any file is written.
- `scripts/tests/test_skill_hooks.sh` (new, 56 assertions, CI lane 6) and 13 new tests in `scripts/validate-config.test.js`.
- `CHANGELOG.md` and `scripts/tests/ci-lanes.txt`.

How it works:
The cache key is derived rather than declared, as `<skill>-<OS>-<arch>-<salt>-<first 12 of the key-file digest>`. That is forced: GitHub expands `${{ }}` inside the workflow file and not inside data, so a key written in frontmatter would reach the cache action as the literal text `${{ runner.os }}-v1`. The resolver substitutes the runner facts itself and digests the lockfile itself, because `hashFiles()` is a workflow expression a shell script cannot call. Restore patterns stay absent unless a skill asks for them, since two of today's cache steps omit them on purpose and a prefix restore would hand canister-audit a PocketIC server that does not match its pin. Hooks inherit the step's own path, env and output files untouched, which is the entire reason they are workflow steps: an export made inside the harness's own shell call dies with that call. The trickiest part was the trust boundary. A hook is root-capable shell outside the read-only tier, so the path is the gate, and the ADR's own pattern was not enough on its own: the `.` inside its character class lets `scripts/../../etc/x.sh` through, so traversal and expressions are rejected separately before the anchor is applied.

What's next:
Phase 3 (#112) extracts the fifteen step bodies into the scripts these hooks name, and Phase 4 (#113) swaps the conditional steps for one generic pre, post and cache step, dropping the workflow from 66 steps to 54. #133 would replace the two frontmatter readers with one shared parser; this PR follows the accepted ADR text, and the new test is what keeps them honest in the meantime.

PR: https://github.com/ukiyo-p/aeon/pull/136

All 8 CI checks pass on the PR head, including the new suite running in lane 6.

🔗 https://github.com/ukiyo-p/aeon/pull/136
