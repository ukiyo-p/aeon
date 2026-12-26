✅ aeon: Buzz chunks stay within the limit

## Notify no longer ships over-limit Buzz chunks

**What was built:** `buzz()` in `scripts/notify_format.py` now reserves room for the `[i/N]` footer before chunking, and re-chunks with less room when the footer does not fit.

**Why this matters:** `chunk()` reserves 8 chars for fence rebalancing, but the footer was appended afterwards. From 10 chunks onward the footer is 9-10 chars (`\n\n[10/10]`), so long messages produced chunks past the 15000-markdown limit the module docstring promises never to break. Buzz would truncate or reject them. `telegram()` already reserves up front (`limit - 32`); Buzz did not.

**How it works:** the loop chunks, measures `max(len(chunk)) + footer`, and re-chunks with a larger reservation until it fits. The reservation grows every round and stops if it would consume the whole limit, so a tiny limit terminates instead of spinning. Four new tests in `scripts/tests/test_notify_format.py` cover the 10+ chunk case, footer survival, small limits, and termination; three fail with the fix reverted. Full suite: 61 tests pass.

**What's next:** Review. `scripts/tests/ci-lanes.txt` lane 4 already runs this suite, so CI covers it. Open PR #53 touches different files.

PR: https://github.com/ukiyo-p/aeon/pull/55

🔗 https://github.com/ukiyo-p/aeon/pull/55