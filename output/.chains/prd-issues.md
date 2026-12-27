ℹ️ PRD → Issues: 2 created

## PRD → Issues (create mode)

**Repos checked:** ukiyo-p/ukiyo, ukiyo-p/aeon
**PRD source:** ukiyo-p/ukiyo `docs/product/PRD.md` (unchanged since 2026-11-29). ukiyo-p/aeon has no PRD under `docs/prd/` or `docs/product/` - clean skip.
**Created:** 2 · **Planned:** 2 · **Duplicates skipped:** 0 · **Deferred:** 0 · **Failures:** 0

### ukiyo-p/ukiyo

| Task | Issue | P | Size | Blocked by |
|------|-------|---|------|-----------|
| T1 | [#87 Implement safe retention and cleanup for archive content (janitor)](https://github.com/ukiyo-p/ukiyo/issues/87) | P1* | M | - |
| T2 | [#88 Add a second storage backend adapter on an independent failure domain](https://github.com/ukiyo-p/ukiyo/issues/88) | P1* | L | - (soft: #28, #46) |

\* priority and complexity are estimates - the PRD states no explicit priorities.

**Why these two.** Coverage of the PRD is otherwise complete: REQ-STO-001…012 map to closed #9-#15, #41, #42, #47, #60 and open #59, #43, #44, #54, #16; goals and user stories to #17-#23, #39, #40, #45, #72-#74, #76, #84; initial acceptance to #25, #28-#32, #44, #46. Two PRD promises had nothing behind them:

- **Accidental deletion** (vision: recoverable across "device loss, provider failures, accidental deletion and infrastructure change"; threat model goal "avoid single-copy destructive operations"). No issue in the repo - open or closed - mentions deletion, `BlobBackend::delete` already removes a blob unconditionally, and `services/janitor` is a one-line README stub. Deletion is modelled only as the tail of a migration (#12, #54), never for archive content. → #87
- **Heterogeneous resources** (goal: "placement and replication across heterogeneous resources"; non-goal: "single-provider dependence"). The only durable backend is `local-fs`; the simulated one reports `durable_reopen: false`, so placement and failure domains are exercised against a single real resource kind. No issue or open PR (#79-#86) adds another. → #88

**Needs a human decision:** #88 does not pick a provider - S3-compatible object storage, a remote filesystem, or a second machine's disk are all consistent with ADR-0002 (status: Proposed). Per STRATEGY.md that architecture choice needs operator approval before implementation; the acceptance criteria are written to hold for any of them.

No labels applied - matching the precedent set by #84 and #76 (no PRD-relevant label exists; only `enhancement` is in use, on #35).