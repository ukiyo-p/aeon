#!/usr/bin/env bash
# aeon-review receipt gates: auto-merge blocks on blocked / discussion-needed
# at the current head; pr-rework reworks ukiyo-runner-bot PRs and still skips
# external bots. Stale SHAs and superseded approve-ready receipts are covered,
# as is the needs-rework label overriding an approve-ready or missing receipt.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
GATE="$ROOT/scripts/aeon-review-gate.sh"
REWORK_SKILL="$ROOT/skills/pr-rework/SKILL.md"
MERGE_SKILL="$ROOT/skills/auto-merge/SKILL.md"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

SHA=0123456789abcdef0123456789abcdef01234567
OLD=ffffffffffffffffffffffffffffffffffffffff
TARGET=acme/demo#42

fail() { echo "FAIL - $1" >&2; exit 1; }
pass() { echo "ok   - $1"; }

receipt_body() {
  local sha="$1" verdict="$2" critical="$3" issues="$4"
  printf '**Verdict**: %s\n<!-- aeon-review:{"schema":1,"target":"%s","sha":"%s","verdict":"%s","critical":%s,"issues":%s} -->' \
    "$verdict" "$TARGET" "$sha" "$verdict" "$critical" "$issues"
}

review_json() {
  local login="$1" sha="$2" verdict="$3" critical="$4" issues="$5" submitted="$6"
  jq -cn --arg login "$login" --arg sha "$sha" --arg body "$(receipt_body "$sha" "$verdict" "$critical" "$issues")" \
    --arg submitted "$submitted" \
    '{user:{login:$login},commit_id:$sha,submitted_at:$submitted,body:$body}'
}

write_reviews() {
  jq -s '.' "$@" > "$TMP/reviews.json"
}

expect_gate() {
  local cmd="$1" want_out="$2" want_rc="$3" label="$4"
  shift 4
  local out rc=0
  out=$(bash "$GATE" "$cmd" "$@") || rc=$?
  [ "$out" = "$want_out" ] && [ "$rc" -eq "$want_rc" ] ||
    fail "$label: out='$out' rc=$rc, want '$want_out' rc=$want_rc"
  pass "$label"
}

# --- skill contract ----------------------------------------------------------
grep -Fq './scripts/aeon-review-gate.sh rework-pr' "$REWORK_SKILL" ||
  fail 'pr-rework skill does not call scripts/aeon-review-gate.sh rework-pr'
grep -Fq './scripts/aeon-review-gate.sh auto-merge-pr' "$MERGE_SKILL" ||
  fail 'auto-merge skill does not call scripts/aeon-review-gate.sh auto-merge-pr'
if grep -Fq 'Never rework bot-authored PRs' "$REWORK_SKILL"; then
  fail 'pr-rework skill still skips every bot-authored PR'
fi
if grep -Fq 'Author is a bot (`[bot]` in login)' "$REWORK_SKILL"; then
  fail 'pr-rework skill still skips every [bot] author'
fi
grep -Fq 'ukiyo-runner-bot[bot]' "$REWORK_SKILL" ||
  fail 'pr-rework skill does not name ukiyo-runner-bot[bot] as reworkable'
grep -Fq 'dependabot[bot]' "$REWORK_SKILL" ||
  fail 'pr-rework skill does not name dependabot[bot] as skipped'
grep -Fq 'needs-rework' "$REWORK_SKILL" ||
  fail 'pr-rework skill does not document the needs-rework label'
grep -Fq 'rework:labeled' "$REWORK_SKILL" ||
  fail 'pr-rework skill does not document the rework:labeled gate output'
grep -Fq 'SKIP:aeon-review:blocked' "$MERGE_SKILL" ||
  fail 'auto-merge skill does not document SKIP:aeon-review:blocked'
grep -Fq 'SKIP:aeon-review:discussion-needed' "$MERGE_SKILL" ||
  fail 'auto-merge skill does not document SKIP:aeon-review:discussion-needed'
pass 'skills delegate receipt and author gates to the helper'

# --- author classification ---------------------------------------------------
expect_gate rework-author 'rework:agent-bot' 0 'ukiyo-runner-bot[bot] is an agent identity' \
  'ukiyo-runner-bot[bot]'
expect_gate rework-author 'rework:agent-bot' 0 'app/ukiyo-runner-bot is an agent identity' \
  'app/ukiyo-runner-bot'
expect_gate rework-author 'rework:agent-bot' 0 'github-actions[bot] is an agent identity' \
  'github-actions[bot]'
expect_gate rework-author 'rework:human' 0 'human authors stay reworkable' 'macmiranda'
expect_gate rework-author 'skip:external-bot:dependabot[bot]' 1 'dependabot[bot] is skipped' \
  'dependabot[bot]'
expect_gate rework-author 'skip:external-bot:renovate[bot]' 1 'renovate[bot] is skipped' \
  'renovate[bot]'
expect_gate rework-author 'skip:external-bot:aikido-autofix[bot]' 1 'aikido-autofix[bot] is skipped' \
  'aikido-autofix[bot]'

# --- auto-merge receipt gate -------------------------------------------------
printf '%s\n' '[]' > "$TMP/reviews.json"
expect_gate auto-merge 'MERGE' 0 'no receipt at the current head does not block auto-merge' \
  "$TARGET" "$SHA" "$TMP/reviews.json"

write_reviews <(review_json 'ukiyo-runner-bot[bot]' "$SHA" 'approve-ready' 0 0 '2026-12-25T10:00:00Z')
expect_gate auto-merge 'MERGE' 0 'approve-ready at the current head does not block auto-merge' \
  "$TARGET" "$SHA" "$TMP/reviews.json"

write_reviews <(review_json 'ukiyo-runner-bot[bot]' "$SHA" 'blocked' 1 0 '2026-12-25T10:00:00Z')
expect_gate auto-merge 'SKIP:aeon-review:blocked' 1 'blocked at the current head skips auto-merge' \
  "$TARGET" "$SHA" "$TMP/reviews.json"

write_reviews <(review_json 'ukiyo-runner-bot[bot]' "$SHA" 'discussion-needed' 0 1 '2026-12-25T10:00:00Z')
expect_gate auto-merge 'SKIP:aeon-review:discussion-needed' 1 \
  'discussion-needed at the current head skips auto-merge' \
  "$TARGET" "$SHA" "$TMP/reviews.json"

write_reviews <(review_json 'github-actions[bot]' "$SHA" 'blocked' 1 0 '2026-12-25T10:00:00Z')
expect_gate auto-merge 'SKIP:aeon-review:blocked' 1 \
  'github-actions[bot] blocked receipt skips auto-merge' \
  "$TARGET" "$SHA" "$TMP/reviews.json"

write_reviews <(review_json 'ukiyo-runner-bot[bot]' "$OLD" 'blocked' 1 0 '2026-12-24T10:00:00Z')
expect_gate auto-merge 'MERGE' 0 'stale blocked receipt from an older SHA does not block auto-merge' \
  "$TARGET" "$SHA" "$TMP/reviews.json"

write_reviews <(review_json 'ukiyo-runner-bot[bot]' "$OLD" 'discussion-needed' 0 1 '2026-12-24T10:00:00Z')
expect_gate auto-merge 'MERGE' 0 \
  'stale discussion-needed receipt from an older SHA does not block auto-merge' \
  "$TARGET" "$SHA" "$TMP/reviews.json"

write_reviews \
  <(review_json 'ukiyo-runner-bot[bot]' "$SHA" 'blocked' 1 0 '2026-12-25T10:00:00Z') \
  <(review_json 'ukiyo-runner-bot[bot]' "$SHA" 'approve-ready' 0 0 '2026-12-25T11:00:00Z')
expect_gate auto-merge 'MERGE' 0 \
  'later approve-ready at the same SHA supersedes an earlier blocked receipt' \
  "$TARGET" "$SHA" "$TMP/reviews.json"

write_reviews \
  <(review_json 'ukiyo-runner-bot[bot]' "$SHA" 'approve-ready' 0 0 '2026-12-25T10:00:00Z') \
  <(review_json 'ukiyo-runner-bot[bot]' "$SHA" 'discussion-needed' 0 1 '2026-12-25T11:00:00Z')
expect_gate auto-merge 'SKIP:aeon-review:discussion-needed' 1 \
  'later discussion-needed at the same SHA supersedes an earlier approve-ready receipt' \
  "$TARGET" "$SHA" "$TMP/reviews.json"

write_reviews \
  <(review_json 'ukiyo-runner-bot[bot]' "$OLD" 'blocked' 1 0 '2026-12-24T10:00:00Z') \
  <(review_json 'ukiyo-runner-bot[bot]' "$SHA" 'approve-ready' 0 0 '2026-12-25T10:00:00Z')
expect_gate auto-merge 'MERGE' 0 \
  'approve-ready at the current head wins over a stale blocked receipt' \
  "$TARGET" "$SHA" "$TMP/reviews.json"

write_reviews <(review_json 'someone-else' "$SHA" 'blocked' 1 0 '2026-12-25T10:00:00Z')
expect_gate auto-merge 'MERGE' 0 'untrusted blocked receipt does not block auto-merge' \
  "$TARGET" "$SHA" "$TMP/reviews.json"

# --- pr-rework eligibility ---------------------------------------------------
write_reviews <(review_json 'ukiyo-runner-bot[bot]' "$SHA" 'discussion-needed' 0 1 '2026-12-25T10:00:00Z')
expect_gate rework 'rework:unresolved' 0 \
  'ukiyo-runner-bot[bot] PR with discussion-needed at head is reworkable' \
  "$TARGET" "$SHA" 'ukiyo-runner-bot[bot]' false "$TMP/reviews.json"
expect_gate rework 'rework:unresolved' 0 \
  'app/ukiyo-runner-bot PR with discussion-needed at head is reworkable' \
  "$TARGET" "$SHA" 'app/ukiyo-runner-bot' false "$TMP/reviews.json"
expect_gate rework 'rework:unresolved' 0 \
  'human PR with discussion-needed at head stays reworkable' \
  "$TARGET" "$SHA" 'macmiranda' false "$TMP/reviews.json"

write_reviews <(review_json 'ukiyo-runner-bot[bot]' "$SHA" 'blocked' 1 0 '2026-12-25T10:00:00Z')
expect_gate rework 'rework:unresolved' 0 \
  'ukiyo-runner-bot[bot] PR with blocked at head is reworkable' \
  "$TARGET" "$SHA" 'ukiyo-runner-bot[bot]' false "$TMP/reviews.json"

write_reviews <(review_json 'ukiyo-runner-bot[bot]' "$SHA" 'discussion-needed' 0 1 '2026-12-25T10:00:00Z')
expect_gate rework 'skip:external-bot:dependabot[bot]' 1 \
  'dependabot[bot] PR with unresolved findings is still skipped' \
  "$TARGET" "$SHA" 'dependabot[bot]' false "$TMP/reviews.json"
expect_gate rework 'skip:external-bot:renovate[bot]' 1 \
  'renovate[bot] PR with unresolved findings is still skipped' \
  "$TARGET" "$SHA" 'renovate[bot]' false "$TMP/reviews.json"

expect_gate rework 'skip:draft' 1 'draft ukiyo-runner-bot[bot] PR is skipped' \
  "$TARGET" "$SHA" 'ukiyo-runner-bot[bot]' true "$TMP/reviews.json"

write_reviews <(review_json 'ukiyo-runner-bot[bot]' "$SHA" 'approve-ready' 0 0 '2026-12-25T10:00:00Z')
expect_gate rework 'skip:approve-ready' 1 \
  'ukiyo-runner-bot[bot] PR already approve-ready at head is skipped' \
  "$TARGET" "$SHA" 'ukiyo-runner-bot[bot]' false "$TMP/reviews.json"

write_reviews <(review_json 'ukiyo-runner-bot[bot]' "$OLD" 'blocked' 1 0 '2026-12-24T10:00:00Z')
expect_gate rework 'skip:no-current-receipt' 1 \
  'stale blocked receipt does not make a ukiyo-runner-bot[bot] PR reworkable' \
  "$TARGET" "$SHA" 'ukiyo-runner-bot[bot]' false "$TMP/reviews.json"

write_reviews \
  <(review_json 'ukiyo-runner-bot[bot]' "$SHA" 'blocked' 1 0 '2026-12-25T10:00:00Z') \
  <(review_json 'ukiyo-runner-bot[bot]' "$SHA" 'approve-ready' 0 0 '2026-12-25T11:00:00Z')
expect_gate rework 'skip:approve-ready' 1 \
  'superseding approve-ready at the same SHA skips rework' \
  "$TARGET" "$SHA" 'ukiyo-runner-bot[bot]' false "$TMP/reviews.json"

write_reviews \
  <(review_json 'ukiyo-runner-bot[bot]' "$SHA" 'approve-ready' 0 0 '2026-12-25T10:00:00Z') \
  <(review_json 'ukiyo-runner-bot[bot]' "$SHA" 'blocked' 1 0 '2026-12-25T11:00:00Z')
expect_gate rework 'rework:unresolved' 0 \
  'later blocked receipt at the same SHA reopens rework' \
  "$TARGET" "$SHA" 'ukiyo-runner-bot[bot]' false "$TMP/reviews.json"

printf '%s\n' '[]' > "$TMP/reviews.json"
expect_gate rework 'skip:no-current-receipt' 1 \
  'ukiyo-runner-bot[bot] PR with no receipt is not reworked' \
  "$TARGET" "$SHA" 'ukiyo-runner-bot[bot]' false "$TMP/reviews.json"

# --- needs-rework label ------------------------------------------------------
write_reviews <(review_json 'ukiyo-runner-bot[bot]' "$SHA" 'approve-ready' 0 0 '2026-12-25T10:00:00Z')
expect_gate rework 'rework:labeled' 0 \
  'needs-rework label overrides an approve-ready receipt at head' \
  "$TARGET" "$SHA" 'ukiyo-runner-bot[bot]' false "$TMP/reviews.json" 'needs-rework'

printf '%s\n' '[]' > "$TMP/reviews.json"
expect_gate rework 'rework:labeled' 0 \
  'needs-rework label reworks a PR with no receipt' \
  "$TARGET" "$SHA" 'ukiyo-runner-bot[bot]' false "$TMP/reviews.json" 'needs-rework'
expect_gate rework 'rework:labeled' 0 \
  'needs-rework label reworks a human PR with no receipt' \
  "$TARGET" "$SHA" 'macmiranda' false "$TMP/reviews.json" 'needs-rework'

write_reviews <(review_json 'ukiyo-runner-bot[bot]' "$SHA" 'blocked' 1 0 '2026-12-25T10:00:00Z')
expect_gate rework 'rework:unresolved' 0 \
  'unresolved receipt findings win over the label as the rework reason' \
  "$TARGET" "$SHA" 'ukiyo-runner-bot[bot]' false "$TMP/reviews.json" 'needs-rework'

expect_gate rework 'skip:external-bot:dependabot[bot]' 1 \
  'needs-rework label does not override the external-bot skip' \
  "$TARGET" "$SHA" 'dependabot[bot]' false "$TMP/reviews.json" 'needs-rework'

expect_gate rework 'skip:draft' 1 \
  'needs-rework label does not override the draft skip' \
  "$TARGET" "$SHA" 'ukiyo-runner-bot[bot]' true "$TMP/reviews.json" 'needs-rework'

write_reviews <(review_json 'ukiyo-runner-bot[bot]' "$SHA" 'approve-ready' 0 0 '2026-12-25T10:00:00Z')
expect_gate rework 'skip:approve-ready' 1 \
  'an unrelated label does not override an approve-ready receipt' \
  "$TARGET" "$SHA" 'ukiyo-runner-bot[bot]' false "$TMP/reviews.json" 'needs-discussion'
expect_gate rework 'skip:approve-ready' 1 \
  'needs-rework-x does not match the needs-rework label' \
  "$TARGET" "$SHA" 'ukiyo-runner-bot[bot]' false "$TMP/reviews.json" 'needs-rework-x'
expect_gate rework 'rework:labeled' 0 \
  'needs-rework matches case-insensitively among other labels' \
  "$TARGET" "$SHA" 'ukiyo-runner-bot[bot]' false "$TMP/reviews.json" 'bug,Needs-Rework,enhancement'

# --- live GitHub lookups -----------------------------------------------------
mkdir -p "$TMP/bin"
cat > "$TMP/bin/gh" <<'STUB'
#!/usr/bin/env bash
if [ "$1" = api ] && [ "$2" = 'repos/acme/demo/pulls/42' ]; then
  [ -n "${TEST_PR_FAIL:-}" ] && exit 1
  printf '%s\n' "${TEST_PR_JSON}"
  exit 0
fi
if [ "$1" = api ] && [ "$2" = --paginate ] && [ "$3" = 'repos/acme/demo/pulls/42/reviews' ]; then
  [ -n "${TEST_REVIEWS_FAIL:-}" ] && exit 1
  printf '%s\n' "${TEST_REVIEWS:-[]}"
  exit 0
fi
exit 1
STUB
chmod +x "$TMP/bin/gh"

TEST_PR_JSON=$(jq -cn --arg sha "$SHA" \
  '{draft:false,user:{login:"ukiyo-runner-bot[bot]"},head:{sha:$sha}}')
TEST_REVIEWS=$(jq -s '.' <(review_json 'ukiyo-runner-bot[bot]' "$SHA" 'discussion-needed' 0 1 '2026-12-25T10:00:00Z'))
out=$(TEST_PR_JSON="$TEST_PR_JSON" TEST_REVIEWS="$TEST_REVIEWS" PATH="$TMP/bin:$PATH" \
  bash "$GATE" auto-merge-pr "$TARGET") && rc=0 || rc=$?
[ "$out" = 'SKIP:aeon-review:discussion-needed' ] && [ "$rc" -eq 1 ] ||
  fail "live auto-merge-pr: out='$out' rc=$rc"
pass 'live auto-merge-pr blocks discussion-needed at the current head'

out=$(TEST_PR_JSON="$TEST_PR_JSON" TEST_REVIEWS="$TEST_REVIEWS" PATH="$TMP/bin:$PATH" \
  bash "$GATE" rework-pr "$TARGET") && rc=0 || rc=$?
[ "$out" = 'rework:unresolved' ] && [ "$rc" -eq 0 ] ||
  fail "live rework-pr: out='$out' rc=$rc"
pass 'live rework-pr reworks a ukiyo-runner-bot[bot] PR with unresolved findings'

TEST_PR_JSON=$(jq -cn --arg sha "$SHA" \
  '{draft:false,user:{login:"dependabot[bot]"},head:{sha:$sha}}')
out=$(TEST_PR_JSON="$TEST_PR_JSON" TEST_REVIEWS="$TEST_REVIEWS" PATH="$TMP/bin:$PATH" \
  bash "$GATE" rework-pr "$TARGET") && rc=0 || rc=$?
[ "$out" = 'skip:external-bot:dependabot[bot]' ] && [ "$rc" -eq 1 ] ||
  fail "live rework-pr dependabot: out='$out' rc=$rc"
pass 'live rework-pr still skips dependabot[bot]'

TEST_REVIEWS_APPROVED=$(jq -s '.' <(review_json 'ukiyo-runner-bot[bot]' "$SHA" 'approve-ready' 0 0 '2026-12-25T10:00:00Z'))
TEST_PR_JSON=$(jq -cn --arg sha "$SHA" \
  '{draft:false,user:{login:"ukiyo-runner-bot[bot]"},head:{sha:$sha},labels:[{name:"needs-rework"}]}')
out=$(TEST_PR_JSON="$TEST_PR_JSON" TEST_REVIEWS="$TEST_REVIEWS_APPROVED" PATH="$TMP/bin:$PATH" \
  bash "$GATE" rework-pr "$TARGET") && rc=0 || rc=$?
[ "$out" = 'rework:labeled' ] && [ "$rc" -eq 0 ] ||
  fail "live rework-pr labeled: out='$out' rc=$rc"
pass 'live rework-pr reworks a needs-rework-labeled PR that is approve-ready'

TEST_PR_JSON=$(jq -cn --arg sha "$SHA" \
  '{draft:false,user:{login:"dependabot[bot]"},head:{sha:$sha},labels:[{name:"needs-rework"}]}')
out=$(TEST_PR_JSON="$TEST_PR_JSON" TEST_REVIEWS="$TEST_REVIEWS_APPROVED" PATH="$TMP/bin:$PATH" \
  bash "$GATE" rework-pr "$TARGET") && rc=0 || rc=$?
[ "$out" = 'skip:external-bot:dependabot[bot]' ] && [ "$rc" -eq 1 ] ||
  fail "live rework-pr labeled dependabot: out='$out' rc=$rc"
pass 'live rework-pr skips a needs-rework-labeled external-bot PR'

set +e
TEST_PR_FAIL=1 PATH="$TMP/bin:$PATH" bash "$GATE" auto-merge-pr "$TARGET" >/dev/null 2>&1
rc=$?
set -e
[ "$rc" -eq 2 ] || fail "unreadable PR must exit 2, got $rc"
pass 'unreadable PR fails closed'

set +e
TEST_PR_JSON=$(jq -cn --arg sha "$SHA" '{draft:false,user:{login:"ukiyo-runner-bot[bot]"},head:{sha:$sha}}') \
  TEST_REVIEWS_FAIL=1 PATH="$TMP/bin:$PATH" bash "$GATE" auto-merge-pr "$TARGET" >/dev/null 2>&1
rc=$?
set -e
[ "$rc" -eq 2 ] || fail "unreadable reviews must exit 2, got $rc"
pass 'unreadable reviews fail closed'

echo 'aeon-review gate tests passed'
