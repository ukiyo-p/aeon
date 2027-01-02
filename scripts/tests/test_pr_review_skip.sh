#!/usr/bin/env bash
# pr-review skip rules: a bot PR is not reviewed by the model that wrote it, and
# a head already reviewed is skipped until the SHA changes.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
SKIP="$ROOT/scripts/pr-review-skip.sh"
SKILL="$ROOT/skills/pr-review/SKILL.md"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

SHA=0123456789abcdef0123456789abcdef01234567
HEAD=true
NEXT=ffffffffffffffffffffffffffffffffffffffff
OLD_HEAD=false
TARGET=acme/demo#42
REVIEWER=deepseek/deepseek-v4.1-flash
REVIEWER_SLUG=deepseek-deepseek-v4.1-flash

fail() { echo "FAIL - $1" >&2; exit 1; }
pass() { echo "ok   - $1"; }

expect_model() { # want_out want_rc author labels reviewer label
  local want_out="$1" want_rc="$2" author="$3" labels="$4" reviewer="$5" label="$6"
  local out rc=0
  out=$(AEON_MODEL="$reviewer" bash "$SKIP" model "$author" "$labels") || rc=$?
  [ "$out" = "$want_out" ] && [ "$rc" -eq "$want_rc" ] ||
    fail "$label: out='$out' rc=$rc, want '$want_out' rc=$want_rc"
  pass "$label"
}

expect_decide() { # want_out want_rc author draft labels sha label
  local want_out="$1" want_rc="$2" author="$3" draft="$4" labels="$5" sha="$6" label="$7"
  local out rc=0 reviewed=false
  # labels "true" means this head is reviewed; a push ($NEXT) never is.
  [ "$labels" = true ] && [ "$sha" = "$SHA" ] && reviewed=true
  case "$labels" in true|false) labels='' ;; esac
  out=$(AEON_MODEL="$REVIEWER" bash "$SKIP" decide "$TARGET" "$reviewed" "$author" "$draft" "$labels" none 0 "$REVIEWER") || rc=$?
  [ "$out" = "$want_out" ] && [ "$rc" -eq "$want_rc" ] ||
    fail "$label: out='$out' rc=$rc, want '$want_out' rc=$want_rc"
  pass "$label"
}

# --- the skill reads labels, not annotations ---------------------------------
grep -Fq './scripts/pr-review-skip.sh decide-pr' "$SKILL" ||
  fail 'pr-review skill does not call scripts/pr-review-skip.sh decide-pr'
grep -Fq 'bot-unknown-model' "$SKILL" ||
  fail 'pr-review skill dropped the bot-unknown-model review path'
grep -Fq 'feature:model' "$SKILL" ||
  fail 'pr-review skill does not name the feature:model label'
grep -Fq 'skip:duplicate-sha' "$SKILL" ||
  fail 'pr-review skill does not document the head-bound duplicate skip'
if grep -Fq 'aeon-model' "$SKILL"; then
  fail 'pr-review skill still reads the hidden aeon-model annotation'
fi
if grep -Fq 'aeon-review' "$SKILL"; then
  fail 'pr-review skill still reads the hidden aeon-review annotation'
fi
if grep -Fq 'its model is unknown' "$SKILL"; then
  fail 'pr-review skill still skips unknown-model bot PRs'
fi
pass 'skill delegates the model and head checks to the label contract'

# --- model check -------------------------------------------------------------
expect_model 'review:human' 0 'macmiranda' '' "$REVIEWER" 'human PRs are reviewable'
expect_model 'review:human' 0 'macmiranda' "feature:model:$REVIEWER_SLUG" "$REVIEWER" \
  'a human author is never same-model skipped'
expect_model 'review:bot-unknown-model' 0 'ukiyo-runner-bot[bot]' '' "$REVIEWER" \
  'an unlabelled bot PR is reviewable'
expect_model 'review:bot-different-model' 0 'ukiyo-runner-bot[bot]' 'feature:model:grok-4.7' "$REVIEWER" \
  'different-model bot PR is reviewable'
expect_model 'skip:bot-same-model' 1 'ukiyo-runner-bot[bot]' "feature:model:$REVIEWER_SLUG" "$REVIEWER" \
  'same-model bot PR is skipped'
expect_model 'skip:bot-same-model' 1 'aeonframework' "PR-REWORK:MODEL:$REVIEWER_SLUG" "$REVIEWER" \
  'labels are matched case-insensitively'
expect_model 'review:bot-unknown-model' 0 'ukiyo-runner-bot[bot]' "pr-review:model:$REVIEWER_SLUG" "$REVIEWER" \
  'the reviewer namespace does not count as authorship'
expect_model 'review:bot-different-model' 0 'ukiyo-runner-bot[bot]' 'feature:model:grok-4.7' '' \
  'an empty reviewer model cannot match'

# An explicit reviewer argument wins over AEON_MODEL.
out=$(AEON_MODEL="$REVIEWER" bash "$SKIP" model 'ukiyo-runner-bot[bot]' 'feature:model:grok-4.7' 'grok-4.7') && rc=0 || rc=$?
[ "$out" = 'skip:bot-same-model' ] && [ "$rc" -eq 1 ] ||
  fail "explicit reviewer override: out='$out' rc=$rc"
pass 'explicit reviewer model overrides AEON_MODEL'

# --- head check --------------------------------------------------------------
expect_decide 'review:bot-unknown-model' 0 'ukiyo-runner-bot[bot]' false '' "$SHA" \
  'an unreviewed bot PR is reviewed'
expect_decide 'skip:duplicate-sha' 1 'macmiranda' false "$HEAD" "$SHA" \
  'a PR already reviewed at this head is skipped'
expect_decide 'review:human' 0 'macmiranda' false "$OLD_HEAD" "$SHA" \
  'a review of an older head does not skip the new one'
expect_decide 'review:human' 0 'macmiranda' false "$HEAD" "$NEXT" \
  'a push makes the PR reviewable again'
expect_decide 'skip:bot-same-model' 1 'ukiyo-runner-bot[bot]' false "feature:model:$REVIEWER_SLUG" "$SHA" \
  'same-model bot PR skips before the head check'

# --- live decision -----------------------------------------------------------
mkdir -p "$TMP/bin"
cat > "$TMP/bin/gh" <<'STUB'
#!/usr/bin/env bash
if [ "$1" = api ] && [ "$2" = 'repos/acme/demo/pulls/42' ]; then
  [ -n "${TEST_PR_FAIL:-}" ] && exit 1
  printf '%s\n' "${TEST_PR_JSON}"
  exit 0
fi
if [ "$1" = api ] && [ "$2" = --paginate ]; then echo '[]'; exit 0; fi
if [ "$1" = api ] && [ "$2" = graphql ]; then
  echo '{"data":{"repository":{"pullRequest":{"reviewThreads":{"pageInfo":{"hasNextPage":false},"nodes":[]}}}}}'
  exit 0
fi
exit 1
STUB
chmod +x "$TMP/bin/gh"

TEST_PR_JSON=$(jq -cn --arg sha "$SHA" \
  '{draft:false,user:{login:"ukiyo-runner-bot[bot]"},head:{sha:$sha},labels:[{name:"feature:model:grok-4.7"}]}')
out=$(TEST_PR_JSON="$TEST_PR_JSON" PATH="$TMP/bin:$PATH" AEON_MODEL="$REVIEWER" \
  bash "$SKIP" decide-pr "$TARGET") && rc=0 || rc=$?
[ "$out" = 'review:bot-different-model' ] && [ "$rc" -eq 0 ] ||
  fail "live decide-pr: out='$out' rc=$rc"
pass 'live decide-pr reads the head, author, draft and labels from GitHub'

TEST_PR_JSON=$(jq -cn --arg sha "$SHA" \
  "{draft:false,user:{login:\"ukiyo-runner-bot[bot]\"},head:{sha:\$sha},labels:[{name:\"feature:model:$REVIEWER_SLUG\"}]}")
out=$(TEST_PR_JSON="$TEST_PR_JSON" PATH="$TMP/bin:$PATH" AEON_MODEL="$REVIEWER" \
  bash "$SKIP" decide-pr "$TARGET") && rc=0 || rc=$?
[ "$out" = 'skip:bot-same-model' ] && [ "$rc" -eq 1 ] ||
  fail "live decide-pr same model: out='$out' rc=$rc"
pass 'live decide-pr skips a PR this model already produced'

TEST_PR_JSON=$(jq -cn --arg sha "$SHA" --arg body $'text\n\n<!-- aeon-model:'"$REVIEWER"' -->\n' \
  '{draft:false,user:{login:"ukiyo-runner-bot[bot]"},head:{sha:$sha},labels:[],body:$body}')
out=$(TEST_PR_JSON="$TEST_PR_JSON" PATH="$TMP/bin:$PATH" AEON_MODEL="$REVIEWER" \
  bash "$SKIP" decide-pr "$TARGET") && rc=0 || rc=$?
[ "$out" = 'review:bot-unknown-model' ] && [ "$rc" -eq 0 ] ||
  fail "old body marker: out='$out' rc=$rc"
pass 'an old body marker no longer names the authoring model'

set +e
out=$(TEST_PR_FAIL=1 PATH="$TMP/bin:$PATH" AEON_MODEL="$REVIEWER" \
  bash "$SKIP" decide-pr "$TARGET" 2>/dev/null)
rc=$?
set -e
[ "$rc" -eq 2 ] || fail "unreadable PR must exit 2, got $rc"
pass 'an unreadable PR fails closed instead of reviewing blind'

echo 'pr-review skip tests passed'
