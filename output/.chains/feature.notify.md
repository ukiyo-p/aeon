### feature
- time: 2026-12-31T13:26:09Z
- run: 52971304450
- mode: write
- status: FEATURE_OK
ℹ️ Feature Built - ukiyo-p/aeon - ADR-0001 skill frontmatter hooks

**Feature Built - 2026-12-31 - ukiyo-p/aeon**

ADR-0001: SKILL.md frontmatter hooks

The main workflow now carries 66 steps, and 15 of them exist only because one particular skill needs a tool installed before the agent starts, or a check run after it finishes. This ADR is the decision record that lets those 15 move into each skill's own frontmatter, so adding a skill stops meaning an edit to the runner's core file. It is documents only: nothing in the workflow or the runtime changes yet.

Why this matters:
Issue #109 wants per-skill setup declared in SKILL.md instead of hardcoded in `diel-cloud.yml`, but it also says four architecture decisions must be signed off first, and the strategy forbids an architecture decision proceeding without human approval. That left the whole sequence blocked: #111 through #115 could not honestly start, because the thing they would implement had not been decided or written down. This is the one step in that sequence that is not itself gated on approval, since it produces the artifact approval attaches to.

What was built:
- `docs/decisions/ADR-0001-skill-frontmatter-hooks.md`: six decisions with their rejected alternatives, a live-counted inventory of the 15 steps, consequences, a reversibility argument, and an empty approval table for the operator.
- `CHANGELOG.md`: one entry under Unreleased / Added.
- It also establishes `docs/decisions/` in this repo, matching the numbering convention already used in the sibling ukiyo repo.

How it works:
Three findings from reading the actual workflow and the actual parsers changed the design, and they are worth naming because two of them mean #109's proposed contract cannot be built as written.

First, a `${{ }}` expression written in SKILL.md is data, not an expression. GitHub expands those only inside the workflow file, so a cache key carried through a step output reaches the cache action as the literal text `${{ runner.os }}`. The ADR therefore derives keys in a resolver instead of declaring them.

Second, this repo has no YAML parser in either language. Frontmatter is read by two awk scripts, one for scalars and one for flat lists of scalars, and the config validator imports nothing but `fs` and `path`. A schema whose values are lists of mappings would need a parser invented twice, which is what forced flat lists rather than a style preference.

Third, always emitting cache `restore-keys` would be a correctness bug, not a simplification. Two of the three cache steps omit it on purpose, because an older install is the wrong binary, and a prefix restore would hand canister-audit a PocketIC server that does not match its pin. So restore keys are opt-in.

The remaining decisions place failure semantics inside the scripts rather than the schema, keep the post hook at its current position so it cannot mutate the record the scorer grades, and restrict hooks to repo-owned skills, since a hook runs with the runner's full shell outside read-only enforcement and the existing integrity gate fingerprints egress hosts rather than arbitrary shell.

What's next:
The operator fills in the approval table. Once signed off, #111 can build the hook runtime, and the workflow drops from 66 steps to around 54.

PR: https://github.com/ukiyo-p/aeon/pull/126

🔗 https://github.com/ukiyo-p/aeon/pull/126
