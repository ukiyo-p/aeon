#!/usr/bin/env bash
# The review leg of dev-loop: the verdict is derived from the findings, posted as
# the matching native review, and recorded as the pr-review label pair.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
CHECK="$ROOT/scripts/dev-loop-review.sh"
SKILL="$ROOT/skills/pr-review/SKILL.md"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
SHA=0123456789abcdef0123456789abcdef01234567
NEXT=ffffffffffffffffffffffffffffffffffffffff
TARGET=acme/demo#42

fail() { echo "FAIL - $1" >&2; exit 1; }
pass() { echo "ok   - $1"; }

write_body() { printf '%s\n' "$@" > "$TMP/body.md"; }

# --- the skill posts reviews and labels, not receipts ------------------------
grep -Fq './scripts/dev-loop-review.sh submit' "$SKILL" ||
  fail 'pr-review skill does not submit through scripts/dev-loop-review.sh'
grep -Fq 'The captured final output must include, for every reviewed PR, the same' "$SKILL" ||
  fail 'pr-review skill dropped the per-PR verdict lines'
grep -Fq 'the notification gate uses the verdict' "$SKILL" ||
  fail 'pr-review skill no longer says what consumes the verdict lines'
if grep -Fq 'aeon-review:' "$SKILL"; then
  fail 'pr-review skill still writes a hidden review receipt'
fi
pass 'the skill submits through the helper'

# --- parse: the verdict is a function of the findings ------------------------
parse() { bash "$CHECK" parse "$TARGET" "$SHA" "$TMP/body.md"; }

expect_parse() { # label jq-filter
  local label="$1" filter="$2" out
  out=$(parse) || fail "$label: parse failed"
  jq -e "$filter" <<<"$out" >/dev/null || fail "$label: $out"
  pass "$label"
}

reject_parse() { # label
  local label="$1"
  if parse >/dev/null 2>&1; then fail "$label: parse accepted the body"; fi
  pass "$label"
}

write_body '**Verdict**: approve-ready - no blockers.'
expect_parse 'a body with no findings is approve-ready' \
  '.verdict == "approve-ready" and .actionable == false and .critical == 0'

write_body \
  '**Verdict**: discussion-needed' \
  '- [ISSUE] src/cache.ts:19 - stale entries survive invalidation.'
expect_parse 'one issue is discussion-needed' \
  '.verdict == "discussion-needed" and .actionable == true and .issues == 1'

write_body \
  '**Verdict**: blocked' \
  '- [CRITICAL] src/auth.ts:7 - requests bypass authorization.' \
  '- [ISSUE] src/auth.ts:30 - the error path loses context.'
expect_parse 'a critical outranks the issues' \
  '.verdict == "blocked" and .critical == 1 and .issues == 1'

write_body '- [ISSUE] src/a.ts:1 - broken.'
expect_parse 'a verdict line is optional, the findings decide' '.verdict == "discussion-needed"'

write_body \
  '**Verdict**: approve-ready - no blockers.' \
  '- [CRITICAL] src/auth.ts:7 - requests bypass authorization.'
reject_parse 'a verdict line cannot contradict the findings'

if bash "$CHECK" parse "$TARGET" 'not-a-sha' "$TMP/body.md" >/dev/null 2>&1; then
  fail 'a malformed sha must not parse'
fi
pass 'a malformed sha is refused'

if bash "$CHECK" parse "$TARGET" "$SHA" "$TMP/no-such-file.md" >/dev/null 2>&1; then
  fail 'a missing body file must not parse'
fi
pass 'a missing body file is refused'

# --- the gh stub: labels are the state ---------------------------------------
mkdir -p "$TMP/bin"
: > "$TMP/labels.txt"
cat > "$TMP/bin/gh" <<'STUB'
#!/usr/bin/env bash
# Minimal gh api stand-in. The PR's labels live in $TEST_LABELS so the label
# transitions are observable, and every call is logged for the assertions.
printf '%s\n' "$*" >> "${TEST_CALLS:-/dev/null}"
ep=''
for a in "$@"; do case "$a" in repos/*) ep="$a" ;; esac; done
method=GET
prev=''
for a in "$@"; do
  case "$prev" in -X|--method) method="$a" ;; esac
  prev="$a"
done
if [ "$1 $2" = 'api user' ]; then
  [ -n "${TEST_USER_403:-}" ] && {
    printf '%s' '{"message":"Resource not accessible by integration","status":"403"}'
    echo 'gh: Resource not accessible by integration (HTTP 403)' >&2
    exit 1
  }
  [ -n "${TEST_USER_FAIL:-}" ] && { echo 'error connecting to api.github.com' >&2; exit 1; }
  printf '%s\n' aeonframework
  exit 0
fi
if [ "$1 $2" = 'api graphql' ]; then
  echo '{"data":{"repository":{"pullRequest":{"reviewThreads":{"pageInfo":{"hasNextPage":false},"nodes":[]}}}}}'
  exit 0
fi
if [ "$1" = auth ] && [ "$2" = status ]; then
  [ -n "${TEST_AUTH_STATUS:-}" ] || exit 1
  printf '%s\n' "$TEST_AUTH_STATUS" >&2
  exit 0
fi
case "$ep:$method" in
  'repos/acme/demo/pulls/42:GET')
    printf '%s\n' "${TEST_HEAD_SHA:-0123456789abcdef0123456789abcdef01234567}"
    exit 0
    ;;
  'repos/acme/demo/pulls/42/reviews:POST')
    cat > "${TEST_POST:?no post target}"
    printf 'post-token=%s\n' "${GH_TOKEN:-}" >> "${TEST_CALLS:-/dev/null}"
    if [ -n "${TEST_REVIEWER_BLOCKED:-}" ] && [ "${GH_TOKEN:-}" = "$TEST_REVIEWER_BLOCKED" ]; then
      echo 'gh: Resource not accessible by integration (HTTP 403)' >&2
      exit 1
    fi
    if [ -n "${TEST_OWN_PR:-}" ] && ! jq -e '.event == "COMMENT"' "$TEST_POST" >/dev/null; then
      echo 'gh: Can not approve your own pull request (HTTP 422)' >&2
      exit 1
    fi
    [ -n "${TEST_POST_FAIL:-}" ] && { echo 'gh: Server Error (HTTP 500)' >&2; exit 1; }
    printf 'https://github.com/acme/demo/pull/42#discussion_r1\n'
    exit 0
    ;;
  'repos/acme/demo/pulls/42/reviews:GET')
    [ -n "${TEST_REVIEWS_FAIL:-}" ] && exit 1
    printf '%s\n' "${TEST_REVIEWS:-[]}"
    exit 0
    ;;
  'repos/acme/demo/pulls/42/comments:GET')
    [ -n "${TEST_COMMENTS_FAIL:-}" ] && exit 1
    printf '%s\n' "${TEST_COMMENTS:-[]}"
    exit 0
    ;;
  'repos/acme/demo/issues/42/labels?per_page=100:GET')
    [ -n "${TEST_LABELS_FAIL:-}" ] && exit 1
    cat "${TEST_LABELS:?no label state}"
    exit 0
    ;;
  'repos/acme/demo/issues/42/labels:POST')
    jq -r '.labels[]' >> "${TEST_LABELS:?no label state}"
    exit 0
    ;;
  'repos/acme/demo/labels:POST')
    exit 0
    ;;
esac
case "$ep:$method" in
  'repos/acme/demo/issues/42/labels/'*:DELETE)
    name=${ep#repos/acme/demo/issues/42/labels/}
    name=$(printf '%s' "$name" | sed 's/%3A/:/g')
    grep -vxF "$name" "${TEST_LABELS:?no label state}" > "${TEST_LABELS}.keep" || true
    mv "${TEST_LABELS}.keep" "$TEST_LABELS"
    exit 0
    ;;
esac
exit 1
STUB
chmod +x "$TMP/bin/gh"

set_labels() { printf '%s\n' "$@" > "$TMP/labels.txt"; }
has_label() { grep -qxF "$1" "$TMP/labels.txt"; }
run() { TEST_LABELS="$TMP/labels.txt" TEST_CALLS="$TMP/calls.txt" PATH="$TMP/bin:$PATH" bash "$CHECK" "$@"; }

# --- reviewed: the review's commit_id answers --------------------------------
set_labels bug
out=$(run reviewed "$TARGET" "$SHA" 2>/dev/null) && rc=0 || rc=$?
[ "$rc" = 1 ] && [ "$out" = 0 ] || fail "unreviewed head: rc=$rc out=$out, want 1/0"
pass 'a head with no review is not yet reviewed'

DONE='[{"user":{"login":"aeonframework"},"commit_id":"0123456789abcdef0123456789abcdef01234567","body":"**Verdict**: approve-ready"}]'
out=$(TEST_REVIEWS="$DONE" run reviewed "$TARGET" "$SHA" 2>/dev/null) && rc=0 || rc=$?
[ "$rc" = 0 ] && [ "$out" = 1 ] || fail "reviewed head: rc=$rc out=$out, want 0/1"
pass 'a reviewed head is not reviewed twice'

out=$(TEST_REVIEWS="$DONE" run reviewed "$TARGET" "$NEXT" 2>/dev/null) && rc=0 || rc=$?
[ "$rc" = 1 ] && [ "$out" = 0 ] || fail "pushed head: rc=$rc out=$out, want 1/0"
pass 'a push makes the new head reviewable again'

rc=0
TEST_REVIEWS_FAIL=1 run reviewed "$TARGET" "$SHA" >/dev/null 2>&1 || rc=$?
[ "$rc" = 2 ] || fail "unreadable reviews must exit 2, got $rc"
pass 'unreadable reviews are reported as unknown, never as unreviewed'

# --- submit: one review, then the labels -------------------------------------
write_body \
  '**Verdict**: discussion-needed' \
  '- [ISSUE] src/cache.ts:19 - stale entries survive invalidation.'
echo '[{"path":"src/cache.ts","line":19,"side":"RIGHT","body":"stale entries"}]' > "$TMP/comments.json"

set_labels 'bug'
: > "$TMP/calls.txt"
TEST_POST="$TMP/post.json" run submit "$TARGET" "$SHA" "$TMP/body.md" "$TMP/comments.json" >/dev/null 2> "$TMP/submit.err" ||
  fail "submit failed: $(cat "$TMP/submit.err")"
jq -e --arg sha "$SHA" --rawfile body "$TMP/body.md" '
  .event == "COMMENT" and .commit_id == $sha and .body == $body and .comments[0].line == 19
' "$TMP/post.json" >/dev/null || fail "posted payload: $(cat "$TMP/post.json")"
has_label 'bug' || fail 'submit dropped an unrelated label'
has_label 'needs-discussion' && fail 'submit added a participant label'
pass 'a discussion verdict posts COMMENT and keeps other labels'

rc=0
TEST_REVIEWS='[{"user":{"login":"aeonframework"},"commit_id":"0123456789abcdef0123456789abcdef01234567","body":"**Verdict**: discussion-needed"}]' \
TEST_POST="$TMP/second.json" run submit "$TARGET" "$SHA" "$TMP/body.md" "$TMP/comments.json" >/dev/null 2>&1 || rc=$?
[ "$rc" = 3 ] || fail "a rerun at the same head must exit 3, got $rc"
[ -e "$TMP/second.json" ] && fail 'the rerun posted a second review'
pass 'a rerun at the same head is refused'

rm -f "$TMP/next.json"
sed "s/$SHA/$NEXT/g" "$TMP/body.md" > "$TMP/next-body.md"
set_labels bug
TEST_HEAD_SHA="$NEXT" TEST_POST="$TMP/next.json" \
  run submit "$TARGET" "$NEXT" "$TMP/next-body.md" >/dev/null 2> "$TMP/next.err" ||
  fail "a new head must be reviewable: $(cat "$TMP/next.err")"
jq -e --arg sha "$NEXT" '.commit_id == $sha and .comments == []' "$TMP/next.json" >/dev/null ||
  fail 'the new-head review was not bound to the new sha'
pass 'a review at a new head records a new decision'

rm -f "$TMP/moved.json"
set_labels 'bug'
rc=0
TEST_HEAD_SHA="$NEXT" TEST_POST="$TMP/moved.json" \
  run submit "$TARGET" "$SHA" "$TMP/body.md" >/dev/null 2>&1 || rc=$?
[ "$rc" = 3 ] || fail "a head that moved under the run must exit 3, got $rc"
[ -e "$TMP/moved.json" ] && fail 'a review was posted for a head that no longer exists'
pass 'submit refuses to review a head that moved'

rc=0
set_labels 'bug'
TEST_REVIEWS_FAIL=1 TEST_POST="$TMP/blind.json" \
  run submit "$TARGET" "$SHA" "$TMP/body.md" >/dev/null 2>&1 || rc=$?
[ "$rc" = 2 ] || fail "unreadable reviews must exit 2, got $rc"
[ -e "$TMP/blind.json" ] && fail 'a review was posted without reading the state'
pass 'submit fails closed when the reviews cannot be read'

# --- native review events -----------------------------------------------------
submit_as() { # body-line...
  write_body "$@"
  set_labels 'bug'
  rm -f "$TMP/event.json"
  AEON_MODEL=grok-4.7 TEST_POST="$TMP/event.json" run submit "$TARGET" "$SHA" "$TMP/body.md" >/dev/null 2>"$TMP/event.err"
}
submit_as '**Verdict**: approve-ready' || fail "approve submit: $(cat "$TMP/event.err")"
jq -e '.event == "APPROVE"' "$TMP/event.json" >/dev/null || fail 'approve-ready did not APPROVE'
has_label 'pr-review:model:grok-4.7' || fail 'the model was not recorded'
pass 'approve-ready posts APPROVE and records the model'

submit_as '- [CRITICAL] a:1 - x' || fail "blocked submit: $(cat "$TMP/event.err")"
jq -e '.event == "REQUEST_CHANGES"' "$TMP/event.json" >/dev/null || fail 'blocked did not request changes'
has_label 'need:rework' && fail 'a native block also added need:rework'
pass 'blocked posts REQUEST_CHANGES'

TEST_OWN_PR=1 submit_as '- [CRITICAL] a:1 - x' || fail "own-PR block: $(cat "$TMP/event.err")"
jq -e '.event == "COMMENT"' "$TMP/event.json" >/dev/null || fail 'own PR did not fall back to COMMENT'
has_label 'need:rework' || fail 'an own-PR block left nothing blocking'
pass 'a blocked own PR falls back to COMMENT plus need:rework'

TEST_OWN_PR=1 submit_as '**Verdict**: approve-ready' || fail "own-PR approve: $(cat "$TMP/event.err")"
jq -e '.event == "COMMENT"' "$TMP/event.json" >/dev/null || fail 'own PR approval did not fall back'
has_label 'need:rework' && fail 'an approval added need:rework'
pass 'an approve-ready own PR falls back to COMMENT'

rc=0
TEST_POST_FAIL=1 submit_as '**Verdict**: approve-ready' || rc=$?
[ "$rc" = 2 ] || fail "a failed post must exit 2, got $rc"
has_label 'pr-review:model:grok-4.7' && fail 'a failed post recorded a model'
pass 'another post failure is not downgraded or recorded'

# --- the review-only app posts the review --------------------------------------
posted_with() { grep '^post-token=' "$TMP/calls.txt" | cut -d= -f2 | tr '\n' ' '; }
: > "$TMP/calls.txt"
GH_TOKEN=runner-t AEON_REVIEWER_TOKEN=review-t \
  submit_as '**Verdict**: approve-ready' || fail "reviewer submit: $(cat "$TMP/event.err")"
[ "$(posted_with)" = 'review-t ' ] || fail "review not posted with the reviewer token: $(posted_with)"
jq -e '.event == "APPROVE"' "$TMP/event.json" >/dev/null || fail 'reviewer app did not APPROVE'
has_label 'pr-review:model:grok-4.7' || fail 'the model was not recorded for a reviewer post'
pass 'the reviewer app posts a native approval'

: > "$TMP/calls.txt"
TEST_REVIEWER_BLOCKED=review-t GH_TOKEN=runner-t AEON_REVIEWER_TOKEN=review-t \
  submit_as '**Verdict**: approve-ready' || fail "reviewer fallback: $(cat "$TMP/event.err")"
[ "$(posted_with)" = 'review-t runner-t ' ] || fail "no fallback to the run's account: $(posted_with)"
pass 'a repository the reviewer app cannot reach is reviewed by the run account'

: > "$TMP/calls.txt"
rc=0
TEST_POST_FAIL=1 GH_TOKEN=runner-t AEON_REVIEWER_TOKEN=review-t \
  submit_as '**Verdict**: approve-ready' || rc=$?
[ "$rc" = 2 ] && [ "$(posted_with)" = 'review-t ' ] || fail "a server error was retried or swallowed: $rc $(posted_with)"
pass 'another reviewer post failure does not fall back'

mine=$(jq -cn --arg sha "$SHA" '[{id:1,user:{login:"ukiyo-reviewer[bot]"},author_association:"NONE",state:"APPROVED",commit_id:$sha,body:"**Verdict**: approve-ready - no blockers."}]')
set_labels bug
out=$(TEST_REVIEWS="$mine" run reviewed "$TARGET" "$SHA" 2>/dev/null) ||
  fail 'the reviewer review does not count as reviewed'
[ "$out" = 1 ] || fail "reviewer login not counted: $out"
pass "reviewed counts the reviewer app's own review"

# chain-runner reads the review back without the reviewer token.
out=$(TEST_REVIEWS="$mine" run verify "$TARGET" "$SHA" 2>"$TMP/verify.err") ||
  fail "verify cannot find the reviewer app's review: $(cat "$TMP/verify.err")"
jq -e '.verdict == "approve-ready"' <<<"$out" >/dev/null || fail "reviewer verify: $out"
out=$(TEST_REVIEWS="$mine" run body "$TARGET" "$SHA" 2>/dev/null) || fail 'body cannot find the review'
grep -q 'approve-ready' <<<"$out" || fail "reviewer body: $out"
pass "verify and body read the reviewer app's review without its token"

# --- verify: GitHub state must match the findings ----------------------------
APPROVE_REVIEWS='[{"user":{"login":"aeonframework"},"state":"APPROVED","commit_id":"0123456789abcdef0123456789abcdef01234567","body":"**Verdict**: approve-ready - no blockers."}]'
write_body '**Verdict**: approve-ready - no blockers.'
set_labels bug
out=$(TEST_REVIEWS="$APPROVE_REVIEWS" run verify "$TARGET" "$SHA" 2>/dev/null) ||
  fail 'verify rejected a matching approval'
jq -e '.verdict == "approve-ready"' <<<"$out" >/dev/null || fail "verify output: $out"
pass 'verify accepts an approval at this head'

BLOCK_COMMENT='[{"user":{"login":"aeonframework"},"state":"COMMENTED","commit_id":"0123456789abcdef0123456789abcdef01234567","body":"- [CRITICAL] a:1 - x"}]'
set_labels bug
TEST_REVIEWS="$BLOCK_COMMENT" run verify "$TARGET" "$SHA" >/dev/null 2>&1 &&
  fail 'verify accepted a block that blocks nothing'
set_labels need:rework
TEST_REVIEWS="$BLOCK_COMMENT" run verify "$TARGET" "$SHA" >/dev/null 2>&1 ||
  fail 'verify rejected a need:rework block'
pass 'verify requires a blocked verdict to block'

# --- body and the actor behind it --------------------------------------------
write_body \
  '**Verdict**: discussion-needed' \
  '- [ISSUE] src/cache.ts:19 - stale entries survive invalidation.'
set_labels bug
DISCUSS_REVIEWS='[{"user":{"login":"someone-else"},"commit_id":"0123456789abcdef0123456789abcdef01234567","body":"**Verdict**: blocked\n- [CRITICAL] src/x.ts:1 - nope."},{"user":{"login":"aeonframework"},"commit_id":"0123456789abcdef0123456789abcdef01234567","body":"**Verdict**: discussion-needed\n- [ISSUE] src/cache.ts:19 - stale entries survive invalidation."}]'
out=$(TEST_REVIEWS="$DISCUSS_REVIEWS" run body "$TARGET" "$SHA" 2>/dev/null) ||
  fail 'body could not read the review back'
grep -Fq -- '- [ISSUE] src/cache.ts:19 - stale entries survive invalidation.' <<<"$out" ||
  fail "body returned the wrong review: $out"
grep -Fq 'someone-else' <<<"$out" && fail 'body returned another account review'
pass 'body returns this account review at this head'

out=$(TEST_REVIEWS="$DISCUSS_REVIEWS" run verify "$TARGET" "$SHA" 2>/dev/null) ||
  fail 'verify could not read the review back'
jq -e '.verdict == "discussion-needed" and .issues == 1' <<<"$out" >/dev/null ||
  fail "verify from the posted body: $out"
pass 'verify derives the verdict from the posted findings'

# --- findings live in the inline comments, not the body ------------------------
write_body '**Verdict**: discussion-needed' 'Stale reads are possible.'
echo '[{"path":"src/cache.ts","line":19,"side":"RIGHT","body":"[ISSUE] stale entries survive invalidation."}]' > "$TMP/inline.json"
set_labels bug
rm -f "$TMP/inline-post.json"
TEST_POST="$TMP/inline-post.json" run submit "$TARGET" "$SHA" "$TMP/body.md" "$TMP/inline.json" >/dev/null 2>"$TMP/inline.err" ||
  fail "inline-only submit: $(cat "$TMP/inline.err")"
jq -e --rawfile body "$TMP/body.md" '.event == "COMMENT" and .body == $body' "$TMP/inline-post.json" >/dev/null ||
  fail "inline findings were copied into the body: $(cat "$TMP/inline-post.json")"
pass 'the verdict comes from inline findings, which the body does not repeat'

write_body '**Verdict**: approve-ready - no blockers.'
TEST_POST="$TMP/clash.json" run submit "$TARGET" "$SHA" "$TMP/body.md" "$TMP/inline.json" >/dev/null 2>&1 &&
  fail 'an approve-ready line was accepted over an inline issue'
pass 'a verdict line cannot contradict the inline findings'

INLINE_REVIEW='[{"id":7,"user":{"login":"aeonframework"},"state":"COMMENTED","commit_id":"0123456789abcdef0123456789abcdef01234567","body":"**Verdict**: discussion-needed"}]'
INLINE_COMMENTS='[{"pull_request_review_id":7,"path":"src/cache.ts","line":19,"body":"[ISSUE] stale entries survive invalidation."},{"pull_request_review_id":6,"path":"src/old.ts","line":1,"body":"[CRITICAL] from an earlier review"},{"pull_request_review_id":7,"in_reply_to_id":1,"path":"src/cache.ts","line":19,"body":"[CRITICAL] a reply"}]'
out=$(TEST_REVIEWS="$INLINE_REVIEW" TEST_COMMENTS="$INLINE_COMMENTS" run body "$TARGET" "$SHA" 2>/dev/null) ||
  fail 'body could not read the inline findings'
[ "$(grep -c '^- \[' <<<"$out")" = 1 ] && grep -Fq -- '- [ISSUE] src/cache.ts:19 - stale entries survive invalidation.' <<<"$out" ||
  fail "body did not rebuild exactly this review's findings: $out"
out=$(TEST_REVIEWS="$INLINE_REVIEW" TEST_COMMENTS="$INLINE_COMMENTS" run verify "$TARGET" "$SHA" 2>/dev/null) ||
  fail 'verify could not read the inline findings'
jq -e '.verdict == "discussion-needed" and .issues == 1 and .critical == 0' <<<"$out" >/dev/null ||
  fail "verify from inline findings: $out"
TEST_REVIEWS="$INLINE_REVIEW" TEST_COMMENTS_FAIL=1 run verify "$TARGET" "$SHA" >/dev/null 2>&1 &&
  fail 'verify passed without reading the comments'
pass 'body and verify read the findings back from the review comments'

# The actor behind the count. A PAT answers /user; the Actions token and an App
# installation token do not, so the login comes from `gh auth status`.
APP_STATUS='github.com
  ✓ Logged in to github.com account ukiyo-runner-bot[bot] (GH_TOKEN)
  - Active account: true
  - Git operations protocol: https'
BOT_REVIEWS='[{"user":{"login":"ukiyo-runner-bot[bot]"},"commit_id":"0123456789abcdef0123456789abcdef01234567","body":"**Verdict**: approve-ready"}]'
set_labels bug
out=$(TEST_USER_403=1 TEST_AUTH_STATUS="$APP_STATUS" TEST_REVIEWS="$BOT_REVIEWS" run reviewed "$TARGET" "$SHA" 2>/dev/null) &&
  rc=0 || rc=$?
[ "$rc" = 0 ] && [ "$out" = 1 ] || fail "app token actor: rc=$rc out=$out, want 0/1"
pass 'an App token resolves its own bot login instead of guessing'

rc=0
out=$(TEST_USER_403=1 TEST_REVIEWS="$BOT_REVIEWS" run reviewed "$TARGET" "$SHA" 2>/dev/null) || rc=$?
[ "$rc" = 0 ] && [ "$out" = 0 ] || fail "no auth status: rc=$rc out=$out, want 0/0"
pass 'a token that cannot be identified counts nobody else review'

rc=0
out=$(TEST_USER_FAIL=1 TEST_AUTH_STATUS="$APP_STATUS" TEST_REVIEWS="$BOT_REVIEWS" \
  run reviewed "$TARGET" "$SHA" 2>/dev/null) || rc=$?
[ "$rc" = 2 ] || fail "a non-403 /user failure must exit 2, got $rc"
pass 'a network failure is not guessed at'

TEST_USER_403=1 TEST_AUTH_STATUS="$APP_STATUS" TEST_REVIEWS="$BOT_REVIEWS" run reviewed "$TARGET" "$SHA" 2> "$TMP/actor.log" >/dev/null || true
grep -Fq 'counting reviews as ukiyo-runner-bot[bot]' "$TMP/actor.log" ||
  fail "the actor is not reported: $(cat "$TMP/actor.log")"
pass 'the login the count used is written to the log'

# Every page of reviews counts, like the gate.
mkdir -p "$TMP/pages"
cat > "$TMP/pages/gh" <<'STUB'
#!/usr/bin/env bash
if [ "$1 $2" = 'api user' ]; then printf '%s\n' aeonframework; exit 0; fi
if [ "$1" = api ] && [ "$2" = 'repos/acme/demo/pulls/42' ]; then
  printf '%s\n' 0123456789abcdef0123456789abcdef01234567; exit 0
fi
if [ "$1 $2" = 'api graphql' ]; then
  echo '{"data":{"repository":{"pullRequest":{"reviewThreads":{"pageInfo":{"hasNextPage":false},"nodes":[]}}}}}'
  exit 0
fi
if [ "$1" = api ] && [ "$2" = 'repos/acme/demo/issues/42/labels?per_page=100' ]; then
  printf '%s\n' bug; exit 0
fi
if [ "$1" = api ] && [ "$2" = --paginate ] && [ "$3" = 'repos/acme/demo/pulls/42/reviews' ]; then
  printf '%s\n' '[{"user":{"login":"someone-else"},"commit_id":"0123456789abcdef0123456789abcdef01234567","body":"lgtm"}]'
  printf '%s\n' '[{"user":{"login":"aeonframework"},"commit_id":"0123456789abcdef0123456789abcdef01234567","body":"**Verdict**: approve-ready - no blockers."}]'
  exit 0
fi
exit 1
STUB
chmod +x "$TMP/pages/gh"
out=$(TEST_LABELS="$TMP/labels.txt" PATH="$TMP/pages:$PATH" bash "$CHECK" verify "$TARGET" "$SHA" 2>/dev/null) ||
  fail 'verify missed a review on the second page'
jq -e '.verdict == "approve-ready"' <<<"$out" >/dev/null || fail "paged verify: $out"
pass 'verify reads every page of reviews'

echo 'dev-loop review contract tests passed'
