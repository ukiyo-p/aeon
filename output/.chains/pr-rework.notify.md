### pr-rework
- time: 2027-01-01T22:42:49Z
- run: 53210967079
- mode: write
- status: RUN_UNSET
**PR Rework - 2027-01-01**
Found 1 PRs needing rework (1 blocked by review, 0 labeled needs-rework).
Reworked 1:
- [ukiyo-p/aeon#140](https://github.com/ukiyo-p/aeon/pull/140): 0 critical, 1 issues

Partly done: the FM_CACHE memoisation is removed (114f2f28). The invisible U+FEFF in `scripts/skill_frontmatter.py:100` and `scripts/tests/test_skill_frontmatter.py:376` still needs writing as `"﻿"`: I could not edit it here. `test_skill_hooks.sh` was not run (approval needed).
