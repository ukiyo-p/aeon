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
HEAD='pr-review:commit:0123456789ab'
OLD_HEAD='pr-review:commit:ffffffffffff'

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

write_body \
  '**Verdict**: approve-ready' \
  '<!-- aeon-review:{"schema":1,"target":"acme/demo#42","sha":"0123456789abcdef0123456789abcdef01234567","verdict":"approve-ready","critical":0,"issues":0} -->'
reject_parse 'a hidden review receipt is refused outright'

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

# --- reviewed: the head label answers, not the agent's memory ----------------
set_labels 'bug'
out=$(run reviewed "$TARGET" "$SHA" 2>/dev/null) && rc=0 || rc=$?
[ "$rc" = 1 ] && [ "$out" = 0 ] || fail "undecided head: rc=$rc out=$out, want 1/0"
pass 'a head with no decision label is not yet reviewed'

set_labels "$HEAD"
out=$(TEST_REVIEWS='[{"user":{"login":"aeonframework"},"commit_id":"0123456789abcdef0123456789abcdef01234567","body":"**Verdict**: approve-ready"}]' \
  run reviewed "$TARGET" "$SHA" 2>/dev/null) && rc=0 || rc=$?
[ "$rc" = 0 ] && [ "$out" = 1 ] || fail "decided head: rc=$rc out=$out, want 0/1"
pass 'a decision bound to this head is not reviewed twice'

out=$(run reviewed "$TARGET" "$NEXT" 2>/dev/null) && rc=0 || rc=$?
[ "$rc" = 1 ] && [ "$out" = 0 ] || fail "pushed head: rc=$rc out=$out, want 1/0"
pass 'a push makes the new head reviewable again, with no cleanup'

set_labels "$OLD_HEAD"
out=$(run reviewed "$TARGET" "$SHA" 2>/dev/null) && rc=0 || rc=$?
[ "$rc" = 1 ] && [ "$out" = 0 ] || fail "stale head label: rc=$rc out=$out, want 1/0"
pass 'a decision bound to an older head does not count'

set +e
out=$(TEST_LABELS="$TMP/labels.txt" TEST_LABELS_FAIL=1 PATH="$TMP/bin:$PATH" \
  bash "$CHECK" reviewed "$TARGET" "$SHA" 2>/dev/null); rc=$?
set -e
[ "$rc" = 2 ] || fail "unreadable labels must exit 2, got $rc"
pass 'unreadable labels are reported as unknown, never as undecided'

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
has_label "$HEAD" || fail 'the reviewed head was not recorded'
has_label 'bug' || fail 'submit dropped an unrelated label'
has_label 'needs-discussion' && fail 'submit added a participant label'
pass 'a discussion verdict posts COMMENT and records the head'

rc=0
TEST_POST="$TMP/second.json" run submit "$TARGET" "$SHA" "$TMP/body.md" "$TMP/comments.json" >/dev/null 2>&1 || rc=$?
[ "$rc" = 3 ] || fail "a rerun at the same head must exit 3, got $rc"
[ -e "$TMP/second.json" ] && fail 'the rerun posted a second review'
pass 'a rerun at the same head is refused'

rm -f "$TMP/next.json"
sed "s/$SHA/$NEXT/g" "$TMP/body.md" > "$TMP/next-body.md"
set_labels "$HEAD"
TEST_HEAD_SHA="$NEXT" TEST_POST="$TMP/next.json" \
  run submit "$TARGET" "$NEXT" "$TMP/next-body.md" >/dev/null 2> "$TMP/next.err" ||
  fail "a new head must be reviewable: $(cat "$TMP/next.err")"
jq -e --arg sha "$NEXT" '.commit_id == $sha and .comments == []' "$TMP/next.json" >/dev/null ||
  fail 'the new-head review was not bound to the new sha'
has_label "$HEAD" && fail 'the old head label was left beside the new one'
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
TEST_LABELS_FAIL=1 TEST_POST="$TMP/blind.json" \
  run submit "$TARGET" "$SHA" "$TMP/body.md" >/dev/null 2>&1 || rc=$?
[ "$rc" = 2 ] || fail "unreadable labels must exit 2, got $rc"
[ -e "$TMP/blind.json" ] && fail 'a review was posted without reading the state'
pass 'submit fails closed when the label state cannot be read'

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
has_label 'needs-rework' && fail 'a native block also added needs-rework'
pass 'blocked posts REQUEST_CHANGES'

TEST_OWN_PR=1 submit_as '- [CRITICAL] a:1 - x' || fail "own-PR block: $(cat "$TMP/event.err")"
jq -e '.event == "COMMENT"' "$TMP/event.json" >/dev/null || fail 'own PR did not fall back to COMMENT'
has_label 'needs-rework' || fail 'an own-PR block left nothing blocking'
pass 'a blocked own PR falls back to COMMENT plus needs-rework'

TEST_OWN_PR=1 submit_as '**Verdict**: approve-ready' || fail "own-PR approve: $(cat "$TMP/event.err")"
jq -e '.event == "COMMENT"' "$TMP/event.json" >/dev/null || fail 'own PR approval did not fall back'
has_label 'needs-rework' && fail 'an approval added needs-rework'
pass 'an approve-ready own PR falls back to COMMENT'

rc=0
TEST_POST_FAIL=1 submit_as '**Verdict**: approve-ready' || rc=$?
[ "$rc" = 2 ] || fail "a failed post must exit 2, got $rc"
has_label "$HEAD" && fail 'a failed post was recorded as reviewed'
pass 'another post failure is not downgraded or recorded'

# --- verify: GitHub state must match the findings ----------------------------
APPROVE_REVIEWS='[{"user":{"login":"aeonframework"},"state":"APPROVED","commit_id":"0123456789abcdef0123456789abcdef01234567","body":"**Verdict**: approve-ready - no blockers."}]'
write_body '**Verdict**: approve-ready - no blockers.'
set_labels "$HEAD"
out=$(TEST_REVIEWS="$APPROVE_REVIEWS" run verify "$TARGET" "$SHA" 2>/dev/null) ||
  fail 'verify rejected a matching approval'
jq -e '.verdict == "approve-ready"' <<<"$out" >/dev/null || fail "verify output: $out"
pass 'verify accepts an approval recorded at this head'

set_labels "$OLD_HEAD"
TEST_REVIEWS="$APPROVE_REVIEWS" run verify "$TARGET" "$SHA" >/dev/null 2>&1 &&
  fail 'verify accepted a head recorded elsewhere'
pass 'verify refuses a head that is not recorded'

BLOCK_COMMENT='[{"user":{"login":"aeonframework"},"state":"COMMENTED","commit_id":"0123456789abcdef0123456789abcdef01234567","body":"- [CRITICAL] a:1 - x"}]'
set_labels "$HEAD"
TEST_REVIEWS="$BLOCK_COMMENT" run verify "$TARGET" "$SHA" >/dev/null 2>&1 &&
  fail 'verify accepted a block that blocks nothing'
set_labels "$HEAD" needs-rework
TEST_REVIEWS="$BLOCK_COMMENT" run verify "$TARGET" "$SHA" >/dev/null 2>&1 ||
  fail 'verify rejected a needs-rework block'
pass 'verify requires a blocked verdict to block'

# --- body and the actor behind it --------------------------------------------
write_body \
  '**Verdict**: discussion-needed' \
  '- [ISSUE] src/cache.ts:19 - stale entries survive invalidation.'
set_labels "$HEAD"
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

# The actor behind the count. A PAT answers /user; the Actions token and an App
# installation token do not, so the login comes from `gh auth status`.
APP_STATUS='github.com
  ✓ Logged in to github.com account ukiyo-runner-bot[bot] (GH_TOKEN)
  - Active account: true
  - Git operations protocol: https'
BOT_REVIEWS='[{"user":{"login":"ukiyo-runner-bot[bot]"},"commit_id":"0123456789abcdef0123456789abcdef01234567","body":"**Verdict**: approve-ready"}]'
set_labels "$HEAD"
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

TEST_USER_403=1 TEST_AUTH_STATUS="$APP_STATUS" run reviewed "$TARGET" "$SHA" 2> "$TMP/actor.log" >/dev/null || true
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
  printf '%s\n' 'pr-review:commit:0123456789ab'; exit 0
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
