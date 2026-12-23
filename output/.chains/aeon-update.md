Work is done for this run: the one-time name-migration PR is open and the sync is deferred until it merges.

## What I found

- **Self:** `ukiyo-p/aeon` · **upstream (parent):** `aeonfun/diel-cloud` · `var` empty → sync mode
- **Baseline on main:** `8597ffa` · **upstream HEAD:** `0dd2996` (`0dd2996` is 4 commits ahead)
- **No open sync PR** (`aeon-update/sync-*` / `diel-cloud-update/sync-*`) and no open migrate PR, so I was free to act.

S2b fired: this instance still carries the pre-rename names, so the skill opens a one-time migrate PR and the framework sync waits for its merge. The dry-run returned `DIELCLOUD_UPDATE_MIGRATE_PLANNED`.

## The migrate PR — https://github.com/ukiyo-p/aeon/pull/34

Branch `diel-cloud-update/migrate-names`, commit `2b07eb1`, three files:

| Change | From | To |
|---|---|---|
| config | `aeon.yml` | `diel-cloud.yml` |
| skill key | `aeon-doctor` | `diel-cloud-doctor` |
| skill key | `aeon-update` | `diel-cloud-update` |
| skill key | `weekly-aeoncard` | `weekly-card` |
| state | `memory/topics/aeon-update-state.json` | `memory/topics/diel-cloud-update-state.json` |

Comments and every enable/schedule/model choice are kept — the only diff against the old `aeon.yml` is the three key renames. `node scripts/validate-config.js diel-cloud.yml` passes (95 skill entries, 8 enabled, all references resolve).

**Left for the operator** (in the PR body, with the seven conflict hunks detailed):
- `.claude/skills/aeon/SKILL.md` and `.../references/secrets.md` — edited copies kept; upstream home is now `.claude/skills/diel-cloud/`
- `.github/workflows/aeon.yml` — `workflow-edits-overlap`: your 120-minute timeout, the App-token wiring through `AEON_GH_TOKEN`, and the `scripts/run-skill.sh` delegation all sit on lines upstream also changed, so the 3-way merge is refused and the file is untouched.

The watermark stays at `8597ffa` — it only moves when a sync PR merges.

## Notes worth knowing

- `migrate` took ~4 minutes of CPU: `difflib.SequenceMatcher` compares your 130 KB workflow against up to 30 upstream versions at ~16s each. I ran it as a background process; the plan, apply and sync steps will hit the same cost.
- The repo-secret/variable advisory list came back `null` — this token has no secrets/variables scope. Nothing depends on it.
- I corrected the notification body after sending it: I had written "23 commits behind" from a misread, the compare actually shows 4 (`8597ffa..0dd2996`). The queued payload and the log entry now say 4.
- Log entry appended under `### diel-cloud-update` in `memory/logs/2026-12-23.md`; notification sent with mute-key `diel-cloud-update:0dd2996`. No commits from here on — the post-run step carries the log to main.

**Follow-up:** merge PR #34 and the next run syncs the 4 pending upstream commits.
