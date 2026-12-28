ℹ️ Feature Built

**Feature Built - 2026-12-28 - ukiyo-p/aeon**

Issue sweeper
Concrete notes from the newest repo-actions article and from MEMORY.md now become GitHub issues, instead of sitting in files that only a special feature mode reads. Each filed issue is labelled so the normal feature run can pick it up. A second run of the sweeper does not file the same item again.

Why this matters:
Feature builds from open GitHub issues. Problems that a recent run wrote into a repo-actions article, or that MEMORY.md lists under Next Priorities, had no issue of their own, so the default feature run never saw them. Issue #65 asked for a sweeper that files those items, with ai-build and an effort label, and that refuses to file a duplicate. This puts those items on the same board as everything else.

What was built:
- scripts/issue-sweep.sh: plans items for one repo, keeps a bullet only when it names a concrete change for that repo, and drops it when an open or closed issue already shares its words. The file step creates each survivor with the ai-build label and an effort label.
- skills/issue-sweeper/SKILL.md: runs that plan across watched repos, makes sure the labels exist, files the rechecked plan, and sends a notification only when an issue was created. The skill is registered and left disabled.
- scripts/tests/test_issue_sweep.sh: covers parsing, closed-issue dedupe, skipping another repo's bullet, a missing label, and a failed create.

How it works:
The plan step reads the newest repo-actions file and the Next Priorities section locally, then asks GitHub for open and closed issue titles. A bullet qualifies when it names a path, a script, or a change verb, and when it names the repo being swept. Two shared title words are enough to call an existing issue a match, including a closed one, so a repeated run files nothing. Status lines and lines that ask an operator to decide are left out. Filing happens only after prd-ensure-labels.sh has confirmed ai-build and the effort labels exist. The skill ships disabled at 30 20 * * *, next to prd-issues. feature --fix-issues is unchanged; retiring that path is the follow-up #65 leaves to an operator.

What's next:
Enable issue-sweeper once a repo-actions article or a Next Priorities bullet should land on the board. The operator decision in #65, whether feature --fix-issues should keep reading those files directly, stays open.

PR: https://github.com/ukiyo-p/aeon/pull/67