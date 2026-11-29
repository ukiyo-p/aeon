## PRD Issues Plan — Preview Only

Watched repo checked: [`ukiyo-p/ukiyo`](https://github.com/ukiyo-p/ukiyo). PRD: [`docs/product/PRD.md`](https://github.com/ukiyo-p/ukiyo/blob/main/docs/product/PRD.md). The open issue queue is empty. No `--create` flag was provided, so no GitHub issues were created.

### Ordered plan

1. **T1 — Define storage requirements and failure domains** · **P1 · M** · Dependencies: none  
   Acceptance criteria: A configuration model represents replica and failure-domain requirements; ephemeral resources are excluded from durability accounting; invalid or unmet requirements remain visible and are never silently relaxed.

2. **T2 — Track verified replica integrity and availability** · **P1 · M** · Dependencies: T1  
   Acceptance criteria: Replica integrity and availability are tracked separately; only verified replicas count toward requirements; corrupt copies can be quarantined.

3. **T3 — Produce deterministic placement plans and visible deficits** · **P1 · M** · Dependencies: T1, T2  
   Acceptance criteria: Equivalent inputs produce the same placement plan; the plan reports unmet requirements without lowering them.

4. **T4 — Make storage jobs idempotent and crash recoverable** · **P1 · M** · Dependencies: T1  
   Acceptance criteria: Jobs record progress in a journal, safely resume or reconcile after interruption, and do not reduce the verified replica count on failure.

5. **T5 — Implement copy-verify-commit-retire migration** · **P1 · L** · Dependencies: T2, T4  
   Acceptance criteria: Migration verifies the destination copy before committing it, retires the source only after commit, and reconciles interrupted migrations without losing verified replicas.

6. **T6 — Scrub and repair replica integrity** · **P1 · M** · Dependencies: T2, T4  
   Acceptance criteria: Scrubbing detects corrupt replicas, quarantines them, and reports repair outcomes without counting unverified copies.

7. **T7 — Export inventory and recovery metadata** · **P2 · M** · Dependencies: T2  
   Acceptance criteria: Users can export archive inventory and recovery metadata sufficient to support documented restore drills.

Priorities and complexity are estimates based on the PRD; no explicit per-requirement priorities were given. Dependencies capture the assumed order for shared storage foundations and recovery workflows. No duplicates were found in the open queue. Logged under `### prd-issues` in [2026-11-29.md](/home/runner/work/aeon/aeon/memory/logs/2026-11-29.md). **PRD_ISSUES_PLAN_ONLY**
