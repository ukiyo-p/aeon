ℹ️ PRD to Issues: 7 filed on ukiyo

## PRD → Issues: 7 filed on ukiyo-p/ukiyo

Mode `--create`. PRD source: `docs/product/PRD.md`. ukiyo-p/aeon skipped cleanly - it has no `docs/prd/` or `docs/product/`.

The queue already covered the PRD almost completely (27 open, 16 closed). The gaps found are structural: two crates and four service/config directories are still stubs, and no queued issue owns them.

### Created (dependency order)

| # | Title | Pri | Cx | Blocked by |
|---|---|---|---|---|
| [#91](https://github.com/ukiyo-p/ukiyo/issues/91) | Archive catalog domain model in `crates/archive-core` | P0 | M | - |
| [#92](https://github.com/ukiyo-p/ukiyo/issues/92) | ADR: what the media worker may do under E2EE | P2 | S | - |
| [#93](https://github.com/ukiyo-p/ukiyo/issues/93) | Versioned protocol wire types + cross-client tests | P0 | M | #91 |
| [#94](https://github.com/ukiyo-p/ukiyo/issues/94) | Catalog persistence and first schema migrations | P1 | M | #91 |
| [#95](https://github.com/ukiyo-p/ukiyo/issues/95) | `services/api` HTTP service shell | P1 | M | #93, #94 |
| [#96](https://github.com/ukiyo-p/ukiyo/issues/96) | `storage-orchestrator` planning/execution loop | P1 | L | #59 |
| [#97](https://github.com/ukiyo-p/ukiyo/issues/97) | Observability that provably excludes plaintext/secrets | P2 | M | - |

`crates/archive-core` and `crates/protocol` are both 2-line stubs, yet #18/#19/#20/#22/#72/#73/#84 all consume the types they should define. #96 is scoped to *producing* plans so it does not overlap #43, which executes them.

### Needs your call

- **#95 vs #19** - #73's rationale calls #19 the "platform-agnostic upload/browse API". #95 is scoped to the shell only (startup, config, version negotiation, error envelope, validation, integration harness - zero domain routes) and its body says to close it as a duplicate of #19 if you disagree.
- **#92 is a decision, not code** - a server-side media worker cannot decrypt, so thumbnails (#73/#84) and any content-derived index (#20) need a placement ruling. Filed as an ADR requiring your sign-off.
- **#94's assumption** - `data-model.md` says the model is provisional until policy/state-machine tests exist. Those are now closed (#9-#15, #41, #42, #47), so I assumed the precondition is met. Hold it if you disagree.
- **No labels applied** - the repo has `ai-build`, which the feature skill picks up. Labelling these would queue them for autonomous build, so I left that to you.

Deferred as not PRD-supported: `infrastructure/` deployment scaffolding, `tools/` utilities, and a clippy CI gate (development.md asks for clippy; CI runs fmt + test only).

All priorities and complexities are estimates - the PRD states no explicit ordering.