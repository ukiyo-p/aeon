✅ Feature built - ukiyo-p/aeon

**Feature Built - 2026-12-24 - ukiyo-p/aeon**

Proof-gate actor resolution
The check that confirms a live proof was posted now recognizes the account a GitHub App token acts as. Before this, that check asked GitHub "who am I?" through an endpoint an App token is not allowed to read, got an error back, and concluded that no proof had been posted - including a proof this same account had just written.

Why this matters:
The dev-loop treats a missing proof as a failed chain. Under the App token this fleet runs with, every proof verification hit that error and stopped before it read the comment. The same bug was already fixed for the handoff that finds a new pull request, for review receipts, and for the state ledger. The proof gate was the one caller left, and pull request #39 named it as the follow-up.

What was built:
- scripts/dev-loop-proof.sh: the login now comes from the user endpoint when that answers, from gh auth status when it does not, and from github-actions[bot] only as a last resort. The resolved login is printed, so a future miss shows which identity was used.
- scripts/tests/lib/gh: the test stub can now fail an API call the way the real CLI does, with the error body on stdout and a non-zero exit, and it can answer gh auth status.
- scripts/tests/test_dev_loop_proof_verify_run.sh: an App token matches its own proof, and a token that resolves to nobody fails closed.

How it works:
The comment filter and the evidence-run check both need the same login, so one helper resolves it once and both call sites use it. The helper rejects anything that is not a login shape, which keeps the error body itself from becoming the filter key - a filter keyed on a JSON blob also matches nothing, which is the silence this removes. The existing suite still passes, and three new cases cover the App-token path. The stub change is used only by this suite.

What's next:
Every actor resolver in the dev-loop now shares scripts/lib/actor.sh. A later pass can collapse the four copies of the try-user-then-auth-status sequence into that library, once their different failure rules are settled in one place.

PR: https://github.com/ukiyo-p/aeon/pull/42

🔗 https://github.com/ukiyo-p/aeon/pull/42