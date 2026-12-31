#!/usr/bin/env bash
# The handover gates for pr-rework and auto-merge, decided from the labels on the
# PR: needs-rework outranks an approval, handover:disagreement outranks everything,
# a decision only counts while its handover:head:<sha12> names the current head,
# and a PR with no decision at this head is neither merged nor reworked.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
GATE="$ROOT/scripts/aeon-review-gate.sh"
REWORK_SKILL="$ROOT/skills/pr-rework/SKILL.md"
MERGE_SKILL="$ROOT/skills/auto-merge/SKILL.md"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

SHA=0123456789abcdef0123456789abcdef01234567
TARGET=acme/demo#42
HEAD='handover:head:0123456789ab'
OLD_HEAD='handover:head:ffffffffffff'
APPROVED="$HEAD,handover:approved"
REVIEWER=deepseek/deepseek-v4.1-flash
REVIEWER_SLUG=deepseek-deepseek-v4.1-flash

fail() { echo "FAIL - $1" >&2; exit 1; }
pass() { echo "ok   - $1"; }

expect_gate() { # cmd want_out want_rc label args...
  local cmd="$1" want_out="$2" want_rc="$3" label="$4"
  shift 4
  local out rc=0
  out=$(bash "$GATE" "$cmd" "$@") || rc=$?
  [ "$out" = "$want_out" ] && [ "$rc" -eq "$want_rc" ] ||
    fail "$label: out='$out' rc=$rc, want '$want_out' rc=$want_rc"
  pass "$label"
}

# --- the skills read labels, not annotations ---------------------------------
grep -Fq './scripts/aeon-review-gate.sh rework-pr' "$REWORK_SKILL" ||
  fail 'pr-rework skill does not call scripts/aeon-review-gate.sh rework-pr'
grep -Fq './scripts/aeon-review-gate.sh auto-merge-pr' "$MERGE_SKILL" ||
  fail 'auto-merge skill does not call scripts/aeon-review-gate.sh auto-merge-pr'
grep -Fq 'rework:labeled' "$REWORK_SKILL" ||
  fail 'pr-rework skill does not document the rework:labeled gate output'
grep -Fq 'SKIP:handover:' "$MERGE_SKILL" ||
  fail 'auto-merge skill does not report skips as SKIP:handover:<reason>'
grep -Fq 'handover:disagreement' "$MERGE_SKILL" ||
  fail 'auto-merge skill does not name the disagreement veto'
grep -Fq 'handover:disagreement' "$REWORK_SKILL" ||
  fail 'pr-rework skill does not name the disagreement veto'
grep -Fq 'needs-rework' "$REWORK_SKILL" ||
  fail 'pr-rework skill does not document the needs-rework label'
grep -Fq 'ukiyo-runner-bot[bot]' "$REWORK_SKILL" ||
  fail 'pr-rework skill does not name ukiyo-runner-bot[bot] as reworkable'
grep -Fq 'dependabot[bot]' "$REWORK_SKILL" ||
  fail 'pr-rework skill does not name dependabot[bot] as skipped'
grep -Fq './scripts/handover.sh apply' "$REWORK_SKILL" ||
  fail 'pr-rework skill does not reset the labels through the shared writer'
for skill in "$REWORK_SKILL" "$MERGE_SKILL"; do
  if grep -Fq 'aeon-review:' "$skill"; then
    fail "$(basename "$(dirname "$skill")") skill still reads the aeon-review annotation"
  fi
done
if grep -Fq 'rework:unresolved' "$REWORK_SKILL"; then
  fail 'pr-rework skill still documents the retired rework:unresolved token'
fi
if grep -Fq 'Never rework bot-authored PRs' "$REWORK_SKILL"; then
  fail 'pr-rework skill still skips every bot-authored PR'
fi
pass 'skills delegate the handover to the shared label contract'

# --- author classification (unchanged by the label scheme) -------------------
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

# --- auto-merge: only an approval bound to this head is eligible -------------
expect_gate auto-merge 'skip:no-current-decision' 1 \
  'a PR with no decision at the current head is not merged' \
  "$TARGET" "$SHA" 'macmiranda' false ''
expect_gate auto-merge 'eligible' 0 'approved at the current head is mergeable' \
  "$TARGET" "$SHA" 'macmiranda' false "$APPROVED"
expect_gate auto-merge 'skip:no-current-decision' 1 \
  'an approval bound to an older head does not merge the new one' \
  "$TARGET" "$SHA" 'macmiranda' false "$OLD_HEAD,handover:approved"
expect_gate auto-merge 'skip:no-current-decision' 1 \
  'a head label with no approval is not mergeable' \
  "$TARGET" "$SHA" 'macmiranda' false "$HEAD,needs-rework-x"
expect_gate auto-merge 'skip:needs-rework' 1 \
  'needs-rework blocks the merge even over an approval at head' \
  "$TARGET" "$SHA" 'macmiranda' false "$APPROVED,needs-rework"
expect_gate auto-merge 'skip:needs-discussion' 1 \
  'needs-discussion blocks the merge even over an approval at head' \
  "$TARGET" "$SHA" 'macmiranda' false "$APPROVED,needs-discussion"
expect_gate auto-merge 'skip:disagreement' 1 \
  'a disagreement vetoes an approval bound to this head' \
  "$TARGET" "$SHA" 'macmiranda' false "handover:disagreement,$APPROVED"
expect_gate auto-merge 'skip:draft' 1 'a draft is not merged' \
  "$TARGET" "$SHA" 'macmiranda' true "$APPROVED"
expect_gate auto-merge 'skip:external-bot:dependabot[bot]' 1 \
  "dependabot[bot]'s PR is not merged by this skill" \
  "$TARGET" "$SHA" 'dependabot[bot]' false "$APPROVED"
expect_gate auto-merge 'skip:bot-same-model' 1 \
  'a model does not auto-merge the PR it wrote' \
  "$TARGET" "$SHA" 'ukiyo-runner-bot[bot]' false "$APPROVED,handover:model:$REVIEWER_SLUG" "$REVIEWER"
expect_gate auto-merge 'eligible' 0 \
  'a different model writes the PR this one merges' \
  "$TARGET" "$SHA" 'ukiyo-runner-bot[bot]' false "$APPROVED,handover:model:grok-4.7" "$REVIEWER"
expect_gate auto-merge 'skip:needs-rework' 1 \
  'needs-rework matches case-insensitively among other labels' \
  "$TARGET" "$SHA" 'macmiranda' false "bug,Needs-Rework,$APPROVED"

# --- pr-rework: the label asks, the veto stops -------------------------------
expect_gate rework 'skip:no-current-decision' 1 \
  'a PR with no decision at the current head is not reworked' \
  "$TARGET" "$SHA" 'ukiyo-runner-bot[bot]' false ''
expect_gate rework 'rework:labeled' 0 \
  'needs-rework with no head label is an operator ask and is reworked' \
  "$TARGET" "$SHA" 'ukiyo-runner-bot[bot]' false 'needs-rework'
expect_gate rework 'rework:labeled' 0 \
  'needs-rework overrides an approval at head' \
  "$TARGET" "$SHA" 'ukiyo-runner-bot[bot]' false "$APPROVED,needs-rework"
expect_gate rework 'rework:labeled' 0 \
  'needs-rework on a human PR is reworked' \
  "$TARGET" "$SHA" 'macmiranda' false 'needs-rework'
expect_gate rework 'rework:labeled' 0 \
  'needs-rework matches case-insensitively among other labels' \
  "$TARGET" "$SHA" 'macmiranda' false 'bug,Needs-Rework,enhancement'
expect_gate rework 'skip:no-current-decision' 1 \
  'needs-rework-x does not match the needs-rework label' \
  "$TARGET" "$SHA" 'ukiyo-runner-bot[bot]' false 'needs-rework-x'
expect_gate rework 'skip:disagreement' 1 \
  'a disagreement stops the rework, needs-rework label or not' \
  "$TARGET" "$SHA" 'ukiyo-runner-bot[bot]' false 'needs-rework,handover:disagreement'
expect_gate rework 'skip:draft' 1 \
  'a draft is not reworked, needs-rework label or not' \
  "$TARGET" "$SHA" 'ukiyo-runner-bot[bot]' true 'needs-rework'
expect_gate rework 'skip:external-bot:dependabot[bot]' 1 \
  'needs-rework does not override the external-bot skip' \
  "$TARGET" "$SHA" 'dependabot[bot]' false 'needs-rework'
expect_gate rework 'skip:discussion' 1 \
  'needs-discussion is for a human, not an auto-fix' \
  "$TARGET" "$SHA" 'ukiyo-runner-bot[bot]' false "$HEAD,needs-discussion"
expect_gate rework 'skip:approve-ready' 1 \
  'a PR already approved at this head is not reworked' \
  "$TARGET" "$SHA" 'ukiyo-runner-bot[bot]' false "$APPROVED"
expect_gate rework 'skip:no-current-decision' 1 \
  'an approval bound to an older head does not make the new head reworkable' \
  "$TARGET" "$SHA" 'ukiyo-runner-bot[bot]' false "$OLD_HEAD,handover:approved"

# --- live GitHub lookups -----------------------------------------------------
mkdir -p "$TMP/bin"
cat > "$TMP/bin/gh" <<'STUB'
#!/usr/bin/env bash
if [ "$1" = api ] && [ "$2" = 'repos/acme/demo/pulls/42' ]; then
  [ -n "${TEST_PR_FAIL:-}" ] && exit 1
  printf '%s\n' "${TEST_PR_JSON}"
  exit 0
fi
if [ "$1" = api ] && [ "$2" = 'repos/acme/demo/issues/42/labels?per_page=100' ]; then
  [ -n "${TEST_LABELS_FAIL:-}" ] && exit 1
  printf '%s\n' "${TEST_LABELS-}"
  exit 0
fi
exit 1
STUB
chmod +x "$TMP/bin/gh"

live() { # label want_out want_rc pr-json args...
  local label="$1" want_out="$2" want_rc="$3" labels_json="$4"
  shift 4
  local out rc=0
  out=$(TEST_PR_JSON="$labels_json" PATH="$TMP/bin:$PATH" AEON_MODEL="$REVIEWER" \
    bash "$GATE" "$@") || rc=$?
  [ "$out" = "$want_out" ] && [ "$rc" -eq "$want_rc" ] ||
    fail "live $label: out='$out' rc=$rc, want '$want_out' rc=$want_rc"
  pass "live $label"
}

pr_json() { # author labels...
  local author="$1"
  shift
  local names='[]'
  [ "$#" -gt 0 ] && names="$(printf '%s\n' "$@" | jq -R . | jq -s '[.[] | {name:.}]')"
  jq -cn --arg sha "$SHA" --arg login "$author" --argjson labels "$names" \
    '{draft:false,user:{login:$login},head:{sha:$sha},labels:$labels}'
}

live 'auto-merge-pr blocks a needs-rework label over an approval' skip:needs-rework 1 \
  "$(pr_json 'ukiyo-runner-bot[bot]' 'needs-rework' 'handover:approved' "$HEAD")" \
  auto-merge-pr "$TARGET"
live 'auto-merge-pr merges an approval bound to the current head' eligible 0 \
  "$(pr_json 'macmiranda' 'handover:approved' "$HEAD")" \
  auto-merge-pr "$TARGET"
live 'auto-merge-pr refuses a PR with no decision at this head' skip:no-current-decision 1 \
  "$(pr_json 'macmiranda' 'handover:approved' "$OLD_HEAD")" \
  auto-merge-pr "$TARGET"
live 'auto-merge-pr honours a disagreement veto' skip:disagreement 1 \
  "$(pr_json 'macmiranda' 'handover:disagreement' 'handover:approved' "$HEAD")" \
  auto-merge-pr "$TARGET"
live 'rework-pr reworks a needs-rework PR that is approve-ready' rework:labeled 0 \
  "$(pr_json 'ukiyo-runner-bot[bot]' 'needs-rework' 'handover:approved' "$HEAD")" \
  rework-pr "$TARGET"
live 'rework-pr still skips dependabot[bot]' skip:external-bot:dependabot[bot] 1 \
  "$(pr_json 'dependabot[bot]' 'needs-rework')" \
  rework-pr "$TARGET"
live 'rework-pr skips a PR with no decision at this head' skip:no-current-decision 1 \
  "$(pr_json 'ukiyo-runner-bot[bot]')" \
  rework-pr "$TARGET"
live 'review-pr reports the reason it reviews' review:bot-unknown-model 0 \
  "$(pr_json 'ukiyo-runner-bot[bot]')" \
  review-pr "$TARGET"
live 'review-pr skips a PR this model already wrote' skip:bot-same-model 1 \
  "$(pr_json 'ukiyo-runner-bot[bot]' "handover:model:$REVIEWER_SLUG")" \
  review-pr "$TARGET"

two_labels=$(printf 'handover:approved\n%s' "$HEAD")
out=$(TEST_LABELS="$two_labels" PATH="$TMP/bin:$PATH" \
  bash "$GATE" labels "$TARGET") || fail 'labels lookup failed'
[ "$out" = "handover:approved,$HEAD" ] || fail "labels csv: got '$out'"
pass 'the labels subcommand prints the PR labels as a csv'

set +e
TEST_LABELS_FAIL=1 PATH="$TMP/bin:$PATH" bash "$GATE" labels "$TARGET" >/dev/null 2>&1
rc=$?
set -e
[ "$rc" -eq 2 ] || fail "unreadable labels must exit 2, got $rc"
pass 'unreadable labels fail closed instead of reporting an empty set'

set +e
TEST_PR_FAIL=1 PATH="$TMP/bin:$PATH" bash "$GATE" auto-merge-pr "$TARGET" >/dev/null 2>&1
rc=$?
set -e
[ "$rc" -eq 2 ] || fail "unreadable PR must exit 2, got $rc"
pass 'an unreadable PR fails closed instead of merging blind'

echo 'aeon-review gate tests passed'
