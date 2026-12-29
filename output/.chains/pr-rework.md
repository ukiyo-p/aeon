ℹ️ PR Rework - 2026-12-29

**PR Rework - 2026-12-29**

Found 2 PRs needing rework (2 with unresolved findings, 0 with the `needs-rework` label).

Reworked 2:
- ukiyo-p/ukiyo#101 - 0 critical, 1 issue. The D record's failure-domain kind was written through `encode_field` but parsed raw, so a `Custom` kind containing `%` or `;` came back escaped. Now decoded before matching. 6194b33 → 37811b6.
- ukiyo-p/ukiyo#100 - 0 critical, 1 issue. A source that read back the wrong length aborted the copy instead of falling through to the next trusted replica. Now it falls through, and the refusal names the offending source. 2e8a246 → abf5394.

Skipped 10 (`skip:approve-ready`): #98, #90, #89, #86, #85, #83, #82, #81, #80, #79.

Both fixes carry a regression test that fails with the guard removed; workspace tests, fmt and clippy clean in both clones.