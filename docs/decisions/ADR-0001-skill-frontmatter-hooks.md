---
format: OKF-1
id: adr-0001-skill-frontmatter-hooks
version: 3
status: accepted
created: 2026-12-31T11:34:00Z
updated: 2026-12-31T14:32:25Z
author: AI-generated (AEON feature skill)
generator: AEON feature skill (qwen/qwen3.8-flash)
human_reviewed: true
reviewer: macmiranda
review_date: 2026-12-31
---

# ADR-0001: SKILL.md frontmatter hooks replace per-skill workflow steps

- Decides: [#109](https://github.com/ukiyo-p/aeon/issues/109) sub-issue 1, filed as [#110](https://github.com/ukiyo-p/aeon/issues/110)
- Blocks: #111 (runtime), #112 (script extraction), #113 (workflow swap)
- Measured against: `.github/workflows/diel-cloud.yml` at `32e09e3c`

## Why this decision is needed before code

`STRATEGY.md` states "No architecture decision proceeds without human approval."
#109 lists four decisions that must be settled before its Phase 2-4 work lands.
This record settles them, names the alternatives each one rejects, and leaves the
approval block empty for the operator. Nothing in #111-#113 should merge while
this file says `proposed`.

## Context

`diel-cloud.yml` has 66 steps in its single `run` job. 15 of them exist only
because a particular skill needs something installed before the harness starts,
or verified after it finishes. Each new skill that needs a toolchain adds more.
The steps are not wrong; they are in the wrong file. The workflow is the runner's
core, and it is also the place an operator edits by hand (commit `f3abc9ab`).

The 15, counted live rather than taken from #109:

| # | Step | Line | Skill | Kind |
|---|---|---|---|---|
| 10 | Idle gate (memory-flush) | 367 | memory-flush | pre, emits `skip` |
| 22 | Install Foundry (vuln-scanner PoC gate) | 679 | vuln-scanner | pre, `uses:` |
| 23 | Stage vuln-scanner tools | 689 | vuln-scanner | pre, script |
| 24 | Install Foundry (sc-audit) | 704 | sc-audit | pre, `uses:` |
| 25 | Stage sc-audit tools | 714 | sc-audit | pre, script + `GH_TOKEN` |
| 26 | Cache canister-audit tools | 729 | canister-audit | pre, `uses: actions/cache` |
| 27 | Stage canister-audit tools | 742 | canister-audit | pre, script |
| 28 | Install Foundry (deploy-uni-hook) | 755 | deploy-uni-hook | pre, `uses:` |
| 29 | Stage deploy-uni-hook toolchain | 767 | deploy-uni-hook | pre, script |
| 30 | Cache Arc Studio CLI | 778 | arc-studio | pre, `uses: actions/cache` |
| 31 | Install Arc Studio CLI | 790 | arc-studio | pre, inline shell |
| 32 | Cache remotion toolchain | 808 | remotion | pre, `uses: actions/cache` |
| 33 | Stage remotion toolchain | 824 | remotion | pre, script |
| 34 | Stage weekly-card rasterizer | 834 | weekly-card | pre, inline shell, `timeout-minutes: 5` |
| 42 | Verify vuln-scanner execution evidence | 1471 | vuln-scanner | post, `always()`, inline shell |

14 pre + 1 post, across 8 skills. That matches #109's inventory.

Three properties of the current setup constrain what the replacement can be, and
each one kills a naive schema:

1. **`uses:` steps cannot be called from a `run:` block.** Steps 22/24/28 use
   `foundry-rs/foundry-toolchain`; steps 26/30/32 use `actions/cache`. Neither can
   be invoked by a generic shell step, so either they are converted to shell or the
   workflow keeps a per-skill step and the pollution stays.
2. **The repo has no YAML parser.** `scripts/skill_mode.sh` reads frontmatter with
   an awk scalar reader (`_fm`), and `scripts/skill_requires.sh` reads a *flat list
   of scalars* with awk. `scripts/validate-config.js` requires only `fs` and `path`.
   D2 below puts the cache attributes inside a `cache:` mapping, so #111/#114 add a
   small scoped frontmatter map reader in the bash hook runtime and in the Node
   validator (not a general-purpose YAML dependency). Operator decision: that
   parser caveat is low risk for the current single-cache-per-skill inventory and
   is accepted rather than flattening the schema.
3. **GitHub expressions are not re-evaluated inside step outputs.** Writing
   `key: foundry-${{ runner.os }}-v1` in `SKILL.md` and echoing it into
   `$GITHUB_OUTPUT` yields the literal text `${{ runner.os }}-v1` in the cache key,
   because `${{ }}` is expanded in the workflow file, not in data. #109's proposed
   contract is therefore not implementable as written.

## Decision

### D1. `pre` and `post` are ordered lists of repo-relative script paths

```yaml
metadata:
  pre:
    - scripts/install-foundry.sh
    - scripts/stage-vuln-scanner.sh
  post:
    - scripts/verify-vuln-scanner-evidence.sh
```

No inline shell, no remote URLs, no arguments. A hook that needs the skill name
takes it as `$1`, as the five `scripts/stage-*.sh` already do.

*Rejected:* a list of mappings (`{ path, args, timeout }`). It needs a YAML parser
the repo does not have, in two languages, and `validate-config.js` would have to
grow one. Every per-hook variation D1 does not carry is handled inside the script
(D4), which is where it is testable.

### D2. `cache` is a single attributes map; the key is derived, not declared

Each skill needs at most one cache, so `cache` holds its attributes directly -
no skill-name key and no list of caches:

```yaml
metadata:
  cache:
    paths: ~/.foundry
    salt: v1
    key-file: skills/remotion/project/package-lock.json
    restore-keys: "true"
```

`paths` may be a scalar or a newline/block list of paths. The resolver emits one
`path` (newline-joined) and one `key` for a single generic `actions/cache` step:

```
<skill>-<RUNNER_OS>-<RUNNER_ARCH>-<salt>[-<first-12-of-sha256(key-file)>]
```

`RUNNER_OS` and `RUNNER_ARCH` are already in the step environment, so the resolver
substitutes them itself instead of hoping the runner expands them (context note 3).
`key-file` exists because `hashFiles()` is a workflow expression and a shell
script cannot call it; the resolver digests the file instead.

*Rejected:* declaring the key verbatim in frontmatter (unexpandable), and always
emitting `restore-keys`. Steps 26 and 30 deliberately omit `restore-keys` today -
their own comments say an older install is the wrong binary, and a prefix restore
would hand `canister-audit` a PocketIC server that does not match its pin. So
`restore-keys` is opt-in, and only remotion (step 32) sets it.

*Accepted caveat:* reading this `cache:` map requires a small frontmatter map
reader in the bash runtime and `validate-config.js` (context note 2). Treated as
low risk for the current one-cache-per-skill inventory; if a skill later needs
multiple distinct caches, revisit this decision in a new ADR version.

### D3. Convert `uses:` to repo-owned shell, keep one real `actions/cache` step

`foundry-rs/foundry-toolchain` becomes `scripts/install-foundry.sh` with an
explicit pinned version and a checksum, and the three cache steps collapse into
one generic `actions/cache` step fed by D2. Net 66 -> 54 steps.

The pin is a tightening, not a regression: all three Foundry steps pass
`version: stable`, which floats. The installer must **fail closed** when `forge`
is still absent at the end. That is not a hypothetical - the step comment at line
755 records that the previous `curl https://foundry.paradigm.xyz | bash` path got
rate-limited on shared runner IPs, the stage script swallowed the failure, and a
deploy run went green having installed nothing.

*Rejected:* a dynamic job that expands `uses:` from frontmatter. It cannot be done
inside one job, it needs a second workflow with `workflow_call` plus `secrets:
inherit` to reach the per-skill keys, and it turns every `SKILL.md` on the runner
into a step definition. See D6 for why that reach is the deciding objection.

### D4. Failure, ordering and timeout semantics live in the script

- The generic pre step runs the declared scripts in order under `set -e`. A
  non-zero exit fails the step and the job, which is what steps 22/24/28 do today.
- Best-effort hooks keep "never fails the run" **inside** the script, as the five
  `stage-*.sh` already do with self-guards, and step 34 does with `|| true`.
- No `continue-on-error` in the schema. A hook that opts out of failing is invisible
  in the run log, and the failure it hides is the one that costs the most: a skill
  that silently ran without its toolchain.
- Step 34's `timeout-minutes: 5` moves into the script as `timeout 300 ...`. The
  bound is load-bearing and its comment says why: `|| true` catches a non-zero exit
  but not a hang on the dpkg lock, and an apt stall would otherwise eat the job wall.
- `skip` from the idle gate: the generic pre step carries `id: skill_pre`, and
  `Run`'s condition changes from `steps.idle.outputs.skip != 'true'` to
  `steps.skill_pre.outputs.skip != 'true'`. A hook script writes `$GITHUB_OUTPUT`
  unchanged, because that file belongs to the step that runs it.

### D5. The post step sits exactly where step 42 sits today

After `Run`, after `Lock git config` and `Rewrite aeon-model markers`, before
`Restore standing instructions` and before `Capture skill output`, with
`if: !cancelled() && steps.work.outputs.mode != ''`.

`!cancelled()` rather than `always()` is the one deliberate change in this row: a
cancelled job should not start a hook that cannot finish, while a *failed* run still
gets its evidence check, which is the whole point of step 42. `!cancelled()` is true
on failure and false only on cancellation, so that distinction survives the swap.

*Rejected:* moving post after `Capture skill output`. The capture file is the record
the scorer grades and the next chain step consumes; #104 and #122 just fixed what
gets written there, and a hook that runs after it could mutate the graded record.
Keeping post before `Restore standing instructions` and `Commit results` also means
any file a hook writes is still subject to the same read-only guard and revert that
catches the harness's own writes.

### D6. Hooks are repo-owned only, and restricted to `scripts/*.sh`

A pre/post hook runs as a workflow step with the runner's full shell, **outside**
`mode: read-only` enforcement - that wraps the harness, not the job. So the trust
boundary has to be the path:

- pattern `^scripts/[a-zA-Z0-9_./-]+\.sh$`, file must exist in the checkout;
- must pass `scripts/skill-scan.sh`;
- honored only for a skill under this repo's own `skills/` directory. A community
  pack that declares `metadata.pre` is a **validation error**, not a warning.

That last clause is a decision, not an implementation detail. `docs/skill-integrity.md`
explains that the integrity gate fingerprints SKILL.md content and its *egress hosts*
and deliberately allows content drift. A hook field is outside that model: it grants
root-capable shell on the operator's runner, which is a larger reach than any field a
pack can set today, and the gate that would catch it does not exist yet. Opening hooks
to packs needs its own decision.

`GH_TOKEN: ${{ github.token }}` on the generic pre step (step 25 needs it today) adds
no reach: `GITHUB_TOKEN` is already present in every step of the job.

## Consequences

**Gained**

- 66 -> 54 steps, and a new skill's setup becomes one frontmatter block beside the
  skill it belongs to instead of an edit to the runner's core.
- The legacy-alias special case disappears. Step 34 matches
  `steps.skilldir.outputs.legacy == 'weekly-aeoncard'`, a *dispatch key*; hooks resolve
  from `skills/<dir>/SKILL.md`, so `weekly-card` and `weekly-aeoncard` get the same hook
  with no alias check. #112's "verify the alias resolves" criterion becomes moot.
- Foundry stops floating on `stable` and gains a checksum.

**Cost**

- `scripts/skill_requires.sh` is hardcoded to the `requires:` key and to an
  `[A-Z][A-Z0-9_]{2,}` name filter. D1 needs that awk list reader generalized, not
  reused as-is; D2 adds a scoped `cache:` map reader to the hook runtime and
  `validate-config.js`.
- Every cache key changes shape, so all three cached skills have one cold run after
  the swap. Remotion's is the expensive one (its node_modules holds the ~90 MB
  chrome-headless-shell).
- `validate-config.js` gains an eighth invariant: reject any step in the run workflow
  whose `if:` conditions on `steps.skill.outputs.name == '<skill>'` or
  `steps.skilldir.outputs.legacy == ...` outside the generic pre/post/cache steps, and
  keep the checkout-ordering cover for `Run` after its `if:` changes.
- 36 files under `scripts/tests/` reference `diel-cloud.yml` (measured; #109 estimated
  ~41). Most assert on step names or conditions that move.
- A hook's failure now aborts the job before `Run` instead of degrading one skill arm,
  for any script that does not self-guard. That is the intended reading of D4, but it
  is a behavior change for anything that today relies on a stage script exiting 0.

**Reversible**

Yes, and cheaply. The 15 step bodies are extracted, not rewritten, so restoring them
returns the workflow to its current behavior. `metadata.pre`/`post`/`cache` are inert
keys until the runner reads them, so the frontmatter can stay while the workflow is
reverted.

## Implementation note (v3)

The accepted parser caveat in context note 2 and D2 is tracked in #133. The chosen
implementation is one shared Python reader, `scripts/skill_frontmatter.py`, using
`yaml.safe_load` with `pyyaml==6.0.2` pinned on `.github/workflows/diel-cloud.yml`
(the same guarded bootstrap `.github/workflows/setup-commands.yml` already uses;
`ci-tests.yml` already pins `pyyaml==6.0.2`). Both `scripts/skill-hooks.sh` (#111)
and `scripts/validate-config.js` (#114, via `execFileSync`) call that single reader,
rejecting duplicate YAML keys, unknown `cache:` attributes, `${{ }}`, traversal and
remote/inline hook values. No root npm dependency is added, and `yq` stays a
test-only tool. This note records the implementation path; D1-D6 are unchanged.

## Approval required

Per `STRATEGY.md`, these four are the operator's call, not this skill's. #111-#113
stay unmerged until they are answered here.

1. **D1/D2** - `pre`/`post` flat path lists, and one `cache:` attributes map per
   skill with a resolver-derived key, instead of #109's mapping form.
2. **D3** - `foundry-rs/foundry-toolchain` becomes a pinned repo-owned installer.
3. **D5** - post runs at step 42's current position, before `Capture skill output`.
4. **D6** - hooks honored for repo-owned skills only; a pack-declared hook fails validation.

| Approver | Date | For / Against | Notes |
|---|---|---|---|
| (pending) | | | |

## References

- `.github/workflows/diel-cloud.yml` lines 367, 679-844, 931, 1471
- `scripts/skill_mode.sh` (`_fm` scalar reader), `scripts/skill_requires.sh` (list reader)
- `scripts/validate-config.js` (invariants 1-7), `scripts/lib/skill-aliases.json`
- [docs/skill-integrity.md](../skill-integrity.md) (what the integrity gate does and does not catch)
- [docs/CORE.md](../CORE.md) (the run pipeline)
- #109 (parent), #111-#115 (phases 2-6)
