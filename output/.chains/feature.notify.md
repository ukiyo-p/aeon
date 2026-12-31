### feature
- time: 2026-12-31T12:25:52Z
- run: 52960815929
- mode: write
- status: FEATURE_OK
✅ Feature Built - ukiyo-p/aeon #119 (three-record gate)

**Feature Built - 2026-12-31 - ukiyo-p/aeon**

Three-record gate for skill runs

Every Diel Cloud skill run is supposed to leave three records that say the same thing: an entry in `memory/logs/`, the captured run output at `output/.chains/<skill>.md`, and - when the run spoke up - the message that went out at `output/.chains/<skill>.notify.md`. Until now nothing actually checked that. `scripts/skill-log.sh` had a `verify` command, but the test that used it only *printed* disagreements and exited 0 regardless, and the test itself was parked in the CI exclusion list. This adds a `gate` command that walks every skill the operator has enabled and fails the build when a run's three records disagree, or when a run produced output but logged nothing at all.

Why this matters:
The three-record contract is item #90.6 of the memory-quality roadmap (issue #107), and it was the last piece that existed on paper but not in CI. Without it, a skill can drift silently: the health loop scores a run from a log entry that no longer matches what the run actually did, and the operator reads a notification about work no record shows. The interesting part is what blocked it for so long. The exclusion note blamed "pre-existing self-improve chain-artifact drift (targets log=7 chain=5)" - but that drift had already been fixed by #101. The real cause was the counter itself: it matched every `a/b` in a record, so `auth/identity`, `commits/pushes` and half of a PR URL all counted as repositories. A number built from that can't be compared honestly - records that agree fail, and a real disagreement hides in the noise.

What was built:
- `scripts/skill-log.sh` - new `gate` subcommand: reads the enabled skill set straight from `diel-cloud.yml` (not a list copied into a test, so enabling or retiring a skill changes what is gated the moment it is committed), finds each skill's newest log entry, and runs the full three-record comparison over it.
- `scripts/skill-log.sh` - `target_set` / `count_targets` rewritten: a repo counts as a target only when a record ties it to an issue or a pull request (`ukiyo-p/ukiyo#74`, `ukiyo-p/ukiyo !74`, or a `github.com/ukiyo-p/ukiyo/pull/74` URL). On the committed records this takes `self-improve` from 7 phantom targets to the one repo it touched, and `feature` from 11 to 2.
- `scripts/skill-log.sh` - `verify` now compares target *sets* rather than counts, and reads the notify copy for targets, skip lines and status token as well as the chain artifact.
- `scripts/skill-log.sh` - `evidences_target`: a log entry may satisfy a claim in short form (`aeon #102` for `ukiyo-p/aeon`), which is how a record abbreviates once the org is constant.
- `scripts/tests/test_skill_log.sh` - the reporting loop is replaced by 17 gate assertions over the committed tree plus two fixture trees, one per failure mode: a chain artifact with no log entry, a chain naming an undeclared repo, a notify message claiming a repo the log doesn't, a notify message reporting a different outcome, a skip the log omits, and a partial envelope.
- `scripts/tests/ci-lanes.txt` / `ci-lanes-exclude.txt` - the suite moves out of the exclusion list and into ci-tests lane 3, so the gate runs on every push.
- `CLAUDE.md` + regenerated `AGENTS.md` - the run-log envelope section documents `gate` and the anchored target rule, so the next skill run writes records the gate can read.

How it works:
For each enabled skill, `gate` finds the newest `memory/logs/*.md` containing a `### <skill>` heading and classifies that run three ways. A chain artifact with no log entry is a hard FAIL - #90.5 says even a quiet run writes both, and a run that produced output but logged nothing is exactly the drift these records exist to catch; the old loop `continue`d past it in silence. An entry with no `- run:` line predates the writer, so it is reported as grandfathered rather than failed: the gate can't hold a record to a shape it never produced, and a suite that stays red until thirteen skills each run once is a suite someone excludes again by tomorrow. Everything else goes through `verify`. The direction of the target comparison is deliberate - the log entry is the record the next run greps to dedupe against, so the chain artifact and the deliberately shorter notification may name fewer repos than it, never one more. On this branch the gate prints `3 compared, 10 grandfathered, 0 with no records` and `GATE_ENGAGED compared=3`; that count rises on its own as each skill's next run lands.

Building it turned up a real disagreement on `main`: heartbeat's log entry names `aeon #102` where its captured output names `ukiyo-p/aeon #118`. The records agree about which repo the run touched and disagree about nothing else, so the fix was the short-form evidence rule rather than a looser gate.

What's next:
This closes #107 and completes the #90 run-record roadmap; the remaining tightening is on the data side, as the ten grandfathered skills each run once and fall under the gate. Worth watching whether any of them trips a real disagreement on first comparison.

PR: https://github.com/ukiyo-p/aeon/pull/119

FEATURE_OK

🔗 https://github.com/ukiyo-p/aeon/pull/119