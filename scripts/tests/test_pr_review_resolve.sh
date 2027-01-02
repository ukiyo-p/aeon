#!/usr/bin/env bash
# pr-review-resolve.sh closes trusted [CRITICAL]/[ISSUE] threads only when
# pr-review has decided this head and its findings no longer stand.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
SCRIPT="$ROOT/scripts/pr-review-resolve.sh"
SKILL="$ROOT/skills/pr-review/SKILL.md"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

SHA=0123456789abcdef0123456789abcdef01234567
NEXT=ffffffffffffffffffffffffffffffffffffffff
TARGET=acme/demo#42
HEAD=''
OLD_HEAD=''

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
if [ "$1" = api ] && [ "$2" = --paginate ] && [[ "$3" == */comments ]]; then
  cat "$TEST_COMMENTS" || exit 1
  exit 0
fi
if [ "$1" = api ] && [ "$2" = --paginate ]; then
  cat "$TEST_REVIEWS" || exit 1
  exit 0
fi
if [ "$1" = api ] && [[ "$2" == repos/*/issues/*/labels* ]]; then
  [ -n "${TEST_LABELS_FAIL:-}" ] && exit 1
  printf '%s\n' "$TEST_LABELS"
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

# The review body is the source of the verdict and of the cited paths.
reviews() { # body [state]
  jq -cn --arg body "$1" --arg sha "$SHA" --arg state "${2:-APPROVED}" \
    '[{user:{login:"ukiyo-runner-bot[bot]"},state:$state,submitted_at:"2026-12-29T18:00:00Z",commit_id:$sha,body:$body}]' \
    > "$TMP/reviews.json"
}

thread_page() {
  jq -cn --argjson nodes "$1" \
    '{data:{repository:{pullRequest:{reviewThreads:{pageInfo:{hasNextPage:false,endCursor:null},nodes:$nodes}}}}}' \
    > "$TMP/threads.json"
}

run_resolve() {
  : > "$TMP/log"
  : > "$TMP/resolved"
  PATH="$TMP/bin:$PATH" \
    TEST_LOG="$TMP/log" \
    TEST_RESOLVED="$TMP/resolved" \
    TEST_REVIEWS="$TMP/reviews.json" \
    TEST_THREADS="$TMP/threads.json" \
    TEST_COMMENTS="$TMP/comments.json" \
    TEST_LABELS="$TEST_LABELS" \
    TEST_SHA="$SHA" \
    TEST_HEAD="${TEST_HEAD:-$SHA}" \
    GH_FORCE_TTY=1 \
    CLICOLOR_FORCE=1 \
    bash "$SCRIPT" "$TARGET" "$SHA"
}

THREADS='[
  {"id":"THREAD_FIXED","isResolved":false,"isOutdated":true,"path":"src/lib.rs","comments":{"nodes":[{"author":{"login":"ukiyo-runner-bot"},"body":"[ISSUE] old bug"}]}},
  {"id":"THREAD_HUMAN","isResolved":false,"isOutdated":true,"path":"src/lib.rs","comments":{"nodes":[{"author":{"login":"macmiranda"},"body":"[ISSUE] human note"}]}},
  {"id":"THREAD_DONE","isResolved":true,"isOutdated":true,"path":"src/lib.rs","comments":{"nodes":[{"author":{"login":"ukiyo-runner-bot[bot]"},"body":"[ISSUE] already closed"}]}}
]'

# --- an approval bound to this head closes the old finding -------------------
reviews '**Verdict**: approve-ready - no blockers.'
thread_page "$THREADS"
out=$(TEST_LABELS="$HEAD" run_resolve) || fail "approve-ready resolve exited $?"
grep -Fxq 'resolved 1' <<<"$out" || fail "approve-ready count: $out"
grep -Fq 'resolved THREAD_FIXED src/lib.rs' <<<"$out" || fail "approve-ready did not name the fixed thread"
[ "$(cat "$TMP/resolved")" = THREAD_FIXED ] || fail "approve-ready resolved the wrong threads: $(cat "$TMP/resolved")"
pass 'an approval resolves the trusted finding and leaves other threads'

# --- a still-cited path keeps its thread open --------------------------------
reviews $'**Verdict**: discussion-needed\n- [ISSUE] src/lib.rs:12 - still broken.'
thread_page '[
  {"id":"THREAD_OPEN","isResolved":false,"isOutdated":true,"path":"src/lib.rs","comments":{"nodes":[{"author":{"login":"ukiyo-runner-bot[bot]"},"body":"[ISSUE] still broken"}]}},
  {"id":"THREAD_GONE","isResolved":false,"isOutdated":true,"path":"src/old.rs","comments":{"nodes":[{"author":{"login":"github-actions[bot]"},"body":"[CRITICAL] fixed elsewhere"}]}}
]'
out=$(TEST_LABELS="$HEAD" run_resolve) || fail "partial resolve exited $?"
grep -Fxq 'resolved 1' <<<"$out" || fail "partial count: $out"
[ "$(cat "$TMP/resolved")" = THREAD_GONE ] || fail "partial resolve touched the still-cited path: $(cat "$TMP/resolved")"
pass 'a finding the current review still cites keeps its path open'

# --- a blocked verdict resolves nothing that the review still stands on ------
reviews $'**Verdict**: blocked\n- [CRITICAL] src/auth.ts:7 - requests bypass authorization.'
thread_page '[
  {"id":"THREAD_BLOCK","isResolved":false,"isOutdated":false,"path":"src/auth.ts","comments":{"nodes":[{"author":{"login":"ukiyo-runner-bot[bot]"},"body":"[CRITICAL] still bypassing"}]}}
]'
out=$(TEST_LABELS="$HEAD" run_resolve) || fail "blocked resolve exited $?"
grep -Fxq 'resolved 0' <<<"$out" || fail "a blocked head resolved something: $out"
[ ! -s "$TMP/resolved" ] || fail 'the blocked head ran a resolve mutation'
pass 'a blocked head leaves its findings open'

# --- a current thread on a cited path stays open even when outdated ---------
reviews $'**Verdict**: discussion-needed\n- [ISSUE] src/lib.rs:12 - still broken.'
thread_page '[
  {"id":"THREAD_CURRENT","isResolved":false,"isOutdated":false,"path":"src/lib.rs","comments":{"nodes":[{"author":{"login":"ukiyo-runner-bot[bot]"},"body":"[ISSUE] still broken"}]}}
]'
out=$(TEST_LABELS="$HEAD" run_resolve) || fail "current-thread resolve exited $?"
grep -Fxq 'resolved 0' <<<"$out" || fail "current thread was resolved: $out"
[ ! -s "$TMP/resolved" ] || fail 'current thread mutation ran'
pass 'a current finding stays unresolved'

# --- no review of this head resolves nothing ---------------------------------
echo '[]' > "$TMP/reviews.json"
thread_page "$THREADS"
rc=0
out=$(TEST_LABELS='' run_resolve) || rc=$?
[ "$rc" -eq 1 ] && [ "$out" = 'skip:no-current-decision' ] || fail "unreviewed head: out='$out' rc=$rc"
[ ! -s "$TMP/resolved" ] || fail 'an unreviewed head still resolved a thread'
pass 'an unreviewed head resolves nothing'
reviews '**Verdict**: approve-ready - no blockers.'

# --- someone else's change request is not this run's to clear ----------------
jq --arg sha "$SHA" '. + [{user:{login:"macmiranda"},state:"CHANGES_REQUESTED",submitted_at:"2026-12-29T19:00:00Z",commit_id:$sha,body:"no"}]' \
  "$TMP/reviews.json" > "$TMP/reviews.next" && mv "$TMP/reviews.next" "$TMP/reviews.json"
rc=0
out=$(TEST_LABELS="$HEAD" run_resolve) || rc=$?
[ "$rc" -eq 1 ] && [ "$out" = 'skip:blocked' ] || fail "change request: out='$out' rc=$rc"
[ ! -s "$TMP/resolved" ] || fail 'a change request was walked past'
pass 'a participant change request freezes the threads'
reviews '**Verdict**: approve-ready - no blockers.'

# --- head mismatch and unreadable state fail closed --------------------------
rc=0
TEST_HEAD="$NEXT" TEST_LABELS="$HEAD" run_resolve >/dev/null 2>&1 || rc=$?
[ "$rc" -eq 2 ] || fail "head mismatch should exit 2, got $rc"
pass 'a head that moved fails closed'

rc=0
mv "$TMP/reviews.json" "$TMP/reviews.saved"
out=$(TEST_LABELS='' run_resolve 2>/dev/null) || rc=$?
mv "$TMP/reviews.saved" "$TMP/reviews.json"
[ "$rc" -eq 2 ] || fail "unreadable reviews should exit 2, got $rc"
[ ! -s "$TMP/resolved" ] || fail 'unreadable reviews still resolved a thread'
pass 'unreadable reviews fail closed'

# --- a claimed fix closes a participant's thread once a later review approves -
claim() { # id author last-author last-body created
  jq -cn --arg id "$1" --arg a "$2" --arg l "$3" --arg b "$4" --arg t "$5" \
    '{id:$id,isResolved:false,isOutdated:false,path:"src/lib.rs",
      comments:{nodes:[{author:{login:$a},body:"please fix"}]},
      latest:{nodes:[{author:{login:$l},body:$b,createdAt:$t}]}}'
}
FIXED='**Rework**: fixed in 0123456 - done'
BEFORE=2026-12-29T17:00:00Z
thread_page "$(jq -cs . <<<"$(
  claim CLAIMED macmiranda ukiyo-runner-bot "$FIXED" "$BEFORE"
  claim DISPUTED macmiranda macmiranda 'still broken' "$BEFORE"
  claim FORGED macmiranda stranger "$FIXED" "$BEFORE"
  claim UNCHECKED macmiranda ukiyo-runner-bot "$FIXED" 2026-12-29T19:00:00Z
)")"
reviews '**Verdict**: approve-ready - no blockers.'
out=$(TEST_LABELS='' run_resolve) || fail "claimed-fix resolve exited $?"
[ "$(cat "$TMP/resolved")" = CLAIMED ] || fail "claimed fixes resolved wrongly: $(cat "$TMP/resolved")"
pass 'only a claim the approving review could check closes the thread'

reviews '**Verdict**: approve-ready - no blockers.' COMMENTED
out=$(TEST_LABELS='' run_resolve) || fail "claimed-fix comment resolve exited $?"
[ ! -s "$TMP/resolved" ] || fail "a comment review closed a participant's thread: $(cat "$TMP/resolved")"
pass 'an approve-ready comment does not close a claimed fix'

reviews $'**Verdict**: discussion-needed\n- [ISSUE] src/other.rs:1 - broken.'
out=$(TEST_LABELS='' run_resolve) || fail "claimed-fix blocked resolve exited $?"
[ ! -s "$TMP/resolved" ] || fail 'a claim closed a thread without an approval'
pass 'a claimed fix waits for approval'

# --- the findings are read from the review's inline comments -------------------
jq -cn --arg sha "$SHA" '[{id:7,user:{login:"ukiyo-runner-bot[bot]"},submitted_at:"2026-12-29T18:00:00Z",commit_id:$sha,body:"**Verdict**: discussion-needed"}]' > "$TMP/reviews.json"
echo '[{"pull_request_review_id":7,"path":"src/lib.rs","line":12,"body":"[ISSUE] still broken."}]' > "$TMP/comments.json"
thread_page '[
  {"id":"THREAD_OPEN","isResolved":false,"isOutdated":true,"path":"src/lib.rs","comments":{"nodes":[{"author":{"login":"ukiyo-runner-bot[bot]"},"body":"[ISSUE] still broken"}]}},
  {"id":"THREAD_GONE","isResolved":false,"isOutdated":true,"path":"src/old.rs","comments":{"nodes":[{"author":{"login":"github-actions[bot]"},"body":"[CRITICAL] fixed elsewhere"}]}}
]'
out=$(TEST_LABELS='' run_resolve) || fail "inline-findings resolve exited $?"
[ "$(cat "$TMP/resolved")" = THREAD_GONE ] || fail "inline findings ignored: $(cat "$TMP/resolved")"
pass 'a path cited only by an inline comment keeps its thread open'

# --- the current runner app closes its own findings ----------------------------
jq -cn --arg sha "$SHA" '[{user:{login:"ukiyo-runner[bot]"},submitted_at:"2026-12-29T18:00:00Z",commit_id:$sha,body:"**Verdict**: approve-ready - no blockers."}]' > "$TMP/reviews.json"
echo '[]' > "$TMP/comments.json"
thread_page '[{"id":"THREAD_APP","isResolved":false,"isOutdated":true,"path":"src/lib.rs","comments":{"nodes":[{"author":{"login":"ukiyo-runner"},"body":"[ISSUE] old bug"}]}}]'
out=$(TEST_LABELS='' run_resolve) || fail "runner app resolve exited $?"
[ "$(cat "$TMP/resolved")" = THREAD_APP ] || fail "the runner app's finding stayed open: $out"
pass "the runner app's approval closes its own finding"

jq -cn --arg sha "$SHA" '[{user:{login:"ukiyo-reviewer[bot]"},submitted_at:"2026-12-29T18:00:00Z",commit_id:$sha,body:"**Verdict**: approve-ready - no blockers."}]' > "$TMP/reviews.json"
thread_page '[{"id":"THREAD_REVIEWER","isResolved":false,"isOutdated":true,"path":"src/lib.rs","comments":{"nodes":[{"author":{"login":"ukiyo-reviewer"},"body":"[ISSUE] old bug"}]}}]'
: > "$TMP/resolved"
out=$(TEST_LABELS='' run_resolve) || fail "reviewer app resolve exited $?"
[ "$(cat "$TMP/resolved")" = THREAD_REVIEWER ] || fail "the reviewer app's finding stayed open: $out"
pass "the reviewer app's approval closes its own finding"

# --- the skill points at the label contract ----------------------------------
grep -Fq './scripts/pr-review-resolve.sh' "$SKILL" ||
  fail 'pr-review skill does not call scripts/pr-review-resolve.sh'
grep -Fq 'skip:duplicate-sha' "$SKILL" ||
  fail 'pr-review skill dropped the duplicate-sha skip'
grep -Fq 'skip:no-current-decision' "$SKILL" ||
  fail 'pr-review skill does not document the no-current-decision skip'
if grep -Fq 'aeon-review:' "$SKILL"; then
  fail 'pr-review skill still reads a hidden review receipt'
fi
pass 'the skill documents the resolve skips'

echo 'pr-review resolve tests passed'
