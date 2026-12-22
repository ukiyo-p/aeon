#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
CHECK="$ROOT/scripts/dev-loop-review.sh"
SKILL="$ROOT/skills/pr-review/SKILL.md"
TMP=$(mktemp -d)
SHA=0123456789abcdef0123456789abcdef01234567
TARGET=acme/demo#42

grep -Fq 'The captured final output must include the same `**Verdict**` line' "$SKILL"
grep -Fq 'notification gate uses the verdict line as its signal' "$SKILL"

write_body() {
  printf '%s\n' "$@" > "$TMP/body.md"
}

write_body \
  '**Verdict**: approve-ready — no blockers.' \
  '<!-- aeon-review:{"schema":1,"target":"acme/demo#42","sha":"0123456789abcdef0123456789abcdef01234567","verdict":"approve-ready","critical":0,"issues":0} -->'
jq -e '.verdict == "approve-ready" and .actionable == false' \
  <<<"$(bash "$CHECK" parse "$TARGET" "$SHA" "$TMP/body.md")" >/dev/null

write_body \
  '**Verdict**: discussion-needed' \
  '- [ISSUE] src/cache.ts:19 — stale entries survive invalidation.' \
  '<!-- aeon-review:{"schema":1,"target":"acme/demo#42","sha":"0123456789abcdef0123456789abcdef01234567","verdict":"discussion-needed","critical":0,"issues":1} -->'
jq -e '.verdict == "discussion-needed" and .actionable == true and .issues == 1' \
  <<<"$(bash "$CHECK" parse "$TARGET" "$SHA" "$TMP/body.md")" >/dev/null

write_body \
  '**Verdict**: blocked' \
  '- [CRITICAL] src/auth.ts:7 — requests bypass authorization.' \
  '- [ISSUE] src/auth.ts:30 — the error path loses context.' \
  '<!-- aeon-review:{"schema":1,"target":"acme/demo#42","sha":"0123456789abcdef0123456789abcdef01234567","verdict":"blocked","critical":1,"issues":1} -->'
jq -e '.verdict == "blocked" and .actionable == true and .critical == 1' \
  <<<"$(bash "$CHECK" parse "$TARGET" "$SHA" "$TMP/body.md")" >/dev/null

# Existing prose-only reviews are deliberately not accepted as routing evidence.
write_body '**Verdict**: discussion-needed' '- [ISSUE] src/a.ts:1 — broken.'
if bash "$CHECK" parse "$TARGET" "$SHA" "$TMP/body.md"; then
  echo 'unmarked review unexpectedly verified' >&2
  exit 1
fi

# The receipt cannot claim fewer findings than the posted review contains.
write_body \
  '**Verdict**: discussion-needed' \
  '- [ISSUE] src/a.ts:1 — first.' \
  '- [ISSUE] src/b.ts:2 — second.' \
  '<!-- aeon-review:{"schema":1,"target":"acme/demo#42","sha":"0123456789abcdef0123456789abcdef01234567","verdict":"discussion-needed","critical":0,"issues":1} -->'
if bash "$CHECK" parse "$TARGET" "$SHA" "$TMP/body.md"; then
  echo 'mismatched finding count unexpectedly verified' >&2
  exit 1
fi

# One valid receipt plus any second malformed marker is still ambiguous.
write_body \
  '**Verdict**: approve-ready — no blockers.' \
  '<!-- aeon-review:{"schema":1,"target":"acme/demo#42","sha":"0123456789abcdef0123456789abcdef01234567","verdict":"approve-ready","critical":0,"issues":0} -->' \
  '<!-- aeon-review:not-json -->'
if bash "$CHECK" parse "$TARGET" "$SHA" "$TMP/body.md"; then
  echo 'valid receipt plus malformed marker unexpectedly verified' >&2
  exit 1
fi

# A valid receipt for a different commit cannot authorize work on this SHA.
write_body '<!-- aeon-review:{"schema":1,"target":"acme/demo#42","sha":"ffffffffffffffffffffffffffffffffffffffff","verdict":"approve-ready","critical":0,"issues":0} -->'
if bash "$CHECK" parse "$TARGET" "$SHA" "$TMP/body.md"; then
  echo 'wrong-sha review unexpectedly verified' >&2
  exit 1
fi

# Verify reads the authenticated actor's review at the expected GitHub commit.
mkdir -p "$TMP/bin"
cat > "$TMP/bin/gh" <<'STUB'
#!/usr/bin/env bash
if [ "$1 $2" = 'api user' ]; then
  # Neither the Actions GITHUB_TOKEN nor a GitHub App installation token can
  # read /user: gh prints the API error body on stdout and the 403 on stderr.
  if [ -n "${TEST_USER_403:-}" ]; then
    printf '%s' '{"message":"Resource not accessible by integration","status":"403"}'
    echo 'gh: Resource not accessible by integration (HTTP 403)' >&2
    exit 1
  fi
  if [ -n "${TEST_USER_FAIL:-}" ]; then
    echo 'error connecting to api.github.com' >&2
    exit 1
  fi
  printf '%s\n' aeonframework
  exit 0
fi
if [ "$1" = auth ] && [ "$2" = status ]; then
  # gh reports the logged-in account on stderr, not stdout.
  [ -n "${TEST_AUTH_STATUS:-}" ] || exit 1
  printf '%s\n' "$TEST_AUTH_STATUS" >&2
  exit 0
fi
if [ "$1" = api ] && [ "$2" = 'repos/acme/demo/pulls/42' ]; then
  printf '%s\n' "${TEST_HEAD_SHA:-0123456789abcdef0123456789abcdef01234567}"
  exit 0
fi
if [ "$*" = 'api repos/acme/demo/pulls/42/reviews --method POST --input - --jq .html_url' ]; then
  cat > "$TEST_POST"
  exit 0
fi
if [ "$1" = api ] && [ "$2" = --paginate ] && [ "$3" = 'repos/acme/demo/pulls/42/reviews' ]; then
  [ -n "${TEST_REVIEWS_FAIL:-}" ] && exit 1
  if [ -n "${TEST_REVIEWS:-}" ]; then printf '%s\n' "$TEST_REVIEWS"; exit 0; fi
  set -- api 'repos/acme/demo/pulls/42/reviews'
fi
if [ "$1" = api ] && [ "$2" = 'repos/acme/demo/pulls/42/reviews' ]; then
  printf '%s\n' '[{"user":{"login":"someone-else"},"commit_id":"0123456789abcdef0123456789abcdef01234567","body":"<!-- aeon-review:{\"schema\":1,\"target\":\"acme/demo#42\",\"sha\":\"0123456789abcdef0123456789abcdef01234567\",\"verdict\":\"blocked\",\"critical\":1,\"issues\":0} -->"},{"user":{"login":"aeonframework"},"commit_id":"0123456789abcdef0123456789abcdef01234567","body":"**Verdict**: discussion-needed\n- [ISSUE] src/cache.ts:19 — stale entries survive invalidation.\n<!-- aeon-review:{\"schema\":1,\"target\":\"acme/demo#42\",\"sha\":\"0123456789abcdef0123456789abcdef01234567\",\"verdict\":\"discussion-needed\",\"critical\":0,\"issues\":1} -->"}]'
  exit 0
fi
exit 1
STUB
chmod +x "$TMP/bin/gh"
jq -e '.verdict == "discussion-needed" and .actionable == true' \
  <<<"$(PATH="$TMP/bin:$PATH" bash "$CHECK" verify "$TARGET" "$SHA")" >/dev/null
PATH="$TMP/bin:$PATH" bash "$CHECK" body "$TARGET" "$SHA" > "$TMP/verified-body.md"
grep -Fq -- '- [ISSUE] src/cache.ts:19 — stale entries survive invalidation.' "$TMP/verified-body.md"
grep -Fq '<!-- aeon-review:{"schema":1,"target":"acme/demo#42"' "$TMP/verified-body.md"

if TEST_HEAD_SHA=ffffffffffffffffffffffffffffffffffffffff \
  PATH="$TMP/bin:$PATH" bash "$CHECK" verify "$TARGET" "$SHA"; then
  echo 'review unexpectedly verified after PR head changed' >&2
  exit 1
fi

# First run posts inline findings and a SHA-bound marker together. A rerun
# must skip even if another run finished between discovery and submission.
(
  export PATH="$TMP/bin:$PATH" TEST_POST="$TMP/post.json" TEST_REVIEWS='[]'
  echo '[{"path":"src/cache.ts","line":19,"side":"RIGHT","body":"[ISSUE] stale entries"}]' > "$TMP/comments.json"
  submit() {
    bash "$CHECK" submit "$TARGET" "$SHA" "$TMP/verified-body.md" "$@"
  }
  submit "$TMP/comments.json"
  jq -e --arg sha "$SHA" --rawfile body "$TMP/verified-body.md" '
    .event == "COMMENT" and .commit_id == $sha and .body == $body and .comments[0].line == 19
  ' "$TEST_POST" >/dev/null
  TEST_REVIEWS=$(jq '[. + {user:{login:"aeonframework"}}]' "$TEST_POST")
  TEST_POST="$TMP/repeat.json"
  rc=0
  submit || rc=$?
  [ "$rc" = 3 ] && [ ! -e "$TEST_POST" ] || exit 1
  # A new head is eligible despite the prior receipt.
  next_sha=ffffffffffffffffffffffffffffffffffffffff
  sed "s/$SHA/$next_sha/g" "$TMP/verified-body.md" > "$TMP/updated.md"
  TEST_HEAD_SHA="$next_sha" TEST_POST="$TMP/updated.json" \
    bash "$CHECK" submit "$TARGET" "$next_sha" "$TMP/updated.md"
  jq -e --arg sha "$next_sha" '.commit_id == $sha and .comments == []' "$TMP/updated.json" >/dev/null
  TEST_REVIEWS='[]'
  rc=0
  TEST_HEAD_SHA=ffffffffffffffffffffffffffffffffffffffff submit || rc=$?
  [ "$rc" = 3 ] && [ ! -e "$TEST_POST" ] || exit 1
  rc=0
  TEST_REVIEWS_FAIL=1 submit || rc=$?
  [ "$rc" = 2 ] && [ ! -e "$TEST_POST" ] || exit 1
)

# reviewed: pr-review asks GitHub, not its logs, whether it already reviewed this commit.
out=$(PATH="$TMP/bin:$PATH" bash "$CHECK" reviewed "$TARGET" "$SHA") || { echo 'reviewed missed an existing receipt' >&2; exit 1; }
[ "$out" = 1 ] || { echo "reviewed counted $out, want 1 (another account's receipt must not count)" >&2; exit 1; }
set +e
out=$(PATH="$TMP/bin:$PATH" bash "$CHECK" reviewed "$TARGET" ffffffffffffffffffffffffffffffffffffffff 2>/dev/null); rc=$?
set -e
[ "$rc" = 1 ] && [ "$out" = 0 ] || { echo "reviewed at another commit: rc=$rc out=$out" >&2; exit 1; }
# a review with no body (approve without a comment) is not a receipt and must not crash the count
set +e
out=$(TEST_REVIEWS='[{"user":{"login":"aeonframework"},"commit_id":"0123456789abcdef0123456789abcdef01234567","body":null}]' \
  PATH="$TMP/bin:$PATH" bash "$CHECK" reviewed "$TARGET" "$SHA" 2>/dev/null); rc=$?
set -e
[ "$rc" = 1 ] && [ "$out" = 0 ] || { echo "null-body review: rc=$rc out=$out" >&2; exit 1; }
set +e
TEST_REVIEWS_FAIL=1 PATH="$TMP/bin:$PATH" bash "$CHECK" reviewed "$TARGET" "$SHA" >/dev/null 2>&1; rc=$?
set -e
[ "$rc" = 2 ] || { echo "unreadable reviews must exit 2, got $rc" >&2; exit 1; }

# On the GITHUB_TOKEN fallback (no GH_GLOBAL) /user is 403 and `gh auth status`
# has no answer in this stub, so the run reviews as github-actions[bot]: count
# that account's receipts instead of skipping forever.
BOT_RECEIPT='[{"user":{"login":"github-actions[bot]"},"commit_id":"0123456789abcdef0123456789abcdef01234567","body":"<!-- aeon-review:{} -->"},{"user":{"login":"aeonframework"},"commit_id":"0123456789abcdef0123456789abcdef01234567","body":"<!-- aeon-review:{} -->"}]'
out=$(TEST_USER_403=1 TEST_REVIEWS="$BOT_RECEIPT" PATH="$TMP/bin:$PATH" bash "$CHECK" reviewed "$TARGET" "$SHA") ||
  { echo 'reviewed on GITHUB_TOKEN missed the github-actions[bot] receipt' >&2; exit 1; }
[ "$out" = 1 ] || { echo "reviewed on GITHUB_TOKEN counted $out, want 1" >&2; exit 1; }
set +e
out=$(TEST_USER_403=1 PATH="$TMP/bin:$PATH" bash "$CHECK" reviewed "$TARGET" "$SHA" 2>/dev/null); rc=$?
set -e
[ "$rc" = 1 ] && [ "$out" = 0 ] || { echo "GITHUB_TOKEN with no bot receipt: rc=$rc out=$out, want 1/0" >&2; exit 1; }
# Any other /user failure is not guessed at: counting the wrong login could post a second review.
set +e
TEST_USER_FAIL=1 PATH="$TMP/bin:$PATH" bash "$CHECK" reviewed "$TARGET" "$SHA" >/dev/null 2>&1; rc=$?
set -e
[ "$rc" = 2 ] || { echo "unresolvable actor must exit 2, got $rc" >&2; exit 1; }

# A GitHub App installation token cannot read /user either, but it does not
# review as github-actions[bot]: it reviews as "<app-slug>[bot]". Guessing the
# Actions bot there counts nobody's receipts, so `reviewed` answers "not yet"
# for a commit this account already receipted and a second review gets posted.
APP_STATUS='github.com
  ✓ Logged in to github.com account ukiyo-runner-bot[bot] (GH_TOKEN)
  - Active account: true
  - Git operations protocol: https'
APP_RECEIPT='[{"user":{"login":"ukiyo-runner-bot[bot]"},"commit_id":"0123456789abcdef0123456789abcdef01234567","body":"<!-- aeon-review:{} -->"}]'
out=$(TEST_USER_403=1 TEST_AUTH_STATUS="$APP_STATUS" TEST_REVIEWS="$APP_RECEIPT" \
  PATH="$TMP/bin:$PATH" bash "$CHECK" reviewed "$TARGET" "$SHA") ||
  { echo 'reviewed on an App token missed the app bot receipt' >&2; exit 1; }
[ "$out" = 1 ] || { echo "reviewed on an App token counted $out, want 1" >&2; exit 1; }

# A failure that is not a 403 stays unguessed even when auth status would answer:
# a network error must not be read as "review as this account".
set +e
TEST_USER_FAIL=1 TEST_AUTH_STATUS="$APP_STATUS" PATH="$TMP/bin:$PATH" \
  bash "$CHECK" reviewed "$TARGET" "$SHA" >/dev/null 2>&1; rc=$?
set -e
[ "$rc" = 2 ] || { echo "non-403 failure with a readable auth status must exit 2, got $rc" >&2; exit 1; }

# The same wrong guess breaks the dev-loop gate from the other side: `verify`
# reads back the receipt a repair pass is authorized by, finds none, and the
# review this account submitted cannot authorize its own repair.
APP_VERIFIED='[{"user":{"login":"ukiyo-runner-bot[bot]"},"commit_id":"0123456789abcdef0123456789abcdef01234567","body":"**Verdict**: discussion-needed\n- [ISSUE] src/cache.ts:19 — stale entries survive invalidation.\n<!-- aeon-review:{\"schema\":1,\"target\":\"acme/demo#42\",\"sha\":\"0123456789abcdef0123456789abcdef01234567\",\"verdict\":\"discussion-needed\",\"critical\":0,\"issues\":1} -->"}]'
jq -e '.verdict == "discussion-needed" and .issues == 1' \
  <<<"$(TEST_USER_403=1 TEST_AUTH_STATUS="$APP_STATUS" TEST_REVIEWS="$APP_VERIFIED" \
    PATH="$TMP/bin:$PATH" bash "$CHECK" verify "$TARGET" "$SHA")" >/dev/null ||
  { echo 'verify could not read back the receipt this App account posted' >&2; exit 1; }

# A plain Actions token answers auth status as well, and it really is
# github-actions[bot]: resolving through auth status must keep counting it.
ACTIONS_STATUS='github.com
  ✓ Logged in to github.com account github-actions[bot] (GITHUB_TOKEN)
  - Active account: true'
out=$(TEST_USER_403=1 TEST_AUTH_STATUS="$ACTIONS_STATUS" TEST_REVIEWS="$BOT_RECEIPT" \
  PATH="$TMP/bin:$PATH" bash "$CHECK" reviewed "$TARGET" "$SHA") ||
  { echo 'reviewed on an Actions token missed the github-actions[bot] receipt' >&2; exit 1; }
[ "$out" = 1 ] || { echo "reviewed on an Actions token counted $out, want 1" >&2; exit 1; }

# Several accounts logged in: the active one posts the reviews, not the first.
TWO_ACCOUNTS='github.com
  ✓ Logged in to github.com account someone-else (GH_TOKEN)
  - Active account: false
  ✓ Logged in to github.com account aeon-app[bot] (GH_TOKEN)
  - Active account: true'
ACTIVE_RECEIPT='[{"user":{"login":"aeon-app[bot]"},"commit_id":"0123456789abcdef0123456789abcdef01234567","body":"<!-- aeon-review:{} -->"}]'
out=$(TEST_USER_403=1 TEST_AUTH_STATUS="$TWO_ACCOUNTS" TEST_REVIEWS="$ACTIVE_RECEIPT" \
  PATH="$TMP/bin:$PATH" bash "$CHECK" reviewed "$TARGET" "$SHA") ||
  { echo 'reviewed did not resolve the active account' >&2; exit 1; }
[ "$out" = 1 ] || { echo "active account counted $out, want 1" >&2; exit 1; }

# /user readable is still the authoritative answer, whatever auth status says.
out=$(TEST_AUTH_STATUS="$APP_STATUS" PATH="$TMP/bin:$PATH" bash "$CHECK" reviewed "$TARGET" "$SHA") ||
  { echo 'reviewed with a readable /user missed its own receipt' >&2; exit 1; }
[ "$out" = 1 ] || { echo "readable /user counted $out, want 1" >&2; exit 1; }

# An auth status that yields no login must not put that value in the receipt
# filter: a login that matches nothing answers "not reviewed" to everything.
GARBAGE_STATUS='github.com
  ✓ Logged in to github.com account {"message":"Resource not accessible"} (GH_TOKEN)
  - Active account: true'
out=$(TEST_USER_403=1 TEST_AUTH_STATUS="$GARBAGE_STATUS" TEST_REVIEWS="$BOT_RECEIPT" \
  PATH="$TMP/bin:$PATH" bash "$CHECK" reviewed "$TARGET" "$SHA") ||
  { echo 'an unparseable auth status lost the documented fallback' >&2; exit 1; }
[ "$out" = 1 ] || { echo "unparseable auth status counted $out, want 1" >&2; exit 1; }

# The login the filter settled on is reported, so a blind count shows in the log.
TEST_USER_403=1 TEST_AUTH_STATUS="$APP_STATUS" PATH="$TMP/bin:$PATH" \
  bash "$CHECK" reviewed "$TARGET" "$SHA" 2>"$TMP/actor.log" >/dev/null || true
grep -q 'counting receipts as ukiyo-runner-bot\[bot\]' "$TMP/actor.log" ||
  { echo "actor not reported: $(cat "$TMP/actor.log")" >&2; exit 1; }

# The gate reads every page of reviews, like `reviewed`: a receipt on page 2 still counts.
mkdir -p "$TMP/pages"
cat > "$TMP/pages/gh" <<'STUB'
#!/usr/bin/env bash
if [ "$1 $2" = 'api user' ]; then printf '%s\n' aeonframework; exit 0; fi
if [ "$1" = api ] && [ "$2" = 'repos/acme/demo/pulls/42' ]; then
  printf '%s\n' 0123456789abcdef0123456789abcdef01234567; exit 0
fi
if [ "$1" = api ] && [ "$2" = --paginate ] && [ "$3" = 'repos/acme/demo/pulls/42/reviews' ]; then
  printf '%s\n' '[{"user":{"login":"someone-else"},"commit_id":"0123456789abcdef0123456789abcdef01234567","body":"lgtm"}]'
  printf '%s\n' '[{"user":{"login":"aeonframework"},"commit_id":"0123456789abcdef0123456789abcdef01234567","body":"**Verdict**: approve-ready\n<!-- aeon-review:{\"schema\":1,\"target\":\"acme/demo#42\",\"sha\":\"0123456789abcdef0123456789abcdef01234567\",\"verdict\":\"approve-ready\",\"critical\":0,\"issues\":0} -->"}]'
  exit 0
fi
exit 1
STUB
chmod +x "$TMP/pages/gh"
jq -e '.verdict == "approve-ready"' \
  <<<"$(PATH="$TMP/pages:$PATH" bash "$CHECK" verify "$TARGET" "$SHA")" >/dev/null ||
  { echo 'gate missed a receipt on the second page of reviews' >&2; exit 1; }

echo 'dev-loop review contract tests passed'
