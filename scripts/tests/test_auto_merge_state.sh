#!/usr/bin/env bash
# auto-merge-state.sh confirms mergeStateStatus with gh pr view. The list and
# bulk queries are not consulted. UNKNOWN is retried once.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
SCRIPT="$ROOT/scripts/auto-merge-state.sh"
SKILL="$ROOT/skills/auto-merge/SKILL.md"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

fail() { echo "FAIL - $1" >&2; exit 1; }
pass() { echo "ok   - $1"; }

mkdir -p "$TMP/bin"
cat > "$TMP/bin/gh" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$TEST_ARGS"
printf '%s\n' "${NO_COLOR-}" > "$TEST_NO_COLOR"
if [ -n "${GH_FORCE_TTY:-}" ] || [ "${CLICOLOR_FORCE:-0}" != 0 ]; then
  printf '\033[32m'
fi
if [ "$1" != pr ] || [ "$2" != view ]; then
  echo "stub gh: unexpected command: $*" >&2
  exit 1
fi
count=0
[ -f "$TEST_COUNT" ] && count=$(cat "$TEST_COUNT")
count=$((count + 1))
printf '%s\n' "$count" > "$TEST_COUNT"
if [ -n "${TEST_VIEW_FAIL:-}" ]; then
  exit 1
fi
status=${TEST_STATUS:-CLEAN}
if [ "$count" -eq 1 ] && [ -n "${TEST_FIRST_STATUS:-}" ]; then
  status=$TEST_FIRST_STATUS
fi
if [ -n "${TEST_BAD_JSON:-}" ]; then
  printf 'not-json\n'
  exit 0
fi
printf '{"mergeStateStatus":"%s"}\n' "$status"
STUB
chmod +x "$TMP/bin/gh"

run_state() {
  local repo=$1 number=$2
  shift 2
  : > "$TMP/args"
  rm -f "$TMP/count"
  PATH="$TMP/bin:$PATH" \
    TEST_ARGS="$TMP/args" \
    TEST_COUNT="$TMP/count" \
    TEST_NO_COLOR="$TMP/no-color" \
    AUTO_MERGE_STATE_RETRY_SECONDS=0 \
    GH_FORCE_TTY=1 \
    CLICOLOR_FORCE=1 \
    "$@" \
    bash "$SCRIPT" "$repo" "$number"
}

expect() {
  local want_out=$1 want_rc=$2 label=$3
  shift 3
  local out rc=0
  out=$(run_state ukiyo-p/ukiyo 79 "$@") || rc=$?
  [ "$out" = "$want_out" ] && [ "$rc" -eq "$want_rc" ] ||
    fail "$label: out='$out' rc=$rc, want '$want_out' rc=$want_rc"
  grep -Fq 'pr view 79 -R ukiyo-p/ukiyo --json mergeStateStatus' "$TMP/args" ||
    fail "$label: did not call gh pr view"
  if grep -Fq 'pr list' "$TMP/args"; then
    fail "$label: consulted gh pr list"
  fi
  [ "$(cat "$TMP/no-color")" = 1 ] || fail "$label: gh call did not set NO_COLOR=1"
  pass "$label"
}

expect CLEAN 0 'CLEAN passes the gate' env TEST_STATUS=CLEAN
expect BLOCKED 1 'BLOCKED fails the gate' env TEST_STATUS=BLOCKED
expect BEHIND 1 'BEHIND fails the gate' env TEST_STATUS=BEHIND
expect CLEAN 0 'UNKNOWN then CLEAN passes after one retry' env TEST_FIRST_STATUS=UNKNOWN TEST_STATUS=CLEAN
[ "$(cat "$TMP/count")" = 2 ] || fail 'UNKNOWN retry did not re-query once'
pass 'UNKNOWN retry calls gh pr view twice'

expect UNKNOWN 2 'persistent UNKNOWN is unavailable' env TEST_STATUS=UNKNOWN
expect '' 2 'gh failure is unavailable' env TEST_VIEW_FAIL=1
expect '' 2 'unreadable JSON is unavailable' env TEST_BAD_JSON=1
expect '' 2 'unexpected status is unavailable' env TEST_STATUS=WEIRD

rc=0
bash "$SCRIPT" ukiyo-p/ukiyo >/dev/null 2>&1 || rc=$?
[ "$rc" -eq 2 ] || fail "missing number should exit 2, got $rc"
rc=0
bash "$SCRIPT" 'ukiyo-p/ukiyo;rm' 79 >/dev/null 2>&1 || rc=$?
[ "$rc" -eq 2 ] || fail "bad repo should exit 2, got $rc"
rc=0
bash "$SCRIPT" ukiyo-p/ukiyo 0 >/dev/null 2>&1 || rc=$?
[ "$rc" -eq 2 ] || fail "number 0 should exit 2, got $rc"
pass 'bad arguments exit 2'

grep -Fq './scripts/auto-merge-state.sh' "$SKILL" ||
  fail 'auto-merge skill does not call scripts/auto-merge-state.sh'
grep -Fq 'SKIP:mergeStateStatus=' "$SKILL" ||
  fail 'auto-merge skill does not document SKIP:mergeStateStatus='
if grep -Fq 'mergeStateStatus,reviewDecision' "$SKILL"; then
  fail 'auto-merge skill still asks gh pr list for mergeStateStatus'
fi
if grep -Fq 'If a PR returns `UNKNOWN`' "$SKILL"; then
  fail 'auto-merge skill still gates on the list mergeStateStatus'
fi
pass 'auto-merge skill gates on the per-PR helper'

grep -Fq 'at least one PR was confirmed `QUEUED`' "$SKILL" ||
  fail 'auto-merge skill does not notify on a confirmed QUEUED outcome'
grep -Fq 'still open, waiting to merge into the base branch' "$SKILL" ||
  fail 'auto-merge skill does not say a queued PR is still waiting to merge'
if grep -Fq 'No merges and no cap hits' "$SKILL"; then
  fail 'auto-merge skill still stays silent after queueing a PR'
fi
pass 'auto-merge skill notifies on QUEUED'
