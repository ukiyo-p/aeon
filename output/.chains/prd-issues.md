## prd-issues — 2026-12-30T20:04Z

**Watched repos checked** (from `memory/watched-repos.md`, `var` empty → PRD discovery):

| Repo | Default branch | PRD found | Result |
|---|---|---|---|
| ukiyo-p/ukiyo | `main` (pushed 2026-12-30T19:38Z) | `docs/product/PRD.md` — read completely via contents API; recursive tree `truncated=false`, only document under `docs/prd/` or `docs/product/` | planned 0, created 0 |
| ukiyo-p/aeon | `main` (pushed 2026-12-30T20:00Z) | none — no `docs/prd/`, no `docs/product/` (`docs/` holds only `assets/`, `examples/`, `icp/`) | clean skip, nothing filed |

**Exit: `PRD_ISSUES_NO_NEW_WORK`** — planned 0, created 0, skipped duplicates 0, failures 0. No labels touched (`prd-ensure-labels.sh` only runs before a create). No notification sent, per the skill's clean-run rule.

### Why zero: the PRD has not moved since the last run planned it

The only commits ever touching `docs/product/PRD.md` are `a5f81acf` (#102, the S3 first-provider amendment, 2026-12-29T17:47Z) and `ed96e44b` (OKF certification, 17:48Z). The 2026-12-29 prd-issues run already planned against exactly that text and filed #103 (S3 first-provider adapter, P1/L) and #104 (run that conformance suite in CI, P1/M, blocked by #103). Nothing has amended the PRD since.

What *has* landed on `main` since then is documents only: #105 `docs/design/design-guide.md` (1453 bytes — palette, typeface, logo, WCAG contrast table, `human_reviewed: true`), #108 ADR-0004 v2 (owner-only epoch key authority), #110 (ADR status lines → OKF frontmatter). `docs/decisions/` still ends at ADR-0006, so there is no new decision opening new implementation work.

### Coverage re-derived line by line (evidence, not recall)

Queue read from GitHub immediately before deciding: **36 open issues** (#16–#23, #28, #30, #32, #35, #39, #40, #43–#46, #54, #59, #72–#76, #84, #87, #88, #92–#97, #103, #104), **17 closed** (#9–#15, #25, #29, #31, #37, #38, #41, #42, #47, #60, #91 COMPLETED; #99 NOT_PLANNED), **8 open PRs** (#100, #101, #106, #107, #109, #111, #112, #113) matched to the issues they close.

- **Goals / user stories / Security** → #17 #18 #19 #20 #21 #22 #23 #39 #40 #43 #45 #72 #73 #74 #76 #84 #92 #93 #94 #95 #96 #97 #103, plus closed #37 #38 #41 #42 #47 #60 #91.
- **REQ-STO-001…012** → closed #9 #10 #11 #12 #13 #14 #15; open #16 (012), #28, #30, #43, #44, #46, #54 (011), #59 (006), #96, #103.
- **Initial acceptance** → local backend contract tests #28/#46; simulated fault/latency backend closed #25 + #30; deterministic planning closed #42; failures never reduce verified count #44/#30 (+ merged #79); interrupted migrations reconcile closed #31; corrupt-copy quarantine #44; documented restore drills #32; first provider adapter #103 (PR #113 open, its nine conformance rules ran against a live SeaweedFS gateway per today's 19:37Z feature log) and #104 for CI.
- **"A later provider must use an independent failure domain"** → #88, which still carries the 2026-12-29 recommendation that the operator rescope it to the later provider (this skill never edits existing issues).

Every PRD clause has an owning open or completed issue. Filing more would duplicate.

### Deliberately not filed (with reasons)

- **Compose the S3 provider into a running service** — no service exists on `main` yet; #95, #96, #43 and #87 each own their own composition root, and #96 explicitly targets the simulated backend. A wiring issue now would overlap four open ones.
- **Accessibility as its own issue** — new evidence (the design guide's WCAG contrast table), but the PRD never asks for it and contrast belongs in the acceptance criteria of #73 (web) and #84 (mobile). Reported as an operator recommendation, not filed.
- **`services/media-worker`** — still human-gated: #92's ADR does not exist (no ADR-0007), and STRATEGY.md bars implementing unapproved architecture in a critical component.
- **Unchanged deferrals, no PRD support** — `infrastructure/` deployment scaffolding, `tools/` developer utilities, a clippy CI gate.

### Context worth the operator's attention

ukiyo is **review-bound, not planning-bound**: 8 open bot-authored PRs (#100, #101, #106, #107, #109, #111, #112, #113) all `mergeStateStatus=BLOCKED` awaiting CODEOWNER, and today's pr-review pass marked #112, #111, #109, #107, #100 approve-ready. The 36-issue backlog already spans the whole PRD; the useful next action is review, not more issues.

## Summary

- **Did:** read `memory/watched-repos.md` (2 repos); confirmed `docs/product/PRD.md` is ukiyo's only PRD and read it in full; confirmed aeon has no PRD directory (clean skip); read all 36 open + 17 closed issues and 8 open PRs; re-derived PRD coverage clause by clause; checked every commit to `main` since the last prd-issues run.
- **Planned / created / skipped / failed:** 0 / 0 / 0 / 0. No GitHub writes of any kind — no issues created, no existing issue edited, closed, assigned or labelled.
- **Files modified:** `memory/logs/2026-12-30.md` (appended `### prd-issues`).
- **Notification:** none — a clean zero-new-issues run returns in the skill output rather than sending.
- **Follow-ups for the operator:** (1) rescope #88 to the *later*, independent-failure-domain provider as flagged on 2026-12-29; (2) decide #92's media-worker ADR to unblock `services/media-worker`; (3) fold the design guide's WCAG contrast targets into #73 and #84 acceptance criteria; (4) review the 8 blocked PRs — that is the current bottleneck.
