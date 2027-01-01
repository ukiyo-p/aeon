#!/usr/bin/env bash
# Tests for scripts/skill-log.sh - the one writer behind a run's three records
# (issue #90): the envelope every entry must carry, the dedup that stops a run
# being logged twice by the skill and the workflow, and the verify half that
# fails when the log entry and the captured chain output disagree on facts.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WRITER="$ROOT/scripts/skill-log.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail=0
pass() { echo "ok   - $1"; }
bad() { echo "FAIL - $1"; fail=1; }

[ -x "$WRITER" ] && pass "writer is executable" || bad "writer is not executable"

app() { bash "$WRITER" append --log-dir "$TMP/logs" "$@"; }

# Write a chain/notify record through the same envelope header the capture step
# uses (#90.2): $1=path $2=skill $3=status $4=body-file
hdr() {
  bash "$WRITER" header --skill "$2" --mode write --run-id 1 \
    --utc 2026-12-30T10:00:00Z --status "$3" --body-file "$4" >"$1"
}

# --- envelope -------------------------------------------------------------

out=$(bash "$WRITER" append --skill heartbeat --mode read-only --status HEARTBEAT_OK \
  --run-id 4242 --utc 2026-12-30T09:46:12Z --stdout --body-file - <<'BODY'
- STATUS_PAGE=ok
- watched 2 repos
BODY
)
printf '%s\n' "$out" | grep -q '^### heartbeat$' && pass "heading is '### <skill>'" \
  || bad "heading wrong: $out"
for line in '- time: 2026-12-30T09:46:12Z' '- run: 4242' '- mode: read-only' '- status: HEARTBEAT_OK'; do
  printf '%s\n' "$out" | grep -qF -- "$line" && pass "envelope carries '$line'" \
    || bad "envelope missing '$line'"
done
printf '%s\n' "$out" | grep -qF 'watched 2 repos' && pass "body kept under the envelope" \
  || bad "body lost"

# --- status derivation ----------------------------------------------------

out=$(bash "$WRITER" append --skill feature --stdout --body-file - <<'BODY'
### feature
- FEATURE_SKIP: ukiyo-p/ukiyo - no eligible open issue
FEATURE_OK
BODY
)
[ "$(printf '%s\n' "$out" | grep -c '^### feature$')" -eq 1 ] \
  && pass "a body's own '### <skill>' heading is stripped" \
  || bad "duplicate heading in one entry"
printf '%s\n' "$out" | grep -qF -- '- status: FEATURE_OK' \
  && pass "status derived from the body's bare token" \
  || bad "status not derived: $out"

out=$(bash "$WRITER" append --skill quiet-skill --stdout --body-file - <<'BODY'
- nothing to say
BODY
)
printf '%s\n' "$out" | grep -qF -- '- status: RUN_UNSET' \
  && pass "a run with no token says RUN_UNSET instead of inventing success" \
  || bad "invented a status: $out"

out=$(bash "$WRITER" append --skill empty-skill --stdout)
printf '%s\n' "$out" | grep -qF -- '- (no output recorded)' \
  && pass "an empty body still writes an entry" \
  || bad "empty body wrote nothing: $out"

# --- validation -----------------------------------------------------------

app --skill x --mode maybe --stdout >/dev/null 2>&1; [ $? -eq 2 ] \
  && pass "rejects an unknown mode" || bad "accepted mode 'maybe'"
app --skill x --status "Not A Token" --stdout >/dev/null 2>&1; [ $? -eq 2 ] \
  && pass "rejects a status that is not a token" || bad "accepted a prose status"
app --skill "bad name" --stdout >/dev/null 2>&1; [ $? -eq 2 ] \
  && pass "rejects a skill name with a space" || bad "accepted a bad name"

# --- dedup ----------------------------------------------------------------

mkdir -p "$TMP/logs"
printf '# log\n' >"$TMP/logs/$(date -u +%Y-%m-%d).md"
app --skill pr-review --run-id 900 --body-file - <<'BODY' >/dev/null
PR_REVIEW_OK
BODY
app --skill pr-review --run-id 900 --body-file - <<'BODY' >/dev/null
PR_REVIEW_OK
BODY
TODAY_LOG="$TMP/logs/$(date -u +%Y-%m-%d).md"
[ "$(grep -c '^### pr-review$' "$TODAY_LOG")" -eq 1 ] \
  && pass "the same run id cannot log the same skill twice" \
  || bad "duplicate entry for one run"
app --skill pr-review --run-id 901 --body-file - <<'BODY' >/dev/null
PR_REVIEW_OK
BODY
[ "$(grep -c '^### pr-review$' "$TODAY_LOG")" -eq 2 ] \
  && pass "a later run of the same skill appends its own entry" \
  || bad "second run was swallowed"

# --- append to a file the caller resolved ---------------------------------

# The read-only guard in diel-cloud.yml names today's log, checks that file for a
# stray self-written entry, and then hands the same path here. If append
# re-resolved the date instead, a run crossing midnight would be deduped against
# one file and written into another.
: >"$TMP/empty-body.md"
bash "$WRITER" append --skill nightly --mode read-only --status NIGHTLY_OK --run-id 12 \
  --utc 2026-12-31T00:00:00Z --log "$TMP/nested/2026-12-31.md" --body-file "$TMP/empty-body.md" \
  >/dev/null 2>&1
[ -f "$TMP/nested/2026-12-31.md" ] && pass "--log creates the parent directory it was given" \
  || bad "--log did not write to the path named: $out"
grep -q '^### nightly$' "$TMP/nested/2026-12-31.md" \
  && pass "--log writes the entry where the caller pointed" \
  || bad "entry landed elsewhere"
grep -qF -- '- mode: read-only' "$TMP/nested/2026-12-31.md" \
  && pass "--log entry keeps the envelope" || bad "--log entry has no envelope"
bash "$WRITER" append --skill nightly --run-id 12 --log "$TMP/nested/2026-12-31.md" \
  --body-file "$TMP/empty-body.md" >/dev/null 2>&1
[ "$(grep -c '^### nightly$' "$TMP/nested/2026-12-31.md")" -eq 1 ] \
  && pass "dedup runs on the explicit file, not only on the default one" \
  || bad "same run id logged twice into an explicit --log file"
bash "$WRITER" append --skill nightly --run-id 13 --log "$TMP/nested/2026-12-31.md" \
  --body-file "$TMP/empty-body.md" >/dev/null 2>&1
[ "$(grep -c '^### nightly$' "$TMP/nested/2026-12-31.md")" -eq 2 ] \
  && pass "a different run id appends to the same explicit file" \
  || bad "second run swallowed by --log path"

# The writer must not consume the file it was given. It once removed every
# --body-file at exit, including a caller-named one, so the second append of the
# same body - a skill logging, then the workflow logging on its behalf - failed
# with "no such body file" and the run left no record at all.
[ -f "$TMP/empty-body.md" ] && pass "a caller-named --body-file survives the append" \
  || bad "the writer deleted a file it did not create"
printf 'SECOND_BODY_OK\n' >"$TMP/twice.md"
bash "$WRITER" append --skill twice --run-id 30 --log "$TMP/twice-log.md" --body-file "$TMP/twice.md" >/dev/null 2>&1
bash "$WRITER" append --skill twice --run-id 31 --log "$TMP/twice-log.md" --body-file "$TMP/twice.md" >/dev/null 2>&1
[ "$(grep -c '^### twice$' "$TMP/twice-log.md")" -eq 2 ] \
  && pass "one body file can be logged by two runs" \
  || bad "the second append lost the body file"

# --- verify ---------------------------------------------------------------

LOG="$TMP/verify-log.md"
CHAIN="$TMP/chain.md"
NOTIFY="$TMP/notify.md"
printf '# log\n' >"$LOG"
bash "$WRITER" append --skill pr-review --run-id 1 --utc 2026-12-30T10:00:00Z --stdout \
  --body-file - <<'BODY' >>"$LOG"
- ukiyo-p/ukiyo #107 reviewed
- ukiyo-p/aeon #42 reviewed
PR_REVIEW_OK
BODY
printf 'pr-review: ukiyo-p/ukiyo - 2 reviewed\nPR_REVIEW_OK\n' >"$TMP/notify-body.md"
hdr "$NOTIFY" pr-review PR_REVIEW_OK "$TMP/notify-body.md"
printf 'PR_REVIEW_OK\n- ukiyo-p/ukiyo #107 issue\n- ukiyo-p/aeon #42 clean\n' >"$TMP/chain-body.md"
hdr "$CHAIN" pr-review PR_REVIEW_OK "$TMP/chain-body.md"
bash "$WRITER" verify --skill pr-review --log "$LOG" --chain "$CHAIN" --notify "$NOTIFY" \
  >/dev/null 2>&1 && pass "verify passes when the records agree" \
  || bad "verify rejected agreeing records"
bo() { hdr "$CHAIN" pr-review "$1" "$2"; }

# #90.6 run-id parity: a stale chain left over when capture is skipped after a
# failed Run step must be named as stale, not compared for count facts.
sed 's/^- run: 1$/- run: 999/' "$CHAIN" >"$TMP/stale-chain.md"
out=$(SKILL_LOG_REQUIRE_SAME_RUN=1 bash "$WRITER" verify --skill pr-review --log "$LOG" --chain "$TMP/stale-chain.md" --notify "$NOTIFY" 2>&1)
printf '%s' "$out" | grep -q 'run id log=1 chain=999' \
  && pass "verify names a stale chain run id" || bad "stale chain missed: $out"
sed 's/^- run: 1$/- run: 999/' "$NOTIFY" >"$TMP/stale-notify.md"
out=$(SKILL_LOG_REQUIRE_SAME_RUN=1 bash "$WRITER" verify --skill pr-review --log "$LOG" --chain "$CHAIN" --notify "$TMP/stale-notify.md" 2>&1)
printf '%s' "$out" | grep -q 'run id log=1 notify=999' \
  && pass "verify names a stale notify run id" || bad "stale notify missed: $out"

printf 'FEATURE_OK\n- reviewed ukiyo-p/ukiyo\n' >"$TMP/chain-body.md"
bo FEATURE_OK "$TMP/chain-body.md"
out=$(bash "$WRITER" verify --skill pr-review --log "$LOG" --chain "$CHAIN" 2>&1)
printf '%s' "$out" | grep -q 'status token' \
  && pass "verify fails when the chain output names a different status" \
  || bad "status disagreement missed: $out"

printf 'PR_REVIEW_SKIP: ukiyo-p/ukiyo - checks failing\nPR_REVIEW_SKIP: ukiyo-p/aeon - stale\nPR_REVIEW_OK\n- ukiyo-p/ukiyo\n- ukiyo-p/aeon\n' >"$TMP/chain-body.md"
bo PR_REVIEW_OK "$TMP/chain-body.md"
out=$(bash "$WRITER" verify --skill pr-review --log "$LOG" --chain "$CHAIN" 2>&1)
printf '%s' "$out" | grep -q 'skip lines' \
  && pass "verify fails when the chain skipped work the log does not record" \
  || bad "skip disagreement missed: $out"

# Prose 'skipped' in a captured final output is not a skip line.
printf '%s\n' \
  'PR_REVIEW_OK' \
  '- No `needs-rework` label on any open PR, so no label was removed. Nothing was skipped as draft, external-bot, stale SHA or labeled-no-findings.' \
  '- `gh pr checkout` skipped again in favour of `git fetch origin refs/heads/<branch>`' \
  >"$TMP/chain-body.md"
bo PR_REVIEW_OK "$TMP/chain-body.md"
out=$(bash "$WRITER" verify --field skips --skill pr-review --log "$LOG" --chain "$CHAIN" 2>&1)
[ $? -eq 0 ] && pass "verify ignores prose 'skipped' mentions in captured output" \
  || bad "prose 'skipped' failed skip parity: $out"
printf 'PR_REVIEW_SKIP: ukiyo-p/ukiyo - stale\nPR_REVIEW_OK\n' >"$TMP/chain-body.md"
bo PR_REVIEW_OK "$TMP/chain-body.md"
out=$(bash "$WRITER" verify --field skips --skill pr-review --log "$LOG" --chain "$CHAIN" 2>&1)
printf '%s' "$out" | grep -q 'skip lines' \
  && pass "verify still fails on a real SKIP line the log omits" \
  || bad "real skip line missed: $out"

printf 'PR_REVIEW_OK\n- ukiyo-p/ukiyo #107 reviewed\n- ukiyo-p/aeon #42 reviewed\n' >"$TMP/chain-body.md"
bo PR_REVIEW_OK "$TMP/chain-body.md"
out=$(bash "$WRITER" verify --skill pr-review --log "$LOG" --chain "$TMP/absent.md" 2>&1)
[ $? -eq 0 ] && pass "verify skips a run with no chain artifact" \
  || bad "verify failed on a missing chain: $out"

printf '### legacy\n- wrote a thing\nLEGACY_OK\n' >"$TMP/legacy.md"
out=$(bash "$WRITER" verify --skill legacy --log "$TMP/legacy.md" --chain "$TMP/absent.md" 2>&1)
printf '%s' "$out" | grep -q 'envelope' \
  && pass "verify flags an entry that predates the envelope" \
  || bad "envelope check silent: $out"

# A day's log can hold several runs of the same skill; verify must compare
# only the latest '### <skill>' entry, not the oldest status via grep -m1.
MULTI_LOG="$TMP/multi-log.md"
printf '# log\n' >"$MULTI_LOG"
bash "$WRITER" append --skill pr-review --run-id 1 --utc 2026-12-30T10:00:00Z --stdout \
  --body-file - <<'BODY' >>"$MULTI_LOG"
- ukiyo-p/ukiyo #107 reviewed
OLD_STATUS
BODY
bash "$WRITER" append --skill pr-review --run-id 2 --utc 2026-12-30T11:00:00Z --stdout \
  --body-file - <<'BODY' >>"$MULTI_LOG"
- ukiyo-p/ukiyo #107 reviewed
- ukiyo-p/aeon #42 reviewed
NEW_STATUS
BODY
printf 'NEW_STATUS\n- ukiyo-p/ukiyo #107 issue\n- ukiyo-p/aeon #42 clean\n' >"$TMP/chain-body.md"
hdr "$TMP/multi-chain.md" pr-review NEW_STATUS "$TMP/chain-body.md"
out=$(bash "$WRITER" verify --skill pr-review --log "$MULTI_LOG" --chain "$TMP/multi-chain.md" 2>&1)
[ $? -eq 0 ] && pass "verify checks the latest entry when a day has multiple runs" \
  || bad "verify used an earlier entry: $out"

printf 'OLD_STATUS\n' >"$TMP/chain-body.md"
hdr "$TMP/multi-chain-old.md" pr-review OLD_STATUS "$TMP/chain-body.md"
out=$(bash "$WRITER" verify --skill pr-review --log "$MULTI_LOG" --chain "$TMP/multi-chain-old.md" 2>&1)
printf '%s' "$out" | grep -q 'status token log=NEW_STATUS chain=OLD_STATUS' \
  && pass "verify rejects a chain matching only an older entry" \
  || bad "stale-entry disagreement missed: $out"

printf 'NEW_STATUS\n' >"$TMP/chain-body.md"
hdr "$TMP/multi-chain-bare.md" pr-review NEW_STATUS "$TMP/chain-body.md"
out=$(bash "$WRITER" verify --skill pr-review --log "$MULTI_LOG" --chain "$TMP/multi-chain-bare.md" 2>&1)
[ $? -eq 0 ] && pass "verify agrees when the latest entry has no targets to count" \
  || bad "verify failed on target-free records: $out"

# #90.2: the envelope check applies to chain and notify records as well as
# the log entry. A bare chain artifact with no - run: is not a valid record.
printf 'PR_REVIEW_OK\n' >"$TMP/bare-chain.md"
out=$(bash "$WRITER" verify --skill pr-review --field envelope --log "$LOG" \
  --chain "$TMP/bare-chain.md" 2>&1)
printf '%s' "$out" | grep -q 'chain missing' \
  && pass "verify requires the envelope on the chain artifact" \
  || bad "bare chain passed the envelope check: $out"
printf 'pr-review: ukiyo-p/ukiyo\n' >"$TMP/bare-notify.md"
out=$(bash "$WRITER" verify --skill pr-review --field envelope --log "$LOG" \
  --notify "$TMP/bare-notify.md" 2>&1)
printf '%s' "$out" | grep -q 'notify missing' \
  && pass "verify requires the envelope on the notify copy" \
  || bad "bare notify passed the envelope check: $out"

# --- #90.1 fact parity: counts and specific skip claims -------------------
# Status-token parity alone misses a chain that changes a count or swaps a
# skipped item while keeping the same number of SKIP lines.
FACT_LOG="$TMP/fact-log.md"
printf '# log\n' >"$FACT_LOG"
bash "$WRITER" append --skill fleet-check --run-id 77 --utc 2026-12-30T10:00:00Z --stdout \
  --body-file - <<'BODY' >>"$FACT_LOG"
- swept 3 repos, filed 2 PRs
- FLEET_SKIP: ukiyo-p/ukiyo #103 - covered by PR #111
FLEET_OK
BODY
cat >"$TMP/fact-chain.md" <<'BODY'
- swept 3 repos, filed 2 PRs
- FLEET_SKIP: ukiyo-p/ukiyo #103 - already covered
FLEET_OK
BODY
cat >"$TMP/fact-notify.md" <<'BODY'
3 repos, 2 PRs; ukiyo-p/ukiyo #103 skipped
FLEET_OK
BODY
bash "$WRITER" verify --skill fleet-check --field facts --log "$FACT_LOG" \
  --chain "$TMP/fact-chain.md" --notify "$TMP/fact-notify.md" >/dev/null 2>&1 \
  && pass "fact parity accepts shorter notify wording with the same facts" \
  || bad "fact parity rejected agreeing records"

printf -- '- swept 4 repos, filed 2 PRs\n- FLEET_SKIP: ukiyo-p/ukiyo #103\nFLEET_OK\n' >"$TMP/fact-chain.md"
out=$(bash "$WRITER" verify --skill fleet-check --field facts --log "$FACT_LOG" \
  --chain "$TMP/fact-chain.md" 2>&1)
printf '%s' "$out" | grep -q 'count fact log=chain=4 repos' \
  && pass "fact parity names a count the log does not back" \
  || bad "count drift missed: $out"
bash "$WRITER" verify --skill fleet-check --field facts --log "$FACT_LOG" \
  --chain "$TMP/fact-chain.md" >/dev/null 2>&1 \
  && pass "a count mismatch alone does not fail the run" \
  || bad "a count mismatch failed verify: $out"

printf -- '- swept 3 repos, filed 2 PRs\n- FLEET_SKIP: ukiyo-p/ukiyo #74 - skipped\nFLEET_OK\n' >"$TMP/fact-chain.md"
out=$(bash "$WRITER" verify --skill fleet-check --field facts --log "$FACT_LOG" \
  --chain "$TMP/fact-chain.md" 2>&1)
printf '%s' "$out" | grep -q 'skip claims log=chain names .*#74' \
  && pass "fact parity fails when a SKIP line names a different item" \
  || bad "skip-claim swap missed: $out"

printf 'FLEET_SKIP: ukiyo-p/ukiyo #103 - covered by PR #111\nFLEET_OK\n' >"$TMP/fact-chain.md"
printf '4 repos shipped\nFLEET_OK\n' >"$TMP/fact-notify.md"
out=$(bash "$WRITER" verify --skill fleet-check --field facts --log "$FACT_LOG" \
  --chain "$TMP/fact-chain.md" --notify "$TMP/fact-notify.md" 2>&1)
printf '%s' "$out" | grep -q 'count fact log=notify=4 repos' \
  && pass "fact parity checks count facts in the notify copy too" \
  || bad "notify count drift missed: $out"

# Wording and layout differences are not disagreements.
printf -- '- Reviewed 0, skipped 12 of 8 PRs\n- Skipped: 12 (all reviewed)\nFLEET_OK\n' >"$TMP/words-body.md"
bash "$WRITER" append --skill fleet-words --run-id 78 --stdout --body-file "$TMP/words-body.md" >"$TMP/words-log.md"
printf '12 skipped, 8 PRs, 2 repos\nSkipped: ukiyo#1\nSkipped: ukiyo#2\nFLEET_OK\n' >"$TMP/words-chain.md"
sed -i.bak 's/^- Skipped: 12 (all reviewed)$/- Skipped: 12 (ukiyo#1, #2)/' "$TMP/words-log.md"
out=$(bash "$WRITER" verify --skill fleet-words --field facts --log "$TMP/words-log.md" --chain "$TMP/words-chain.md" 2>&1) \
  && pass "a count the log words differently or never states is accepted" \
  || bad "wording difference failed fact parity: $out"
out=$(bash "$WRITER" verify --skill fleet-words --field skips --log "$TMP/words-log.md" --chain "$TMP/words-chain.md" 2>&1) \
  && pass "splitting skips over more lines than the log is accepted" \
  || bad "skip layout failed parity: $out"

# --- the capture step keeps the run result as the chain artifact ----------

. "$ROOT/scripts/tests/lib/runner-paths.sh"
WORKFLOW="$(runner_workflow "$ROOT")"
awk '
  /^      - name: Capture skill output$/ { step = 1; next }
  step && /^      - name:/ { exit }
  step && !on && /^          SKILL=/ { on = 1 }
  on { print }
' "$WORKFLOW" | sed 's/^          //' >"$TMP/capture.sh"
grep -q 'output/.chains' "$TMP/capture.sh" \
  && pass "capture step extracted from $WORKFLOW" \
  || { bad "capture extraction drifted"; cat "$TMP/capture.sh"; }

run_capture() {
  # $1 = run result body (empty means no /tmp/skill-result.txt at all),
  # $2 = notify payload body (empty means the skill sent nothing).
  local dir="$TMP/capture-$RANDOM" pending
  mkdir -p "$dir/output/.chains"
  pending="$dir/pending"
  mkdir -p "$pending"
  [ -n "${3:-}" ] && printf '%s' "$3" >"$dir/output/.chains/heartbeat.notify.md"
  [ -n "${2:-}" ] && printf '%s' "$2" >"$pending/.pending-heartbeat.md"
  local result="$dir/skill-result.txt"
  if [ -n "${1:-}" ]; then printf '%s' "$1" >"$result"; else result="/nonexistent-$RANDOM"; fi
  sed "s|\${{ steps.skill.outputs.name }}|heartbeat|g; \
    s|scripts/skill-log.sh|$WRITER|g; s|/tmp/skill-result.txt|$result|g; \
    s|--run-id \"\$RUN_ID\"|--run-id 4242 --utc 2026-12-30T09:46:12Z|g" "$TMP/capture.sh" >"$dir/capture.sh"
  (
    cd "$dir" || exit 1
    SKILL_MODE=write GITHUB_RUN_ID=4242 DIELCLOUD_PENDING_DIR="$pending" bash capture.sh
  ) >"$dir/stdout" 2>&1
  printf '%s' "$(cat "$dir/output/.chains/heartbeat.md" 2>/dev/null)"
  printf '|%s' "$(cat "$dir/output/.chains/heartbeat.notify.md" 2>/dev/null)"
}

captured() { # $1=status $2=body
  printf '### heartbeat\n- time: 2026-12-30T09:46:12Z\n- run: 4242\n- mode: write\n- status: %s\n%s\n' "$1" "$2"
}

out=$(run_capture '## Summary
- 2 repos swept' '**Priority brief**
watched 2 repos')
[ "$out" = "$(captured RUN_UNSET '## Summary
- 2 repos swept')|$(captured RUN_UNSET '**Priority brief**
watched 2 repos')" ] \
  && pass "a notifying run keeps its result in the chain artifact, both enveloped" \
  || bad "chain artifact was replaced by the notify payload: $out"

out=$(run_capture '' 'only a message was sent')
[ "$out" = "$(captured RUN_NO_OUTPUT '_No output captured._')|$(captured RUN_UNSET 'only a message was sent')" ] \
  && pass "a notifying run with no result does not replace the chain artifact" \
  || bad "no-result capture promoted the notify payload: $out"

out=$(run_capture '## Summary
- 2 repos swept' '')
[ "$out" = "$(captured RUN_UNSET '## Summary
- 2 repos swept')|" ] \
  && pass "a quiet run writes no notify copy" \
  || bad "quiet run wrote a notify copy: $out"

out=$(run_capture 'done' '' 'message from an earlier run')
[ "$out" = "$(captured RUN_UNSET 'done')|" ] \
  && pass "a quiet run removes an earlier run's notify copy" \
  || bad "stale notify copy survived: $out"

out=$(run_capture '' '')
[ "$out" = "$(captured RUN_NO_OUTPUT '_No output captured._')|" ] \
  && pass "a silent run still writes an enveloped chain artifact" \
  || bad "silent capture wrong: $out"

# --- #90.2 capture envelope mode comes from the capability tier -----------
# steps.work.outputs.mode is only the 'skill' presence flag; passing it to
# skill-log.sh header fails every capture with mode='skill'. Execute the real
# capture step with SKILL_MODE=write and no result to prove the envelope lands.
awk '
  /^      - name: Capture skill output$/ { step = 1; next }
  step && /^      - name:/ { exit }
  step && !on && /^          SKILL=/ { on = 1 }
  on { print }
' "$WORKFLOW" | sed 's/^          //' >"$TMP/capture.sh"
! grep -q '^MODE=.*steps.work.outputs.mode' "$TMP/capture.sh" \
  && pass "capture step does not use the work presence flag as a capability mode" \
  || bad "capture step still assigns MODE from steps.work.outputs.mode"
CD="$TMP/capture"
mkdir -p "$CD/output/.chains"
sed "s|\${{ steps.skill.outputs.name }}|heartbeat|g; \
  s|scripts/skill-log.sh|$WRITER|g" "$TMP/capture.sh" >"$CD/capture.sh"
(
  cd "$CD" || exit 1
  SKILL_MODE=write GITHUB_RUN_ID=4242 bash capture.sh
) >"$CD/stdout" 2>&1 && pass "capture step succeeds with SKILL_MODE=write" \
  || bad "capture step failed: $(cat "$CD/stdout")"
grep -qF -- '- mode: write' "$CD/output/.chains/heartbeat.md" \
  && pass "captured chain artifact carries the real write mode" \
  || bad "captured chain artifact has no write mode"

# --- #90.5 quiet-run end-to-end (capture + read-only guard) -------------
# A quiet read-only run produces no result and no notify payload, yet the
# chain artifact and the log entry both exist, and the run sends no message.
awk '
  /^      - name: Read-only capability guard$/ { step = 1; next }
  step && /^      - name:/ { exit }
  step && !on && /^          SKILL=/ { on = 1 }
  on { print }
' "$WORKFLOW" | sed 's/^          //' >"$TMP/guard.sh"
grep -q 'skill-log.sh append' "$TMP/guard.sh" \
  && pass "read-only guard step extracted from $WORKFLOW" \
  || bad "guard extraction drifted"

GD="$TMP/quiet-guard"
mkdir -p "$GD/memory/logs" "$GD/output/.chains" "$GD/skills" "$GD/.github" "$GD/scripts" "$GD/docs" "$GD/bin"
for d in skills .github scripts docs bin; do : >"$GD/$d/.keep"; done
(
  cd "$GD" || exit 1
  git init -q
  git add skills .github scripts docs bin
  git -c user.name=test -c user.email=test@example.com commit -q -m init
)
sed "s|\${{ steps.skill.outputs.name }}|heartbeat|g; s|\${{ steps.run.outcome }}|success|g; \
  s|scripts/skill-log.sh|$WRITER|g" "$TMP/guard.sh" >"$GD/guard.sh"
captured RUN_NO_OUTPUT '_No output captured._' >"$GD/output/.chains/heartbeat.md"
(
  cd "$GD" || exit 1
  GITHUB_RUN_ID=4242 bash guard.sh
) >"$GD/stdout" 2>&1
QRC=$?
[ "$QRC" -eq 0 ] && pass "quiet read-only guard exits 0" || bad "quiet guard failed: $(cat "$GD/stdout")"
TODAY_LOG="$GD/memory/logs/$(date -u +%Y-%m-%d).md"
[ "$(grep -c '^### heartbeat$' "$TODAY_LOG" 2>/dev/null)" -eq 1 ] \
  && pass "quiet run still writes a log entry" || bad "quiet run wrote no log entry"
for line in '- run: 4242' '- mode: read-only' '- status: RUN_NO_OUTPUT'; do
  grep -qF -- "$line" "$TODAY_LOG" \
    && pass "quiet run log carries '$line'" || bad "quiet log missing '$line'"
done
grep -qF '_No output captured._' "$GD/output/.chains/heartbeat.md" \
  && pass "quiet run still writes the captured output" \
  || bad "quiet run wrote no chain artifact"
[ ! -f "$GD/output/.chains/heartbeat.notify.md" ] \
  && pass "quiet run sends no notify copy" || bad "quiet run wrote a notify copy"
# A writer failure must fail the guard, not downgrade to a warning.
rm -f "$TODAY_LOG"
( cd "$GD" && GITHUB_RUN_ID=4242 bash <(sed "s|$WRITER|false|g" "$GD/guard.sh") ) >"$GD/fail-stdout" 2>&1 \
  && bad "guard warns and succeeds when the writer fails" \
  || pass "guard fails when the writer appends no entry"

# --- the gate is wired into the runner and the CI path filter -------------
# Without a workflow step the gate runs only in a test suite; without these
# paths a cron auto-commit that changes only run records never triggers CI.
awk '
  /^      - name: Three-record gate$/ { step = 1; next }
  step && /^      - name:/ { exit }
  step { print }
' "$WORKFLOW" | grep -q 'bash scripts/skill-log.sh gate --root .' \
  && pass "runner workflow runs the three-record gate after capture and guard" \
  || bad "no three-record gate step in $WORKFLOW"
CI_WF="$ROOT/.github/workflows/ci-tests.yml"
[ "$(grep -c "'memory/logs/\*\*'" "$CI_WF")" -eq 2 ] &&
[ "$(grep -c "'output/.chains/\*\*'" "$CI_WF")" -eq 2 ] \
  && pass "ci-tests triggers on run-record paths for both PR and push" \
  || bad "ci-tests.yml path filter misses run records"

# --- the gate: #90.6 engaged over the committed records -------------------

# The gate is the contract with teeth. It derives the core set from the
# operator's own diel-cloud.yml (`enabled: true`) rather than a list copied into
# this file, and it fails when a run's three records disagree or when a captured
# run left no log entry at all. Before it existed, the committed-records loop
# only *reported* disagreements, which is why this suite sat in
# ci-lanes-exclude.txt: the gate was armed and never engaged.
gate_out=$(bash "$WRITER" gate --root "$ROOT" 2>&1)
gate_rc=$?
[ "$gate_rc" -eq 0 ] && pass "gate: every enabled skill's committed records agree" \
  || { bad "gate is red on the committed tree:"; printf '%s\n' "$gate_out" | sed 's/^/     /'; }
printf '%s\n' "$gate_out" | grep -q '^GATE_ENGAGED compared=[1-9]' \
  && pass "gate reports itself engaged with at least one skill compared" \
  || bad "gate did not report engagement: $gate_out"
printf '%s\n' "$gate_out" | grep -q '^gate: feature ok - log + chain + notify' \
  && pass "gate reads all three records when a skill has them" \
  || bad "feature was not compared against its notify copy: $gate_out"
# A latest entry written before the writer existed is named, not failed: the
# gate cannot hold a record to a shape it never produced, and a suite that stays
# red until thirteen skills each run once is a suite someone excludes again.
printf '%s\n' "$gate_out" | grep -q ' grandfathered - ' \
  && pass "gate names pre-writer entries instead of hiding them" \
  || bad "no grandfathered line: $gate_out"

# #90 adoption: every enabled skill's SKILL.md must name the one writer, and
# the gate reports the exact adoption state so the grandfathered backlog is
# visible rather than silently carried.
enabled_n=0
missing_writer=""
while IFS= read -r s; do
  [ -n "$s" ] || continue
  enabled_n=$((enabled_n + 1))
  grep -qF 'scripts/skill-log.sh' "$ROOT/skills/$s/SKILL.md" || missing_writer="$missing_writer $s"
done < <(grep -E '^  [A-Za-z0-9._-]+: \{[^}]*enabled: true' "$ROOT/diel-cloud.yml" |
  sed -E 's/^  ([A-Za-z0-9._-]+):.*/\1/')
[ -z "$missing_writer" ] && pass "every enabled skill names scripts/skill-log.sh in its SKILL.md" \
  || bad "enabled skills without the writer:$missing_writer"
printf '%s\n' "$gate_out" | grep -q "^GATE_ADOPTION compared=[1-9][0-9]* enabled=$enabled_n grandfathered=" \
  && pass "gate reports adoption over the enabled set ($enabled_n skills)" \
  || bad "adoption line wrong: $gate_out"
strict_out=$(bash "$WRITER" gate --root "$ROOT" --strict-adoption 2>&1)
[ $? -eq 1 ] && printf '%s\n' "$strict_out" | grep -q '^GATE_ADOPTION_FAIL:' \
  && pass "strict adoption fails and names the grandfathered backlog" \
  || bad "strict adoption did not report the backlog: $strict_out"

# --- the gate fails on each drift #90 exists to catch ---------------------

FX="$TMP/gate"
mkdir -p "$FX/memory/logs" "$FX/output/.chains"
cat >"$FX/diel-cloud.yml" <<'CFG'
skills:
  alpha: { enabled: true, schedule: "0 0 * * *", var: "" }
  beta: { enabled: false, schedule: "0 0 * * *", var: "" }
CFG
fxwrite() { # $1=path $2=skill $3=status $4=body (printf %b escapes)
  printf '%b' "$4" >"$TMP/fx-body.txt"
  bash "$WRITER" header --skill "$2" --mode write --run-id 1 \
    --utc 2026-12-30T10:00:00Z --status "$3" --body-file "$TMP/fx-body.txt" >"$1"
}
fxwrite "$FX/output/.chains/alpha.md" alpha ALPHA_OK '## Summary\n- shipped ukiyo-p/ukiyo#120\n\nALPHA_OK\n'

fxlog() {
  printf '%b' "$1" | bash "$WRITER" append --skill "${2:-alpha}" --mode write \
    --run-id "$3" --log "$FX/memory/logs/2026-12-31.md" --body-file - >/dev/null 2>&1
}
fxgate() { bash "$WRITER" gate --root "$FX" 2>&1; }

# A captured run that logged nothing is the drift the three records exist to
# catch: the run happened and no file says so. The old loop skipped it in silence.
out=$(fxgate)
printf '%s' "$out" | grep -q '^gate: alpha FAIL a captured run left no log entry' \
  && pass "gate fails when a chain artifact has no log entry" \
  || bad "silent run missed: $out"
printf '%s' "$out" | grep -q '^GATE_FAIL: alpha' \
  && pass "gate names the failing skill in its verdict" || bad "no verdict: $out"
# beta has a chain artifact of its own and no entry, and is not gated at all:
# the core set is the enabled set, not every directory under skills/.
fxwrite "$FX/output/.chains/beta.md" beta BETA_OK 'BETA_OK\n'
out=$(fxgate)
printf '%s' "$out" | grep -q 'beta' \
  && bad "a disabled skill was gated: $out" \
  || pass "gate takes the core set from the config, not from a copied list"

# The log entry must carry the repos the run reported.
fxlog 'ALPHA_OK\n- shipped a change\n' alpha 1
out=$(fxgate)
printf '%s' "$out" | grep -q 'chain names ukiyo-p/ukiyo' \
  && pass "gate fails when the chain names a repo the log entry does not" \
  || bad "undeclared target missed: $out"

fxlog 'ALPHA_OK\n- ukiyo-p/ukiyo#120 shipped\n' alpha 2
out=$(fxgate)
printf '%s' "$out" | grep -q '^gate: alpha ok - log + chain' \
  && pass "gate passes once the log entry carries the target" || bad "still red: $out"

# Skills abbreviate a repo once the org is constant: heartbeat's entry writes
# "aeon #102" where its captured output writes "ukiyo-p/aeon #118". The claim
# stays exact and the evidence accepts the short form. Without this the gate is
# red on records that agree, which is exactly how the last attempt landed in
# ci-lanes-exclude.txt.
fxlog 'ALPHA_OK\n- aeon #102 deduped\n' alpha 4
fxwrite "$FX/output/.chains/alpha.md" alpha ALPHA_OK '## Summary\n- shipped ukiyo-p/aeon#118\n\nALPHA_OK\n'
out=$(fxgate)
printf '%s' "$out" | grep -q '^gate: alpha ok - log + chain' \
  && pass "a repo evidenced only by its short form satisfies the claim" \
  || bad "abbreviation rejected: $out"
fxwrite "$FX/output/.chains/alpha.md" alpha ALPHA_OK '## Summary\n- shipped ukiyo-p/ukiyo#120\n\nALPHA_OK\n'
fxlog 'ALPHA_OK\n- ukiyo-p/ukiyo#120 shipped\n' alpha 5

# The notify message may be shorter than the log, never wider.
fxwrite "$FX/output/.chains/alpha.notify.md" alpha ALPHA_OK 'alpha: done\n\nALPHA_OK\n'
out=$(fxgate)
printf '%s' "$out" | grep -q '^gate: alpha ok - log + chain + notify' \
  && pass "a shortened notify message is not a disagreement" || bad "short notify failed: $out"
fxwrite "$FX/output/.chains/alpha.notify.md" alpha ALPHA_OK 'alpha: also ukiyo-p/other#9\n\nALPHA_OK\n'
out=$(fxgate)
printf '%s' "$out" | grep -q 'notify names ukiyo-p/other' \
  && pass "gate fails when the notify message claims a repo the log does not" \
  || bad "notify overstatement missed: $out"

# A different status token in the message the operator read is the loudest
# disagreement there is, so it fails on its own.
fxwrite "$FX/output/.chains/alpha.notify.md" alpha ALPHA_SKIP 'alpha: ukiyo-p/ukiyo#120 shipped\n\nALPHA_SKIP\n'
out=$(fxgate)
printf '%s' "$out" | grep -q 'status token log=ALPHA_OK notify=ALPHA_SKIP' \
  && pass "gate fails when the notify message reports a different outcome" \
  || bad "status disagreement missed: $out"
fxwrite "$FX/output/.chains/alpha.notify.md" alpha ALPHA_OK 'alpha: ukiyo-p/ukiyo#120 shipped\n\nALPHA_OK\n'

# Skip lines the log never recorded.
fxwrite "$FX/output/.chains/alpha.md" alpha ALPHA_OK 'ALPHA_SKIP: ukiyo-p/other - blocked\nALPHA_OK\n'
out=$(fxgate)
printf '%s' "$out" | grep -q 'skip lines log=0 chain=1' \
  && pass "gate fails when the chain reports a skip the log entry omits" \
  || bad "skip disagreement missed: $out"
fxwrite "$FX/output/.chains/alpha.md" alpha ALPHA_OK '## Summary\n- shipped ukiyo-p/ukiyo#120\n\nALPHA_OK\n'

# An entry with no run id was not written by the writer, so its shape is not the
# writer's to enforce - but it is named, so #90.6 can see what is left.
printf '\n### gamma\n- wrote a thing by hand\nGAMMA_OK\n' >>"$FX/memory/logs/2026-12-31.md"
printf 'GAMMA_OK\n- ukiyo-p/ukiyo#1\n' >"$FX/output/.chains/gamma.md"
sed -i -E 's/^skills:$/skills:\n  gamma: { enabled: true, schedule: "0 0 * * *", var: "" }/' "$FX/diel-cloud.yml"
out=$(fxgate)
printf '%s' "$out" | grep -q '^gate: gamma grandfathered' \
  && pass "gate grandfathers an entry the writer never produced" || bad "grandfather missed: $out"
printf '%s' "$out" | grep -q '^GATE_ENGAGED' \
  || bad "a grandfathered entry must not fail the gate: $out"

# A partial envelope - the writer ran, but a field went missing - is a real
# regression and must fail, not be excused as legacy. Its own tree, so stripping
# one field cannot disturb the cases above.
FX2="$TMP/gate-partial"
mkdir -p "$FX2/memory/logs" "$FX2/output/.chains"
cat >"$FX2/diel-cloud.yml" <<'CFG'
skills:
  delta: { enabled: true, schedule: "0 0 * * *", var: "" }
CFG
fxwrite "$FX2/output/.chains/delta.md" delta DELTA_OK 'DELTA_OK\n- ukiyo-p/ukiyo#2\n'
printf '%b' '### delta\n- time: 2026-12-31T09:00:00Z\n- run: 7\n- status: DELTA_OK\n- ukiyo-p/ukiyo#2\n' \
  >"$FX2/memory/logs/2026-12-31.md"
out=$(bash "$WRITER" gate --root "$FX2" 2>&1)
printf '%s' "$out" | grep -q "delta envelope log=missing '- mode:' required" ||
  printf '%s' "$out" | grep -q "delta envelope log=log missing '- mode:' required" \
  && pass "gate fails on a partial envelope the writer did produce" \
  || bad "partial envelope passed: $out"
printf '%s' "$out" | grep -q '^GATE_FAIL: delta' \
  && pass "a partial envelope is a failure, not a grandfathering" || bad "verdict wrong: $out"

exit $fail
