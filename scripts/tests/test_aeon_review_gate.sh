#!/usr/bin/env bash
# The CLI around the table in handover.sh for pr-rework and auto-merge: skill
# wiring, author classes, and live lookups of labels, reviews and threads.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
GATE="$ROOT/scripts/aeon-review-gate.sh"
REWORK_SKILL="$ROOT/skills/pr-rework/SKILL.md"
MERGE_SKILL="$ROOT/skills/auto-merge/SKILL.md"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

SHA=0123456789abcdef0123456789abcdef01234567
TARGET=acme/demo#42
SEEN=pr-review:model:grok-4.7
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
grep -Fq 'unresolved' "$MERGE_SKILL" ||
  fail 'auto-merge skill does not name the unresolved-thread block'
grep -Fq 'rework:blocked' "$REWORK_SKILL" ||
  fail 'pr-rework skill does not document rework:blocked'
grep -Fq 'needs-rework' "$REWORK_SKILL" ||
  fail 'pr-rework skill does not document the needs-rework label'
grep -Fq 'ukiyo-runner-bot[bot]' "$REWORK_SKILL" ||
  fail 'pr-rework skill does not name ukiyo-runner-bot[bot] as reworkable'
grep -Fq 'dependabot[bot]' "$REWORK_SKILL" ||
  fail 'pr-rework skill does not name dependabot[bot] as skipped'
grep -Fq './scripts/handover.sh record' "$REWORK_SKILL" ||
  fail 'pr-rework skill does not record through the shared writer'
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
expect_gate rework-author 'rework:agent-bot' 0 'ukiyo-runner[bot] is an agent identity' \
  'ukiyo-runner[bot]'
expect_gate rework-author 'rework:agent-bot' 0 'app/ukiyo-runner is an agent identity' \
  'app/ukiyo-runner'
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
if [ "$1" = api ] && [ "$2" = --paginate ]; then
  [ -n "${TEST_REVIEWS_FAIL:-}" ] && exit 1
  printf '%s\n' "${TEST_REVIEWS:-[]}"
  exit 0
fi
if [ "$1" = api ] && [ "$2" = graphql ]; then
  [ -n "${TEST_THREADS_FAIL:-}" ] && exit 1
  nodes=${TEST_NODES:-[]}
  printf '{"data":{"repository":{"pullRequest":{"reviewThreads":{"pageInfo":{"hasNextPage":false},"nodes":%s}}}}}\n' "$nodes"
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

approval=$(jq -cn --arg sha "$SHA" \
  '[{user:{login:"macmiranda"},author_association:"MEMBER",state:"APPROVED",submitted_at:"1",commit_id:$sha}]')
approval=$(jq -c '.[0].body="**Verdict**: approve-ready"' <<<"$approval")
export TEST_REVIEWS="$approval"
live 'auto-merge-pr merges an approved, reviewed head' eligible 0 \
  "$(pr_json 'macmiranda' "$SEEN")" auto-merge-pr "$TARGET"
TEST_REVIEWS='[]' live 'auto-merge-pr refuses a PR with no review at this head' skip:no-current-decision 1 \
  "$(pr_json 'macmiranda')" auto-merge-pr "$TARGET"
live 'auto-merge-pr blocks a needs-rework label over an approval' skip:needs-rework 1 \
  "$(pr_json 'macmiranda' "$SEEN" needs-rework)" auto-merge-pr "$TARGET"
TEST_NODES='[{"isResolved":false}]' live 'auto-merge-pr blocks on an unresolved thread' skip:blocked 1 \
  "$(pr_json 'macmiranda' "$SEEN")" auto-merge-pr "$TARGET"
live 'rework-pr skips an approved head' skip:approve-ready 1 \
  "$(pr_json 'ukiyo-runner-bot[bot]' "$SEEN")" rework-pr "$TARGET"
live 'rework-pr still skips dependabot[bot]' 'skip:external-bot:dependabot[bot]' 1 \
  "$(pr_json 'dependabot[bot]' 'needs-rework')" rework-pr "$TARGET"
live 'review-pr skips a PR this model already wrote' skip:bot-same-model 1 \
  "$(pr_json 'ukiyo-runner-bot[bot]' "feature:model:$REVIEWER_SLUG")" review-pr "$TARGET"
for broken in TEST_REVIEWS_FAIL TEST_THREADS_FAIL; do
  rc=0
  env "$broken=1" TEST_PR_JSON="$(pr_json macmiranda "$SEEN")" PATH="$TMP/bin:$PATH" \
    bash "$GATE" auto-merge-pr "$TARGET" >/dev/null 2>&1 || rc=$?
  [ "$rc" -eq 2 ] || fail "$broken must exit 2, got $rc"
  pass "$broken fails closed"
done

two_labels=$(printf 'bug\n%s' "$SEEN")
out=$(TEST_LABELS="$two_labels" PATH="$TMP/bin:$PATH" \
  bash "$GATE" labels "$TARGET") || fail 'labels lookup failed'
[ "$out" = "bug,$SEEN" ] || fail "labels csv: got '$out'"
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
