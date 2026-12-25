✅ Feature built - ukiyo-p/aeon

**Feature Built - 2026-12-25 - ukiyo-p/aeon**

State ledger reads the repo it was written to

The run-state ledger now folds comments from the repository named in GH_REPO. Before this, a scheduled run could write its events to the right issue and then read them back from a different repository, so the folded state came back empty.

Why this matters:
Every skill that reads cron state depends on this fold. ensure and append already honored GH_REPO, which the runner always sets. read asked GitHub for repos/{owner}/{repo}, and that placeholder is filled from the checkout. On a fork the checkout is not the repository the ledger was opened on, so the fold found no comments. materialize then refuses to replace a populated cron-state file with an empty fold, and every reader keeps the committed file while the ledger grows unread. That is the same shape already fixed for health votes, which is a separate open pull request.

What was built:
- scripts/state_store.sh: read uses GH_REPO when it is set, and falls back to gh repo view only when it is not. That is the current-repo path ensure already takes. The trust filter is unchanged.
- scripts/tests/test_state_store.sh: the fake gh records the comments URL. A new case fails when that URL is still repos/{owner}/{repo}.

How it works:
The comments API has no --repo flag, so the repository has to be in the path. The script now builds repos/$repo/issues/N/comments from GH_REPO, and only asks the checkout when GH_REPO is unset. The offline suite passes, including the new case. With the fix stashed, that case fails and prints the old URL, api repos/{owner}/{repo}/issues/1/comments. shellcheck at error severity is clean on both files.

What's next:
health_issue.sh votes still has the same placeholder and is already an open pull request. This change does not touch that file.

PR: https://github.com/ukiyo-p/aeon/pull/46

🔗 https://github.com/ukiyo-p/aeon/pull/46