#!/usr/bin/env bash
# pr-review-resolve.sh closes trusted [CRITICAL]/[ISSUE] threads only when the
# current-head receipt shows the finding is no longer blocking.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
SCRIPT="$ROOT/scripts/pr-review-resolve.sh"
SKILL="$ROOT/skills/pr-review/SKILL.md"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

SHA=0123456789abcdef0123456789abcdef01234567
TARGET=acme/demo#42

fail() { echo "FAIL - $1" >&2; exit 1; }
pass() { echo "ok   - $1"; }

mkdir -p "$TMP/bin"
cat > "$TMP/bin/gh" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$TEST_LOG"
if [ -n "${GH_FORCE_TTY:-}" ] || [ "${CLICOLOR_FORCE:-0}" != 0 ]; then
  echo "stub gh: color was not cleared" >&2
  exit 1
fi
if [ "$1" = api ] && [ "$2" = --paginate ]; then
  cat "$TEST_REVIEWS"
  exit 0
fi
if [ "$1" = api ] && [[ "$2" == repos/*/pulls/* ]] && [[ "$*" == *"--jq .head.sha"* ]]; then
  printf '%s\n' "${TEST_HEAD:-$TEST_SHA}"
  exit 0
fi
if [ "$1" = api ] && [ "$2" = graphql ]; then
  query=''
  id=''
  shift 2
  while [ $# -gt 0 ]; do
    case "$1" in
      -f)
        case "$2" in
          query=*) query=${2#query=} ;;
          id=*) id=${2#id=} ;;
        esac
        shift 2
        ;;
      -F) shift 2 ;;
      *) shift ;;
    esac
  done
  if [[ "$query" == *resolveReviewThread* ]]; then
    printf '%s\n' "$id" >> "$TEST_RESOLVED"
    printf '{"data":{"resolveReviewThread":{"thread":{"isResolved":true}}}}\n'
    exit 0
  fi
  cat "$TEST_THREADS"
  exit 0
fi
echo "stub gh: unexpected command: $*" >&2
exit 1
STUB
chmod +x "$TMP/bin/gh"

receipt() {
  local verdict=$1 critical=$2 issues=$3 body=$4
  jq -cn --arg body "$body" --arg sha "$SHA" --arg verdict "$verdict" \
    --argjson critical "$critical" --argjson issues "$issues" \
    '[{user:{login:"ukiyo-runner-bot[bot]"},submitted_at:"2026-12-29T18:00:00Z",body:($body + "\n<!-- aeon-review:{\"schema\":1,\"target\":\"acme/demo#42\",\"sha\":\"" + $sha + "\",\"verdict\":\"" + $verdict + "\",\"critical\":" + ($critical|tostring) + ",\"issues\":" + ($issues|tostring) + "} -->")}]'
}

thread_page() {
  jq -cn --argjson nodes "$1" \
    '{data:{repository:{pullRequest:{reviewThreads:{pageInfo:{hasNextPage:false,endCursor:null},nodes:$nodes}}}}}'
}

run_resolve() {
  : > "$TMP/log"
  : > "$TMP/resolved"
  PATH="$TMP/bin:$PATH" \
    TEST_LOG="$TMP/log" \
    TEST_RESOLVED="$TMP/resolved" \
    TEST_REVIEWS="$TMP/reviews.json" \
    TEST_THREADS="$TMP/threads.json" \
    TEST_SHA="$SHA" \
    TEST_HEAD="${TEST_HEAD:-$SHA}" \
    GH_FORCE_TTY=1 \
    CLICOLOR_FORCE=1 \
    bash "$SCRIPT" "$TARGET" "$SHA"
}

# --- approve-ready closes the old trusted finding and leaves a human thread ---
receipt approve-ready 0 0 '**Verdict**: approve-ready - no blockers.' > "$TMP/reviews.json"
thread_page '[
  {"id":"THREAD_FIXED","isResolved":false,"isOutdated":true,"path":"src/lib.rs","comments":{"nodes":[{"author":{"login":"ukiyo-runner-bot"},"body":"[ISSUE] old bug"}]}},
  {"id":"THREAD_HUMAN","isResolved":false,"isOutdated":true,"path":"src/lib.rs","comments":{"nodes":[{"author":{"login":"macmiranda"},"body":"[ISSUE] human note"}]}},
  {"id":"THREAD_DONE","isResolved":true,"isOutdated":true,"path":"src/lib.rs","comments":{"nodes":[{"author":{"login":"ukiyo-runner-bot[bot]"},"body":"[ISSUE] already closed"}]}}
]' > "$TMP/threads.json"
out=$(run_resolve) || fail "approve-ready resolve exited $?"
grep -Fxq 'resolved 1' <<< "$out" || fail "approve-ready count: $out"
grep -Fq 'resolved THREAD_FIXED src/lib.rs' <<< "$out" || fail "approve-ready did not name the fixed thread"
[ "$(cat "$TMP/resolved")" = THREAD_FIXED ] || fail "approve-ready resolved the wrong threads: $(cat "$TMP/resolved")"
pass 'approve-ready resolves the trusted finding and leaves other threads'

# --- discussion-needed keeps a path the current review still cites ---
receipt discussion-needed 0 1 $'**Verdict**: discussion-needed\n- [ISSUE] src/lib.rs:12 — still broken.' > "$TMP/reviews.json"
thread_page '[
  {"id":"THREAD_OPEN","isResolved":false,"isOutdated":true,"path":"src/lib.rs","comments":{"nodes":[{"author":{"login":"ukiyo-runner-bot[bot]"},"body":"[ISSUE] still broken"}]}},
  {"id":"THREAD_GONE","isResolved":false,"isOutdated":true,"path":"src/old.rs","comments":{"nodes":[{"author":{"login":"github-actions[bot]"},"body":"[CRITICAL] fixed elsewhere"}]}}
]' > "$TMP/threads.json"
out=$(run_resolve) || fail "partial resolve exited $?"
grep -Fxq 'resolved 1' <<< "$out" || fail "partial count: $out"
[ "$(cat "$TMP/resolved")" = THREAD_GONE ] || fail "partial resolve touched the still-cited path: $(cat "$TMP/resolved")"
pass 'a remaining finding keeps its path open and closes an outdated finding elsewhere'

# --- a current thread on a cited path stays open even when outdated is false ---
receipt discussion-needed 0 1 $'**Verdict**: discussion-needed\n- [ISSUE] src/lib.rs:12 — still broken.' > "$TMP/reviews.json"
thread_page '[
  {"id":"THREAD_CURRENT","isResolved":false,"isOutdated":false,"path":"src/lib.rs","comments":{"nodes":[{"author":{"login":"ukiyo-runner-bot[bot]"},"body":"[ISSUE] still broken"}]}}
]' > "$TMP/threads.json"
out=$(run_resolve) || fail "current-thread resolve exited $?"
grep -Fxq 'resolved 0' <<< "$out" || fail "current thread was resolved: $out"
[ ! -s "$TMP/resolved" ] || fail "current thread mutation ran"
pass 'a current finding stays unresolved'

# --- no receipt at this head resolves nothing ---
printf '[]\n' > "$TMP/reviews.json"
thread_page '[]' > "$TMP/threads.json"
rc=0
out=$(run_resolve) || rc=$?
[ "$rc" -eq 1 ] && [ "$out" = 'skip:no-current-receipt' ] || fail "missing receipt: out='$out' rc=$rc"
[ ! -s "$TMP/resolved" ] || fail "missing receipt still resolved a thread"
pass 'no current-head receipt resolves nothing'

# --- head mismatch fails closed ---
receipt approve-ready 0 0 '**Verdict**: approve-ready - no blockers.' > "$TMP/reviews.json"
rc=0
TEST_HEAD=ffffffffffffffffffffffffffffffffffffffff run_resolve >/dev/null || rc=$?
[ "$rc" -eq 2 ] || fail "head mismatch should exit 2, got $rc"
pass 'head mismatch fails closed'

grep -Fq './scripts/pr-review-resolve.sh' "$SKILL" ||
  fail 'pr-review skill does not call scripts/pr-review-resolve.sh'
grep -Fq 'skip:dup-SHA' "$SKILL" ||
  fail 'pr-review skill dropped the dup-SHA skip'
pass 'pr-review skill resolves threads after the current head is reviewed'
