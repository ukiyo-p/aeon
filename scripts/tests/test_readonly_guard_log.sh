#!/usr/bin/env bash
# Regression test for diel-cloud.yml's "Read-only capability guard" step: a
# successful read-only skill's run-log entry must carry its real captured
# output under a "### <skill>" heading (the shape every read-only SKILL.md's
# own instructions look for on the next run's dedup/diff), not a
# content-free stub - while a failed or output-less run must still fall back
# to the stub so nothing stale gets logged as this run's result.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/tests/lib/runner-paths.sh"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WORKFLOW="$(runner_workflow "$ROOT")"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# The guard no longer writes the log itself - it calls the one writer, so every
# case below must stage that script into the throwaway workdir or the guard
# would be testing its own failure path. Fixed run id, because GITHUB_RUN_ID is
# set for real on the runner and the writer dedupes on it.
RUN_ID="guard-test-run"

# Extract the guard verbatim from the "Read-only capability guard" step: from
# its first `SKILL=` assignment (there are several elsewhere in the workflow
# for other steps - anchor on the step name first, then take the first match
# after that) up to (excluding) the CODE_PATHS revert logic - same anchored
# extraction pattern as test_chain_runner_invalid_dispatch.sh, deliberately
# NOT keyed to comment wording (which is expected to keep changing).
awk '
  /^      - name: Read-only capability guard$/ { step=1 }
  step && !on && /^          SKILL=/ { on=1 }
  on && /^          CODE_PATHS=/ { exit }
  on { print }
' "$WORKFLOW" | sed 's/^          //' > "$TMP/guard.sh"
grep -q 'CAPTURED="output/.chains' "$TMP/guard.sh" && grep -q 'RUN_OUTCOME' "$TMP/guard.sh" \
  || { echo "FAIL: extraction anchor drifted - expected content missing from extracted guard" >&2; cat "$TMP/guard.sh" >&2; exit 1; }
# The guard must reach the writer, not assemble the entry itself. Keyed on the
# invocation, not on comment wording.
grep -q 'skill-log.sh append' "$TMP/guard.sh" \
  || { echo "FAIL: extracted guard does not call scripts/skill-log.sh append - the one-writer rule (#90.4) is not enforced by this step" >&2; exit 1; }

fail=0
pass() { echo "ok   - $1"; }
bad() { echo "FAIL - $1"; fail=1; }

run_guard() {
  # $1 = steps.skill.outputs.name, $2 = steps.run.outcome, $3 = captured
  # output/.chains/<skill>.md, $4 = the harness final output (/tmp/skill-result.txt),
  # $5 = today's log as committed at checkout (makes the workdir a git repo),
  # $6 = text the skill itself appended to today's log during the run.
  local skill="$1" outcome="$2"
  local workdir="$TMP/run-$RANDOM"
  local log
  log="memory/logs/$(date -u +%Y-%m-%d).md"
  mkdir -p "$workdir/memory/logs" "$workdir/output/.chains" "$workdir/scripts"
  cp "$ROOT/scripts/skill-log.sh" "$workdir/scripts/skill-log.sh"
  if [ -n "${3:-}" ]; then printf '%s' "$3" > "$workdir/output/.chains/${skill}.md"; fi
  if [ -n "${4:-}" ]; then printf '%s' "$4" > "$workdir/skill-result.txt"; fi
  if [ -n "${5:-}" ]; then
    printf '%s' "$5" > "$workdir/$log"
    git -C "$workdir" init -q && git -C "$workdir" add "$log" \
      && git -C "$workdir" -c user.name=t -c user.email=t@t commit -qm seed
  fi
  if [ -n "${6:-}" ]; then printf '%s' "$6" >> "$workdir/$log"; fi
  (
    cd "$workdir" || exit 1
    export GITHUB_RUN_ID="$RUN_ID"
    sed "s|\${{ steps.skill.outputs.name }}|$skill|; s|\${{ steps.run.outcome }}|$outcome|; s|/tmp/skill-result.txt|$workdir/skill-result.txt|" "$TMP/guard.sh" > guard.sh
    # -e, like the runner's default bash shell for a run: step: without it a
    # guard that dies halfway still looks like a pass.
    bash -e guard.sh
  )
  cat "$workdir/$log" 2>/dev/null
}

# Successful run with real captured output → the log entry carries the real
# content under a "### <skill>" heading (3-hash - what narrative-tracker,
# github-trending, token-pick, etc.'s own SKILL.md all instruct diffing
# against), not the old content-free "## <skill> (read-only)" stub.
out=$(run_guard narrative-tracker success '*Narrative Tracker - 2026-09-08*
TRANSITIONS
• NEW: ZCAT/privacy')
echo "$out" | grep -q '^### narrative-tracker$' && pass "success: writes a 3-hash '### <skill>' heading" \
  || bad "success: missing '### narrative-tracker' heading"
echo "$out" | grep -q 'NEW: ZCAT/privacy' && pass "success: real captured output lands in the log" \
  || bad "success: captured output missing from the log entry"

# Routing through the writer must buy the envelope a write-mode entry has. Before
# #90.4 the guard wrote a bare heading, so every read-only run's entry was the
# one record in the day's log with no time, run id, mode or status - which is
# what verify and the health loop read.
for line in '- time:' '- run:' '- mode:' '- status:'; do
  echo "$out" | grep -qF -- "$line" && pass "success: envelope carries '$line'" \
    || bad "success: envelope missing '$line' (guard wrote a bare heading again)"
done
echo "$out" | grep -qF -- '- mode: read-only' && pass "success: mode recorded as read-only" \
  || bad "success: - mode: read-only missing"
status_line=$(echo "$out" | grep -m1 -E '^- status:' || true)
[ -n "${status_line#- status: }" ] && pass "success: status token derived from the body ($status_line)" \
  || bad "success: status token empty - the writer recorded no outcome"
echo "$out" | grep -qF -- "- run: $RUN_ID" && pass "success: entry carries this run's id" \
  || bad "success: entry does not name run $RUN_ID, so a rerun could not dedupe it"

# Failed run → falls back to the stub, but STILL under the same "### <skill>"
# heading level (CLAUDE.md's Log contract + aeon-doctor's own health check both
# expect every skill's entry at this level, regardless of outcome) - no
# stale/wrong content masquerading as this run's real output either.
out=$(run_guard narrative-tracker failure '')
echo "$out" | grep -q '^### narrative-tracker$' && pass "failure: still uses the '### <skill>' heading" \
  || bad "failure: heading level must match the success case (CLAUDE.md Log contract)"
echo "$out" | grep -q 'outcome=failure' && pass "failure: stub records the real outcome" \
  || bad "failure: stub should record outcome=failure"
echo "$out" | grep -qF -- '- status: RUN_FAILURE' && pass "failure: stub carries an explicit status token" \
  || bad "failure: stub should record - status: RUN_FAILURE (RUN_UNSET is for runs that named no token)"
for line in '- time:' '- run:' '- mode:'; do
  echo "$out" | grep -qF -- "$line" || bad "failure: envelope missing '$line'"
done

# Successful run but nothing was captured (empty/missing output/.chains file)
# → also falls back to the stub rather than logging an empty heading.
out=$(run_guard narrative-tracker success '')
echo "$out" | grep -q '^### narrative-tracker$' && echo "$out" | grep -q 'no output captured' \
  && pass "success-but-empty: falls back to the stub" \
  || bad "success-but-empty: should fall back to the stub, not log an empty '### ' heading"

# Successful run, but "Capture skill output" only wrote its own placeholder
# ("_No output captured._" - the literal string it emits when there was
# neither a pending notification nor a non-empty /tmp/skill-result.txt) →
# must NOT be treated as real content (it's non-empty, so a bare -s check
# would wrongly accept it and pollute the skill's own dedup baseline).
out=$(run_guard narrative-tracker success '_No output captured._')
echo "$out" | grep -q '_No output captured\._' && bad "placeholder: must not be logged as if it were real content" \
  || pass "placeholder: '_No output captured._' is treated as empty, not real output"

# Notify payload captured, but the skill put its log record in the final
# output -> both land under ONE heading; the record's own "### <skill>" line
# is dropped so the entry never carries a nested duplicate heading.
out=$(run_guard executor-mcp success '*Executor* - task done' '### executor-mcp
- Result: EXEC_OK')
echo "$out" | grep -q 'task done' && echo "$out" | grep -q 'Result: EXEC_OK' \
  && pass "final output: log record appended after the notify payload" \
  || bad "final output: notify payload and final-output record should both be logged"
[ "$(echo "$out" | grep -c '^### executor-mcp$')" -eq 1 ] && pass "final output: exactly one '### <skill>' heading" \
  || bad "final output: expected exactly one '### executor-mcp' heading"

# No notify: CAPTURED is a copy of the final output -> logged once, not twice.
# Counted as the body line only: the writer also records the token it derived
# from it, so a plain substring count would see two and call that a duplicate.
out=$(run_guard tx-explain success 'TX_EXPLAIN_OK' 'TX_EXPLAIN_OK')
[ "$(echo "$out" | grep -c '^TX_EXPLAIN_OK$')" -eq 1 ] && pass "no notify: final output logged once" \
  || bad "no notify: identical captured/final output must not be logged twice"
echo "$out" | grep -qF -- '- status: TX_EXPLAIN_OK' && pass "no notify: the token is the run's status" \
  || bad "no notify: - status: TX_EXPLAIN_OK should be recorded from the bare token"

# Stray self-log: the skill appended its own "### <skill>" entry during the run
# (today's log had one from an EARLIER run at checkout) -> guard must not add a
# second entry for this run.
prior='
### narrative-tracker
earlier run
'
out=$(run_guard narrative-tracker success 'captured body' '' "$prior" '
### narrative-tracker
self-logged body
')
[ "$(echo "$out" | grep -c '^### narrative-tracker$')" -eq 2 ] && ! echo "$out" | grep -q 'captured body' \
  && pass "self-log: guard skips appending a duplicate entry" \
  || bad "self-log: guard must not double up a self-written '### <skill>' entry"

# Earlier same-day entry only (no self-log this run) -> guard still appends.
out=$(run_guard narrative-tracker success 'captured body' '' "$prior")
[ "$(echo "$out" | grep -c '^### narrative-tracker$')" -eq 2 ] && echo "$out" | grep -q 'captured body' \
  && pass "earlier entry: an entry from a prior run does not suppress this run's log" \
  || bad "earlier entry: guard must still append when the only '### <skill>' was committed before the run"

# A cancelled run gets the same envelope with its own token, so a cancel is
# greppable in the log instead of looking like a run that produced no output.
out=$(run_guard narrative-tracker cancelled '')
echo "$out" | grep -qF -- '- status: RUN_CANCELLED' && echo "$out" | grep -q 'outcome=cancelled' \
  && pass "cancelled: stub records - status: RUN_CANCELLED" \
  || bad "cancelled: expected - status: RUN_CANCELLED with outcome=cancelled"

# Successful run with nothing captured: the stub must still name a status, and it
# is not a failure - RUN_NO_OUTPUT keeps it distinguishable from one.
out=$(run_guard narrative-tracker success '')
echo "$out" | grep -qF -- '- status: RUN_NO_OUTPUT' && pass "no output: distinct token, not RUN_FAILURE" \
  || bad "no output: expected - status: RUN_NO_OUTPUT"

# The same run id is already in the log for this skill (the step ran, wrote its
# entry, and ran again). The guard's heading-count cannot see that as a new
# self-log, so the writer's skill+run dedupe is the thing that must stop the
# second entry - the mechanism #90.4 says to rely on.
same_run='
### narrative-tracker
- time: 2026-01-01T00:00:00Z
- run: guard-test-run
- mode: read-only
- status: ALREADY_LOGGED
body from the first attempt
'
out=$(run_guard narrative-tracker success 'captured body' '' "$same_run")
[ "$(echo "$out" | grep -c '^### narrative-tracker$')" -eq 1 ] && ! echo "$out" | grep -q 'captured body' \
  && pass "same run id: the writer refuses the second entry" \
  || bad "same run id: guard logged $RUN_ID twice for one skill"

echo "---"
[ "$fail" -eq 0 ] && echo "ALL PASS" || echo "SOME FAILED"
exit "$fail"
