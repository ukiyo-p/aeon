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
printf 'pr-review: ukiyo-p/ukiyo - 2 reviewed\nPR_REVIEW_OK\n' >"$NOTIFY"
printf 'PR_REVIEW_OK\n- ukiyo-p/ukiyo #107 issue\n- ukiyo-p/aeon #42 clean\n' >"$CHAIN"
bash "$WRITER" verify --skill pr-review --log "$LOG" --chain "$CHAIN" --notify "$NOTIFY" \
  >/dev/null 2>&1 && pass "verify passes when the records agree" \
  || bad "verify rejected agreeing records"

printf 'FEATURE_OK\n- reviewed ukiyo-p/ukiyo\n' >"$CHAIN"
out=$(bash "$WRITER" verify --skill pr-review --log "$LOG" --chain "$CHAIN" 2>&1)
printf '%s' "$out" | grep -q 'status token' \
  && pass "verify fails when the chain output names a different status" \
  || bad "status disagreement missed: $out"

printf 'PR_REVIEW_SKIP: ukiyo-p/ukiyo - checks failing\nPR_REVIEW_SKIP: ukiyo-p/aeon - stale\nPR_REVIEW_OK\n- ukiyo-p/ukiyo\n- ukiyo-p/aeon\n' >"$CHAIN"
out=$(bash "$WRITER" verify --skill pr-review --log "$LOG" --chain "$CHAIN" 2>&1)
printf '%s' "$out" | grep -q 'skip lines' \
  && pass "verify fails when the chain skipped work the log does not record" \
  || bad "skip disagreement missed: $out"

printf 'PR_REVIEW_OK\n- ukiyo-p/ukiyo #107 reviewed\n- ukiyo-p/aeon #42 reviewed\n' >"$CHAIN"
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
printf 'NEW_STATUS\n- ukiyo-p/ukiyo #107 issue\n- ukiyo-p/aeon #42 clean\n' >"$TMP/multi-chain.md"
out=$(bash "$WRITER" verify --skill pr-review --log "$MULTI_LOG" --chain "$TMP/multi-chain.md" 2>&1)
[ $? -eq 0 ] && pass "verify checks the latest entry when a day has multiple runs" \
  || bad "verify used an earlier entry: $out"

printf 'OLD_STATUS\n' >"$TMP/multi-chain-old.md"
out=$(bash "$WRITER" verify --skill pr-review --log "$MULTI_LOG" --chain "$TMP/multi-chain-old.md" 2>&1)
printf '%s' "$out" | grep -q 'status token log=NEW_STATUS chain=OLD_STATUS' \
  && pass "verify rejects a chain matching only an older entry" \
  || bad "stale-entry disagreement missed: $out"

printf 'NEW_STATUS\n' >"$TMP/multi-chain-bare.md"
out=$(bash "$WRITER" verify --skill pr-review --log "$MULTI_LOG" --chain "$TMP/multi-chain-bare.md" 2>&1)
[ $? -eq 0 ] && pass "verify agrees when the latest entry has no targets to count" \
  || bad "verify failed on target-free records: $out"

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
  [ -n "${2:-}" ] && printf '%s' "$2" >"$pending/.pending-heartbeat.md"
  local result="$dir/skill-result.txt"
  if [ -n "${1:-}" ]; then printf '%s' "$1" >"$result"; else result="/nonexistent-$RANDOM"; fi
  sed "s|\${{ steps.skill.outputs.name }}|heartbeat|g; s|/tmp/skill-result.txt|$result|g" "$TMP/capture.sh" >"$dir/capture.sh"
  (
    cd "$dir" || exit 1
    DIELCLOUD_PENDING_DIR="$pending" bash capture.sh
  ) >"$dir/stdout" 2>&1
  printf '%s' "$(cat "$dir/output/.chains/heartbeat.md" 2>/dev/null)"
  printf '|%s' "$(cat "$dir/output/.chains/heartbeat.notify.md" 2>/dev/null)"
}

out=$(run_capture '## Summary
- 2 repos swept' '**Priority brief**
watched 2 repos')
[ "$out" = '## Summary
- 2 repos swept|**Priority brief**
watched 2 repos' ] \
  && pass "a notifying run keeps its result in the chain artifact" \
  || bad "chain artifact was replaced by the notify payload: $out"

out=$(run_capture '' 'only a message was sent')
[ "$out" = 'only a message was sent|only a message was sent' ] \
  && pass "a run with no result still yields its message as the chain artifact" \
  || bad "no-result capture wrong: $out"

out=$(run_capture '## Summary
- 2 repos swept' '')
[ "$out" = '## Summary
- 2 repos swept|' ] \
  && pass "a quiet run writes no notify copy" \
  || bad "quiet run wrote a notify copy: $out"

# --- the committed records of the core skills -----------------------------

# Requirement 6 over real data: every core skill whose log entry already carries
# an envelope must agree with the chain artifact committed for it. Skills that
# have not been run through the writer yet are reported, not failed, so this
# gate turns on per skill as they adopt it.
checked=0
for chain in "$ROOT"/output/.chains/*.md; do
  [ -e "$chain" ] || continue
  name="$(basename "$chain" .md)"
  [ "$name" = ".gitkeep" ] && continue
  latest=""
  for day in $(ls "$ROOT/memory/logs" 2>/dev/null | sort -r | head -4); do
    candidate="$ROOT/memory/logs/$day"
    if grep -q "^### ${name}\$" "$candidate" 2>/dev/null; then
      latest="$candidate"
      break
    fi
  done
  [ -n "$latest" ] || continue
  if grep -A1 "^### ${name}\$" "$latest" | grep -q '^- time:'; then
    bash "$WRITER" verify --skill "$name" --log "$latest" --chain "$chain" >/dev/null 2>&1 \
      && { pass "committed records agree for $name"; checked=$((checked + 1)); } \
      || bad "committed records disagree for $name"
  fi
done
[ "$checked" -eq 0 ] && echo "note - no core skill has an enveloped log entry yet; the gate is armed, not engaged"

exit $fail
