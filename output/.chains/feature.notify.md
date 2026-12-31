### feature
- time: 2026-12-31T15:34:20Z
- run: 52988793987
- mode: write
- status: RUN_UNSET
✅ Feature Built: SKILL.md frontmatter hooks (aeon #137)

**Feature Built - 2026-12-31 - ukiyo-p/aeon**

SKILL.md frontmatter hooks: the eight skills that had private workflow steps now describe their own setup

Every skill in Diel Cloud used to need a favour from the runner's core workflow. If `vuln-scanner` wanted a security toolchain and `weekly-card` wanted an image converter, someone had to add a step to `diel-cloud.yml` that said "only do this when the skill is vuln-scanner". Over time that became 15 separate steps in the runner's single busiest workflow file - the one file the runner dispatches every skill through, and the one file an operator edits by hand. This PR moves all 15 out of the workflow and into the skills that need them, as declarations in each skill's own `SKILL.md`.

Why this matters:
The workflow was the single busiest place in the repo, and it was growing sideways: every new skill that needed a tool added another conditional step there, far from the skill it belonged to. `STRATEGY.md` requires architecture to be human-approved before implementation, and ADR-0001 has now been accepted and signed off, with the runtime itself merged as #136. What was missing was the actual content - the scripts the declarations point at. Until this PR, nothing could be declared, so the runtime sat unused. This is the step that makes #113 a deletion rather than a rewrite. Triggered by open GitHub issue #112.

What was built:
- `scripts/install-foundry.sh`: replaces three `uses: foundry-rs/foundry-toolchain` steps that all passed `version: stable`, which floats. Now pinned to release `v1.11.0`, verified against the sha256 that release publishes for each CPU architecture, and it **fails the run** if `forge` is still missing at the end. Idempotent, so a warm cache is a version read instead of a full re-download.
- `scripts/stage-arc-studio.sh`: the Arc Studio CLI install that was inline shell in the workflow, pin `1.1.3`, still failing loudly if the binary does not run.
- `scripts/stage-weekly-card-rasterizer.sh`: installs the SVG-to-PNG converter for the weekly card. Its step-level 5-minute timeout moved inside the script as a 300-second bound covering both apt commands, because `|| true` catches a failed exit but not a hang on the package-lock.
- `scripts/memory-flush-idle-gate.sh`: the only hook that produces a decision the job branches on - it writes `skip=true` when there is nothing new to flush, so the memory-flush run is skipped rather than started.
- `scripts/verify-vuln-scanner-evidence.sh`: the one post-run hook. It prints whether each staged scanner was actually invoked, so a scan that was described but never executed is visible in the log instead of in prose.
- Eight `SKILL.md` files (`memory-flush`, `vuln-scanner`, `sc-audit`, `canister-audit`, `deploy-uni-hook`, `arc-studio`, `remotion`, `weekly-card`): each now declares its own `metadata.pre`, `metadata.post` and `metadata.cache` - 12 hook paths and 6 cache entries in total.
- `scripts/tests/test_skill_hook_scripts.sh`: 127 assertions, registered in CI lane 9.
- `scripts/validate-config.test.js`: one assertion from #136 said the shipped repo declares zero hooks. That was a precondition for this work, not a property of the design, so it now pins 8 skills and 12 paths.

How it works:
The change is deliberately inert. ADR-0001 settled the schema: `pre` and `post` are ordered lists of repo-relative script paths matching `^scripts/[a-zA-Z0-9_./-]+\.sh$` - no inline shell, no arguments, no remote URLs, because a hook runs with the runner's full shell outside the read-only sandbox, so the path is the only gate. `cache` is one small attribute map (`paths`, `salt`, `key-file`, `restore-keys`) and the cache key is derived by the resolver rather than written in frontmatter, because a `${{ }}` expression placed in `SKILL.md` arrives as literal text, not as an expanded value. The five existing `scripts/stage-*.sh` were left completely untouched: they already self-guard on their first argument, and the runtime passes the skill directory as that argument, which is the same string for all five. The step bodies were extracted rather than rewritten, so reverting the workflow returns today's behaviour exactly. Verification ran against the real merged runtime, not a copy: `skill-hooks.sh check` passes for all eight skills and resolves the expected cache keys, `validate-config.js` is CLEAN on all eight invariants, and the PR's 8 CI checks pass.

Three things worth an operator's eye, all reported in the PR rather than quietly worked around. First, the resolver builds `restore-keys` from the full key, which already contains the lockfile digest - so remotion's cache can no longer restore across a dependency bump, and the ADR names that cache as the expensive one. Second, the three Foundry skills now each hold their own `~/.foundry` cache where the shared action held one. Third, `install-foundry.sh` intentionally has no skill-name guard, unlike its siblings: a guard would let a fourth skill declare it and exit successfully having installed nothing, which is the exact failure the pin exists to prevent.

What's next:
#113 swaps the 15 workflow steps for one generic pre step, one post step and one cache step, and updates `Run`'s condition to read the hook's skip output. #114 then migrates the test files that assert on the old step names.

PR: https://github.com/ukiyo-p/aeon/pull/137
