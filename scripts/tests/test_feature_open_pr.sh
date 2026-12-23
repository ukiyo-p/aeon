#!/usr/bin/env bash
# feature-open-pr.sh decides, from the GitHub API alone, whether a feature run
# would duplicate work already in review and whether a PR closes a real issue.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
CHECK="$ROOT/scripts/feature-open-pr.sh"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$TMP/bin"
cat > "$TMP/bin/gh" <<'STUB'
#!/usr/bin/env bash
if [ "$1" = api ] && [ "$2" = user ]; then
  if [ -n "${TEST_USER_403:-}" ]; then
    # What a 403 really looks like: the API error body on stdout, exit 1.
    printf '%s' '{"message":"Resource not accessible by integration","status":"403"}'
    exit 1
  fi
  [ -n "${TEST_USER:-}" ] || exit 1
  printf '%s\n' "$TEST_USER"
  exit 0
fi
if [ "$1" = auth ] && [ "$2" = status ]; then
  [ -n "${TEST_AUTH_STATUS:-}" ] || exit 1
  printf '%s\n' "$TEST_AUTH_STATUS" >&2
  exit 0
fi
if [ "$1" = pr ] && [ "$2" = list ]; then
  [ -n "${TEST_PR_LIST_FAIL:-}" ] && exit 1
  printf '%s\n' "$*" > "$TEST_ARGS"
  printf '%s\n' "${TEST_PRS:-[]}"
  exit 0
fi
if [ "$1" = api ] && [ "$2" = -i ]; then
  case "$3" in
  repos/acme/demo/branches/*)
    printf 'HTTP/2.0 %s\r\n\r\n{}\n' "${TEST_BRANCH_CODE:-404}"
    [ "${TEST_BRANCH_CODE:-404}" = 200 ] || exit 1
    exit 0 ;;
  repos/acme/demo/issues/*)
    issue_json=${TEST_ISSUE:-}
    [ -n "$issue_json" ] || issue_json='{"state":"open"}'
    printf 'HTTP/2.0 %s\r\ncontent-type: application/json\r\n\r\n%s\n' "${TEST_ISSUE_CODE:-200}" "$issue_json"
    [ "${TEST_ISSUE_CODE:-200}" = 200 ] || exit 1
    exit 0 ;;
  esac
fi
exit 1
STUB
chmod +x "$TMP/bin/gh"
export PATH="$TMP/bin:$PATH"
export TEST_ARGS="$TMP/pr-list-args"

fail() { echo "FAIL: $*" >&2; exit 1; }
expect() { # expect <exit-code> <cmd...>
  local want=$1; shift
  set +e; out=$("$@" 2>/dev/null); got=$?; set -e
  [ "$got" = "$want" ] || fail "$* exited $got, want $want (out: $out)"
}

PRS='[{"number":7,"url":"https://github.com/acme/demo/pull/7","title":"feat: dark mode","body":"## Why\nCloses #42","headRefName":"feat/dark-mode"}]'

# an open PR already claims the issue: covered, prints the PR
TEST_PRS="$PRS" expect 0 bash "$CHECK" covered acme/demo feat/other-name 42
[ "$out" = https://github.com/acme/demo/pull/7 ] || fail "covered printed $out"
# same head branch, no issue: covered
TEST_PRS="$PRS" expect 0 bash "$CHECK" covered acme/demo feat/dark-mode
# #42 must not match #420
TEST_PRS="$(printf '%s' "$PRS" | sed 's/#42/#420/')" expect 1 bash "$CHECK" covered acme/demo feat/new 42
# every keyword GitHub closes an issue with is a claim, in either case
for claim in 'Closes #42' 'closes #42' 'Close #42' 'Closed #42' 'Fix #42' 'fixes #42' 'Fixed #42' 'Resolve #42' 'resolves #42' 'resolved #42' 'Closes: #42'; do
  TEST_PRS="$(printf '%s' "$PRS" | sed "s/Closes #42/$claim/")" expect 0 bash "$CHECK" covered acme/demo feat/new 42
done
# GitHub also reads the qualified form "Closes owner/repo#42" as a claim, but only
# on the repo being covered (repo names are case-insensitive)
for claim in 'Closes acme/demo#42' 'fixes ACME/Demo#42' 'Resolves: acme/demo#42'; do
  TEST_PRS="$(printf '%s' "$PRS" | sed "s|Closes #42|$claim|")" expect 0 bash "$CHECK" covered acme/demo feat/new 42
done
# ... a qualified claim on another repo, or on a longer number, is not ours
for claim in 'Closes other/demo#42' 'Closes acme/demo#420' 'Closes xacme/demo#42' 'Closes acme/demox#42'; do
  TEST_PRS="$(printf '%s' "$PRS" | sed "s|Closes #42|$claim|")" expect 1 bash "$CHECK" covered acme/demo feat/new 42
done
# naming an issue is not claiming it: a PR that needs #42, or that leaves part
# of it to a follow-up, must not stop a run from building #42
MENTIONS='[{"number":8,"url":"https://github.com/acme/demo/pull/8","title":"feat: simulated backend","body":"Blocked by #42, next is #43.\n\nRelates to #42 - see below.","headRefName":"feat/simulated"}]'
TEST_PRS="$MENTIONS" expect 1 bash "$CHECK" covered acme/demo feat/new 42
# and a keyword ending one line must not claim a "#N" heading on the next
HEADING='[{"number":11,"url":"https://github.com/acme/demo/pull/11","title":"test: faults","body":"## What this does not close\n\n#42 asks for more.","headRefName":"test/faults"}]'
TEST_PRS="$HEADING" expect 1 bash "$CHECK" covered acme/demo feat/new 42
# a prefix matches yesterday's dated branch, and never probes the remote
REV='[{"number":9,"url":"https://github.com/acme/demo/pull/9","title":"chore: bump node","body":"","headRefName":"chore/revive-2026-09-30"}]'
TEST_PRS="$REV" expect 0 bash "$CHECK" covered acme/demo 'chore/revive-*'
TEST_BRANCH_CODE=502 expect 1 bash "$CHECK" covered acme/demo 'chore/revive-*'
# nothing open and no remote branch: not covered
expect 1 bash "$CHECK" covered acme/demo feat/new 43
# branch already pushed but no PR (a run died between push and PR): covered
TEST_BRANCH_CODE=200 expect 0 bash "$CHECK" covered acme/demo feat/new
# GitHub unreadable: exit 2, the skill skips instead of opening blind
TEST_PR_LIST_FAIL=1 expect 2 bash "$CHECK" covered acme/demo feat/new 43
TEST_BRANCH_CODE=502 expect 2 bash "$CHECK" covered acme/demo feat/new
# the PR list is scoped to the token's own login, never "@me" (which needs /user)
TEST_USER=diel-cloud-bot expect 1 bash "$CHECK" covered acme/demo feat/new
grep -q -- '--author diel-cloud-bot ' "$TEST_ARGS" || fail "author not the resolved login: $(cat "$TEST_ARGS")"
# a token that cannot read /user (Actions GITHUB_TOKEN) falls back to the Actions bot
# instead of failing the list and skipping every run
expect 1 bash "$CHECK" covered acme/demo feat/new
grep -q -- '--author github-actions\[bot\] ' "$TEST_ARGS" || fail "no bot fallback: $(cat "$TEST_ARGS")"
if grep -q '@me' "$TEST_ARGS"; then fail "still passes @me"; fi
# A GitHub App installation token cannot read /user either, and the 403 body
# arrives on stdout: the actor has to come from `gh auth status`, not from that
# body, or the author filter matches no PR and the gate answers "not covered"
# to everything.
APP_STATUS='github.com
  ✓ Logged in to github.com account ukiyo-runner-bot[bot] (GH_TOKEN)
  - Active account: true
  - Git operations protocol: https'
TEST_USER_403=1 TEST_AUTH_STATUS="$APP_STATUS" expect 1 bash "$CHECK" covered acme/demo feat/new
grep -q -- '--author ukiyo-runner-bot\[bot\] ' "$TEST_ARGS" || fail "app bot not resolved: $(cat "$TEST_ARGS")"
# resolved, an App run sees its own open PRs and the gate can skip a duplicate
TEST_USER_403=1 TEST_AUTH_STATUS="$APP_STATUS" TEST_PRS="$PRS" expect 0 bash "$CHECK" covered acme/demo feat/dark-mode 42
[ "$out" = https://github.com/acme/demo/pull/7 ] || fail "app-mode list missed its own PR: $out"
# the login it settled on is reported, so a blind gate is visible in a run log
TEST_USER_403=1 TEST_AUTH_STATUS="$APP_STATUS" bash "$CHECK" covered acme/demo feat/new 2>"$TMP/actor.log" >/dev/null || true
grep -q 'as ukiyo-runner-bot\[bot\]' "$TMP/actor.log" || fail "actor not reported: $(cat "$TMP/actor.log")"
# several accounts logged in: the active one acts, not the first one listed
TWO_ACCOUNTS='github.com
  ✓ Logged in to github.com account someone-else (GH_TOKEN)
  - Active account: false
  ✓ Logged in to github.com account aeon-app[bot] (GH_TOKEN)
  - Active account: true'
TEST_USER_403=1 TEST_AUTH_STATUS="$TWO_ACCOUNTS" expect 1 bash "$CHECK" covered acme/demo feat/new
grep -q -- '--author aeon-app\[bot\] ' "$TEST_ARGS" || fail "not the active account: $(cat "$TEST_ARGS")"
# a gh that does not mark an active account still names the one logged in
TEST_USER_403=1 TEST_AUTH_STATUS='github.com
  ✓ Logged in to github.com account plain-bot[bot] (GH_TOKEN)' expect 1 bash "$CHECK" covered acme/demo feat/new
grep -q -- '--author plain-bot\[bot\] ' "$TEST_ARGS" || fail "single account not resolved: $(cat "$TEST_ARGS")"
# /user readable still wins: it is the authoritative answer
TEST_USER=aeon-bot TEST_AUTH_STATUS="$APP_STATUS" expect 1 bash "$CHECK" covered acme/demo feat/new
grep -q -- '--author aeon-bot ' "$TEST_ARGS" || fail "auth status overrode /user: $(cat "$TEST_ARGS")"
# bad input is refused
expect 2 bash "$CHECK" covered 'acme/demo;rm' feat/new
expect 2 bash "$CHECK" covered acme/demo feat/new 4a

# issue-open
expect 0 bash "$CHECK" issue-open acme/demo 42
TEST_ISSUE='{"state":"closed"}' expect 1 bash "$CHECK" issue-open acme/demo 42
[ "$out" = closed ] || fail "closed issue printed $out"
TEST_ISSUE='{"state":"open","pull_request":{"url":"x"}}' expect 1 bash "$CHECK" issue-open acme/demo 42
[ "$out" = pull-request ] || fail "pull request printed $out"
TEST_ISSUE_CODE=404 expect 1 bash "$CHECK" issue-open acme/demo 42
[ "$out" = missing ] || fail "missing issue printed $out"
TEST_ISSUE_CODE=500 expect 2 bash "$CHECK" issue-open acme/demo 42

echo "feature-open-pr: ok"
