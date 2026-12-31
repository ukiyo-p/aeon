#!/usr/bin/env bash
# pr-review skip rules, read off the PR's handover labels: a same-model bot PR
# skips, unknown- and different-model bot PRs are reviewable, and a head that
# already carries a decision skips until the SHA changes.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
SKIP="$ROOT/scripts/pr-review-skip.sh"
SKILL="$ROOT/skills/pr-review/SKILL.md"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

SHA=0123456789abcdef0123456789abcdef01234567
HEAD="handover:head:0123456789ab"
NEXT=ffffffffffffffffffffffffffffffffffffffff
OLD_HEAD='handover:head:ffffffffffff'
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
  local out rc=0
  out=$(AEON_MODEL="$REVIEWER" bash "$SKIP" decide "$TARGET" "$sha" "$author" "$draft" "$labels" "$REVIEWER") || rc=$?
  [ "$out" = "$want_out" ] && [ "$rc" -eq "$want_rc" ] ||
    fail "$label: out='$out' rc=$rc, want '$want_out' rc=$want_rc"
  pass "$label"
}

# --- the skill reads labels, not annotations ---------------------------------
grep -Fq './scripts/pr-review-skip.sh decide-pr' "$SKILL" ||
  fail 'pr-review skill does not call scripts/pr-review-skip.sh decide-pr'
grep -Fq 'bot-unknown-model' "$SKILL" ||
  fail 'pr-review skill dropped the bot-unknown-model review path'
grep -Fq 'handover:model:' "$SKILL" ||
  fail 'pr-review skill does not name the handover:model label'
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
expect_model 'review:human' 0 'macmiranda' "handover:model:$REVIEWER_SLUG" "$REVIEWER" \
  'a human author is never same-model skipped'
expect_model 'review:bot-unknown-model' 0 'ukiyo-runner-bot[bot]' '' "$REVIEWER" \
  'an unlabelled bot PR is reviewable'
expect_model 'review:bot-unknown-model' 0 'dependabot[bot]' '' "$REVIEWER" \
  'dependabot PR with no model label is reviewable'
expect_model 'review:bot-unknown-model' 0 'aeonframework' '' "$REVIEWER" \
  'aeonframework PR with no model label is reviewable'
expect_model 'review:bot-different-model' 0 'ukiyo-runner-bot[bot]' 'handover:model:grok-4.7' "$REVIEWER" \
  'different-model bot PR is reviewable'
expect_model 'skip:bot-same-model' 1 'ukiyo-runner-bot[bot]' "handover:model:$REVIEWER_SLUG" "$REVIEWER" \
  'same-model bot PR is skipped'
expect_model 'skip:bot-same-model' 1 'aeonframework' "handover:model:$REVIEWER_SLUG" "$REVIEWER" \
  'same-model aeonframework PR is skipped'
expect_model 'skip:bot-same-model' 1 'ukiyo-runner-bot[bot]' 'handover:skip-same-model' "$REVIEWER" \
  'the skip-same-model label stands on its own'
expect_model 'review:bot-different-model' 0 'ukiyo-runner-bot[bot]' 'HANDOVER:MODEL:GROK-4.7' "$REVIEWER" \
  'labels are matched case-insensitively'
expect_model 'review:bot-unknown-model' 0 'ukiyo-runner-bot[bot]' 'handover:model:' "$REVIEWER" \
  'an empty recorded model is treated as unknown and reviewable'
expect_model 'review:bot-different-model' 0 'ukiyo-runner-bot[bot]' 'handover:model:grok-4.7' '' \
  'an empty reviewer model cannot match a recorded model'
expect_model 'review:bot-unknown-model' 0 'ukiyo-runner-bot[bot]' '' '' \
  'an empty reviewer model still reviews an unlabelled bot PR'

# An explicit reviewer argument wins over AEON_MODEL.
out=$(AEON_MODEL="$REVIEWER" bash "$SKIP" model 'ukiyo-runner-bot[bot]' 'handover:model:grok-4.7' 'grok-4.7') && rc=0 || rc=$?
[ "$out" = 'skip:bot-same-model' ] && [ "$rc" -eq 1 ] ||
  fail "explicit reviewer override: out='$out' rc=$rc"
pass 'explicit reviewer model overrides AEON_MODEL'

# --- head check --------------------------------------------------------------
expect_decide 'review:bot-unknown-model' 0 'ukiyo-runner-bot[bot]' false '' "$SHA" \
  'unknown-model bot PR with no decision is reviewed'
expect_decide 'skip:duplicate-sha' 1 'ukiyo-runner-bot[bot]' false "$HEAD,handover:approved" "$SHA" \
  'unknown-model bot PR already decided at this head is skipped'
expect_decide 'review:bot-unknown-model' 0 'ukiyo-runner-bot[bot]' false "$OLD_HEAD,handover:approved" "$SHA" \
  'a decision bound to an older head does not skip the new one'
expect_decide 'skip:duplicate-sha' 1 'ukiyo-runner-bot[bot]' false "$HEAD,handover:skip-duplicate-sha" "$SHA" \
  'a recorded duplicate-sha skip is not re-reviewed'
expect_decide 'review:bot-different-model' 0 'ukiyo-runner-bot[bot]' false 'handover:model:grok-4.7' "$SHA" \
  'different-model bot PR with no decision is reviewed'
expect_decide 'skip:bot-same-model' 1 'ukiyo-runner-bot[bot]' false "handover:model:$REVIEWER_SLUG" "$SHA" \
  'same-model bot PR skips before the head check'
expect_decide 'skip:duplicate-sha' 1 'macmiranda' false "$HEAD,handover:approved" "$SHA" \
  'human PR already decided at this head is skipped'
expect_decide 'review:human' 0 'macmiranda' false '' "$NEXT" \
  'human PR is reviewed again after the head SHA changes'
expect_decide 'skip:disagreement' 1 'macmiranda' false "handover:disagreement,$HEAD,handover:approved" "$SHA" \
  'a participant veto stops the review even at an approved head'

# --- live decision -----------------------------------------------------------
mkdir -p "$TMP/bin"
cat > "$TMP/bin/gh" <<'STUB'
#!/usr/bin/env bash
if [ "$1" = api ] && [ "$2" = 'repos/acme/demo/pulls/42' ]; then
  [ -n "${TEST_PR_FAIL:-}" ] && exit 1
  printf '%s\n' "${TEST_PR_JSON}"
  exit 0
fi
exit 1
STUB
chmod +x "$TMP/bin/gh"

TEST_PR_JSON=$(jq -cn --arg sha "$SHA" \
  '{draft:false,user:{login:"ukiyo-runner-bot[bot]"},head:{sha:$sha},labels:[{name:"handover:model:grok-4.7"}]}')
out=$(TEST_PR_JSON="$TEST_PR_JSON" PATH="$TMP/bin:$PATH" AEON_MODEL="$REVIEWER" \
  bash "$SKIP" decide-pr "$TARGET") && rc=0 || rc=$?
[ "$out" = 'review:bot-different-model' ] && [ "$rc" -eq 0 ] ||
  fail "live decide-pr: out='$out' rc=$rc"
pass 'live decide-pr reads the head, author, draft and labels from GitHub'

TEST_PR_JSON=$(jq -cn --arg sha "$SHA" \
  "{draft:false,user:{login:\"ukiyo-runner-bot[bot]\"},head:{sha:\$sha},labels:[{name:\"handover:model:$REVIEWER_SLUG\"}]}")
out=$(TEST_PR_JSON="$TEST_PR_JSON" PATH="$TMP/bin:$PATH" AEON_MODEL="$REVIEWER" \
  bash "$SKIP" decide-pr "$TARGET") && rc=0 || rc=$?
[ "$out" = 'skip:bot-same-model' ] && [ "$rc" -eq 1 ] ||
  fail "live decide-pr same model: out='$out' rc=$rc"
pass 'live decide-pr skips a PR this model already produced'

set +e
out=$(TEST_PR_FAIL=1 PATH="$TMP/bin:$PATH" AEON_MODEL="$REVIEWER" \
  bash "$SKIP" decide-pr "$TARGET" 2>/dev/null)
rc=$?
set -e
[ "$rc" -eq 2 ] || fail "unreadable PR must exit 2, got $rc"
pass 'an unreadable PR fails closed instead of reviewing blind'

echo 'pr-review skip tests passed'
