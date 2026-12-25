#!/usr/bin/env bash
# pr-review skip rules: same-model bot PRs skip; unknown and different-model
# bot PRs are reviewable; a receipt at the current head skips until the SHA
# changes, including for unknown-model PRs.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
SKIP="$ROOT/scripts/pr-review-skip.sh"
SKILL="$ROOT/skills/pr-review/SKILL.md"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

SHA=0123456789abcdef0123456789abcdef01234567
NEXT=ffffffffffffffffffffffffffffffffffffffff
TARGET=acme/demo#42
REVIEWER=deepseek/deepseek-v4.1-flash

fail() { echo "FAIL - $1" >&2; exit 1; }
pass() { echo "ok   - $1"; }

write_body() {
  printf '%s\n' "$@" > "$TMP/body.md"
}

expect_model() {
  local want_out="$1" want_rc="$2" author="$3" reviewer="$4" label="$5"
  local out rc=0
  out=$(AEON_MODEL="$reviewer" bash "$SKIP" model "$author" "$TMP/body.md") || rc=$?
  [ "$out" = "$want_out" ] && [ "$rc" -eq "$want_rc" ] ||
    fail "$label: out='$out' rc=$rc, want '$want_out' rc=$want_rc"
  pass "$label"
}

# --- skill contract ----------------------------------------------------------
grep -Fq './scripts/pr-review-skip.sh decide' "$SKILL" ||
  fail 'pr-review skill does not call scripts/pr-review-skip.sh decide'
grep -Fq 'bot-unknown-model' "$SKILL" ||
  fail 'pr-review skill dropped the bot-unknown-model review path'
if grep -Fq 'its model is unknown' "$SKILL"; then
  fail 'pr-review skill still skips unknown-model bot PRs'
fi
if grep -Fq 'unknown z2' "$SKILL"; then
  fail 'pr-review notify summary still counts unknown-model skips'
fi
pass 'skill delegates model and SHA skips to the helper'

# --- model check -------------------------------------------------------------
write_body 'human change'
expect_model 'review:human' 0 'macmiranda' "$REVIEWER" 'human PRs are reviewable'

write_body 'bot change with no model marker'
expect_model 'review:bot-unknown-model' 0 'ukiyo-runner-bot[bot]' "$REVIEWER" \
  'unmarked bot PR is reviewable'
expect_model 'review:bot-unknown-model' 0 'dependabot[bot]' "$REVIEWER" \
  'dependabot PR with no marker is reviewable'
expect_model 'review:bot-unknown-model' 0 'aeonframework' "$REVIEWER" \
  'aeonframework PR with no marker is reviewable'

write_body 'built by grok' '<!-- aeon-model:grok-4.7 -->'
expect_model 'review:bot-different-model' 0 'ukiyo-runner-bot[bot]' "$REVIEWER" \
  'different-model bot PR is reviewable'

write_body 'built by deepseek' "<!-- aeon-model:$REVIEWER -->"
expect_model 'skip:bot-same-model' 1 'ukiyo-runner-bot[bot]' "$REVIEWER" \
  'same-model bot PR is skipped'
expect_model 'skip:bot-same-model' 1 'aeonframework' "$REVIEWER" \
  'same-model aeonframework PR is skipped'

write_body 'marker with spaces' '<!-- aeon-model: grok-4.7 -->'
expect_model 'review:bot-different-model' 0 'ukiyo-runner-bot[bot]' "$REVIEWER" \
  'spaced model marker still counts as recorded'

write_body 'empty marker' '<!-- aeon-model: -->'
expect_model 'review:bot-unknown-model' 0 'ukiyo-runner-bot[bot]' "$REVIEWER" \
  'empty model marker is treated as unknown and reviewable'

write_body 'marked grok' '<!-- aeon-model:grok-4.7 -->'
expect_model 'review:bot-different-model' 0 'ukiyo-runner-bot[bot]' '' \
  'empty reviewer model cannot match a recorded model'
write_body 'unmarked'
expect_model 'review:bot-unknown-model' 0 'ukiyo-runner-bot[bot]' '' \
  'empty reviewer model still reviews an unmarked bot PR'
write_body 'same id as empty?' '<!-- aeon-model: -->'
expect_model 'review:bot-unknown-model' 0 'ukiyo-runner-bot[bot]' '' \
  'empty recorded model does not match an empty reviewer model'

# An explicit reviewer argument wins over AEON_MODEL.
write_body 'built by grok' '<!-- aeon-model:grok-4.7 -->'
out=$(AEON_MODEL="$REVIEWER" bash "$SKIP" model 'ukiyo-runner-bot[bot]' "$TMP/body.md" 'grok-4.7') && rc=0 || rc=$?
[ "$out" = 'skip:bot-same-model' ] && [ "$rc" -eq 1 ] ||
  fail "explicit reviewer override: out='$out' rc=$rc"
pass 'explicit reviewer model overrides AEON_MODEL'

# --- SHA / unchanged-code check ---------------------------------------------
mkdir -p "$TMP/bin"
cat > "$TMP/bin/gh" <<'STUB'
#!/usr/bin/env bash
if [ "$1 $2" = 'api user' ]; then
  printf '%s\n' aeonframework
  exit 0
fi
if [ "$1" = api ] && [ "$2" = --paginate ] && [ "$3" = 'repos/acme/demo/pulls/42/reviews' ]; then
  [ -n "${TEST_REVIEWS_FAIL:-}" ] && exit 1
  if [ -n "${TEST_REVIEWS:-}" ]; then printf '%s\n' "$TEST_REVIEWS"; exit 0; fi
  printf '%s\n' '[]'
  exit 0
fi
exit 1
STUB
chmod +x "$TMP/bin/gh"

receipt_at() {
  local sha="$1"
  printf '[{"user":{"login":"aeonframework"},"commit_id":"%s","body":"<!-- aeon-review:{\\"schema\\":1,\\"target\\":\\"acme/demo#42\\",\\"sha\\":\\"%s\\",\\"verdict\\":\\"approve-ready\\",\\"critical\\":0,\\"issues\\":0} -->"}]' "$sha" "$sha"
}

expect_decide() {
  local want_out="$1" want_rc="$2" author="$3" sha="$4" label="$5"
  local out rc=0
  out=$(PATH="$TMP/bin:$PATH" AEON_MODEL="$REVIEWER" \
    bash "$SKIP" decide "$TARGET" "$sha" "$author" "$TMP/body.md") || rc=$?
  [ "$out" = "$want_out" ] && [ "$rc" -eq "$want_rc" ] ||
    fail "$label: out='$out' rc=$rc, want '$want_out' rc=$want_rc"
  pass "$label"
}

write_body 'unmarked bot PR'
TEST_REVIEWS='[]' expect_decide 'review:bot-unknown-model' 0 'ukiyo-runner-bot[bot]' "$SHA" \
  'unknown-model bot PR with no receipt is reviewed'

TEST_REVIEWS=$(receipt_at "$SHA") expect_decide 'skip:dup-SHA' 1 'ukiyo-runner-bot[bot]' "$SHA" \
  'unknown-model bot PR already reviewed at this head is skipped'

TEST_REVIEWS=$(receipt_at "$SHA") expect_decide 'review:bot-unknown-model' 0 'ukiyo-runner-bot[bot]' "$NEXT" \
  'unknown-model bot PR is reviewed again after the head SHA changes'

write_body 'built by grok' '<!-- aeon-model:grok-4.7 -->'
TEST_REVIEWS='[]' expect_decide 'review:bot-different-model' 0 'ukiyo-runner-bot[bot]' "$SHA" \
  'different-model bot PR with no receipt is reviewed'
TEST_REVIEWS=$(receipt_at "$SHA") expect_decide 'skip:dup-SHA' 1 'ukiyo-runner-bot[bot]' "$SHA" \
  'different-model bot PR already reviewed at this head is skipped'
TEST_REVIEWS=$(receipt_at "$SHA") expect_decide 'review:bot-different-model' 0 'ukiyo-runner-bot[bot]' "$NEXT" \
  'different-model bot PR is reviewed again after the head SHA changes'

write_body 'built by deepseek' "<!-- aeon-model:$REVIEWER -->"
TEST_REVIEWS='[]' expect_decide 'skip:bot-same-model' 1 'ukiyo-runner-bot[bot]' "$SHA" \
  'same-model bot PR skips before the SHA check'

write_body 'human change'
TEST_REVIEWS=$(receipt_at "$SHA") expect_decide 'skip:dup-SHA' 1 'macmiranda' "$SHA" \
  'human PR already reviewed at this head is skipped'
TEST_REVIEWS=$(receipt_at "$SHA") expect_decide 'review:human' 0 'macmiranda' "$NEXT" \
  'human PR is reviewed again after the head SHA changes'

set +e
out=$(TEST_REVIEWS_FAIL=1 PATH="$TMP/bin:$PATH" AEON_MODEL="$REVIEWER" \
  bash "$SKIP" decide "$TARGET" "$SHA" 'macmiranda' "$TMP/body.md" 2>/dev/null)
rc=$?
set -e
[ "$out" = 'skip:review-check-unavailable' ] && [ "$rc" -eq 2 ] ||
  fail "unreadable reviews: out='$out' rc=$rc"
pass 'unreadable reviews skip as review-check-unavailable'

echo 'pr-review skip tests passed'
