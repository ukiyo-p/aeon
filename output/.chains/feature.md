✅ Feature Built - ukiyo-p/aeon

**Feature Built - 2026-12-27 - ukiyo-p/aeon**

The memory consolidation stamp no longer reflows MEMORY.md

`memory_prep.py` stamps "last consolidated" into `memory/MEMORY.md` after each memory flush. The regex that finds the existing stamp line ended in a pattern that also matched the newline after it, so replacing the line also deleted the line break - and with it the blank line separating the header from the rest of the document's first section. Every stamp reflowed the file.

Why this matters:

`memory/MEMORY.md` is the index every skill run loads at the start of a task. A flush is supposed to change one date in it, and now it is a one-line diff again. Before, the stamp ran a structural reflow around a date-only change, which is noise in review and hides the edits being made. This repo's own `memory/MEMORY.md` already shows the damage: the header runs straight into `## About This Repo` with no blank line. The module docstring says "Update in place if present", and this makes that true again.

What was built:

- `scripts/memory_prep.py`: `_CONSOLIDATED_RE` now ends `[ \t]*$` instead of `\s*$`. Only horizontal whitespace is matched, so the substitution cannot cross the line boundary.
- `scripts/tests/test_memory_prep.py`: `test_updates_the_line_without_reflowing_the_document` pins three cases - one blank line stays one, two stay two, and trailing spaces on the marker line are still the marker line.

How it works:

In Python, `\s` matches `[ \t\n\r\f\v]`, so `^\*Last consolidated:.*\*\s*$` under `MULTILINE` consumed the line's own newline, and `re.sub` spliced the replacement in without it. The fix narrows the tail to horizontal whitespace. `watermark_from_memory_md` shares the regex but reads the date from the match text; it returns the same date before and after, which I checked directly.

What's next:

Repairing the repo's current `memory/MEMORY.md` header is a data change and was left out of this fix; a one-line blank-line restore in a separate PR would complete it.

PR: https://github.com/ukiyo-p/aeon/pull/57