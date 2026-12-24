✅ Feature built - ukiyo-p/aeon

**Feature Built - 2026-12-24 - ukiyo-p/aeon**

Health votes read the repo they were cast on

The command that counts thumbs-up and thumbs-down on a skill's health thread now looks at the repo the runner named, instead of the repo the checkout happens to be.

Why this matters:
Opening a health thread and commenting on it already honor GH_REPO, and the runner always sets it. Counting votes did not. It asked GitHub for reactions on whatever repo the checkout was, which on a fork is not the repo the thread was opened on. The failed call was turned into a zero, so a thread people had voted on looked unvoted. Repair ranking reads that number first, so a voted regression sorted as if nobody cared.

What was built:
- scripts/health_issue.sh: the votes command uses GH_REPO when it is set, and falls back to the current checkout only when it is not. That is the same split the other two commands already make.
- scripts/tests/test_health_issue.sh: an offline case where the stub answers 3 only when the request names GH_REPO. The live reaction call in the same file uses that same repo.

How it works:
ensure and comment go through one helper that adds --repo when GH_REPO is set. votes was a direct API call with the {owner}/{repo} placeholder, which gh fills from the checkout. It now builds the repo the same way: GH_REPO when present, otherwise gh repo view. The test sources a stub gh that returns 3 for the GH_REPO URL and 0 for any other, then runs the real script. With the fix removed, that case returns 0. With it restored, it returns 3.

What's next:
The live round-trip in the same test file still needs HEALTH_ISSUE_LIVE=1. It was not run here, because it opens and closes a real issue.

PR: https://github.com/ukiyo-p/aeon/pull/43

🔗 https://github.com/ukiyo-p/aeon/pull/43