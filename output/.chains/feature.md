✅ Feature built - ukiyo-p/ukiyo

**Feature Built - 2026-12-27 - ukiyo-p/ukiyo**

Quarantine retirement

A corrupt copy that has been quarantined can now be retired. Until this change, quarantine was a one-way holding state: the copy could be repaired back to verified, but if nobody repaired it, the lifecycle had no legal step that deleted it. The bytes stayed stored.

Why this matters:
The replica lifecycle already lets a verified, degraded, or unavailable copy move into a pending deletion. Quarantine was the exception. A scrub that finds a bad digest puts the copy there, and the repair planner leaves it there when there is no good sibling to copy from. Operators then had a stored replica with no allowed next step except a repair that might never come. Closing that gap lets a discarded copy leave the inventory the same way every other stored copy does.

What was built:
- crates/storage/storage-core/src/lib.rs: Quarantined may now move to DeletePending. The existing path back to Verified is unchanged. A direct jump from Quarantined to Deleted is still refused, so retirement still records the pending deletion before the copy is gone.
- The same file: a test that a quarantined replica can be restored or retired, and cannot skip DeletePending. Removing the new edge makes that test fail.

How it works:
transition_allowed is the single table every crate consults before it changes a replica's state. Integrity uses it when a scrub quarantines a copy and when a repair walks that copy back to Verified. Migration uses it when retirement steps a source through DeletePending into Deleted. Adding the one missing pair means a later deletion job can ask the same question the other states already answer yes to, and get yes. The test pins both the allowed retirement and the refused shortcut, so a future edit cannot drop the edge without a red suite.

What's next:
A drain or retirement caller still has to request the deletion. This change only makes the request legal. A follow-up can plan the retirement of a quarantined copy that the repair planner has already marked unrepairable.

PR: https://github.com/ukiyo-p/ukiyo/pull/89

🔗 https://github.com/ukiyo-p/ukiyo/pull/89