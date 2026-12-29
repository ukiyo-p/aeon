ℹ️ PR Review - 2026-12-29

**PR Review - 2026-12-29**
Reviewed 2, skipped 0 (ukiyo-p/ukiyo; ukiyo-p/aeon has no open PRs).

- ukiyo-p/ukiyo#100: discussion-needed - 0 critical, 1 issue - the read-back-mismatch guard spares the destination's bytes whenever any trusted replica of the blob exists on the resource, but a counted replica under a different id does not own the bytes at `resource:blob`, so an uncounted payload there wedges the copy permanently and the report's reason is wrong
- ukiyo-p/ukiyo#101: approve-ready - 0 critical, 0 issues

Both are today's pr-rework heads; the earlier findings (size-mismatch fallback in `read_source`, undecoded D-record kind in the export parser) are confirmed fixed. Heads-up: the two PRs' titles are swapped relative to their diffs (#100 titled "export" carries the replication worker, #101 titled "replication" carries the export) - bodies and `Closes:` lines are correct.