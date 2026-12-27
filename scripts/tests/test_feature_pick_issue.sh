#!/usr/bin/env bash
# feature-pick-issue.sh lists the open issues the feature skill may build:
# ai-build first, then low-complexity (size:/complexity:S or body S), then
# unlabeled unrated.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
CHECK="$ROOT/scripts/feature-pick-issue.sh"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$TMP/bin"
cat > "$TMP/bin/gh" <<'STUB'
#!/usr/bin/env bash
if [ "$1" = issue ] && [ "$2" = list ]; then
  [ -n "${TEST_ISSUE_LIST_FAIL:-}" ] && exit 1
  printf '%s\n' "$*" > "$TEST_ARGS"
  cat "$TEST_ISSUES"
  exit 0
fi
exit 1
STUB
chmod +x "$TMP/bin/gh"
export PATH="$TMP/bin:$PATH"
export TEST_ARGS="$TMP/issue-list-args"
export TEST_ISSUES="$TMP/issues.json"

fail() { echo "FAIL: $*" >&2; exit 1; }
expect() {
  local want=$1; shift
  set +e; out=$("$@" 2>/dev/null); got=$?; set -e
  [ "$got" = "$want" ] || fail "$* exited $got, want $want (out: $out)"
}

# issue <number> <body> [label...]
issue() {
  local n=$1 body=$2; shift 2
  jq -nc --argjson n "$n" --arg body "$body" \
    '{number: $n, title: "issue \($n)", body: $body, url: "https://github.com/acme/demo/issues/\($n)",
      state: "OPEN", labels: [$ARGS.positional[] | {name: .}]}' --args "$@"
}
list() {
  printf '%s\n' "$@" | jq -s . > "$TEST_ISSUES"
  set +e; out=$(bash "$CHECK" candidates acme/demo 2>/dev/null); got=$?; set -e
  order=$(printf '%s' "$out" | jq -r 'map("\(.number):\(.tier):\(.complexity)") | join(" ")')
}
want() { [ "$order" = "$1" ] || fail "$2: got '$order', want '$1'"; }

# ai-build comes before every low-s / unlabeled issue
list "$(issue 1 'Complexity: S')" "$(issue 2 'Fix the typo in the README')" \
  "$(issue 9 'Complexity: XXL' ai-build)"
want "9:ai-build:XXL 1:low-s:S 2:unlabeled-unrated:unknown" "tier order"
grep -q -- '-R acme/demo' "$TEST_ARGS" || fail "repo not passed: $(cat "$TEST_ARGS")"
grep -q -- '--state open' "$TEST_ARGS" || fail "must list open issues only"

# size: and complexity: labels set complexity; S is low-s without other labels
list "$(issue 1 '' 'size:S')" "$(issue 2 '' 'complexity:S')" \
  "$(issue 3 '' 'size:M')" "$(issue 4 '' 'complexity:XL')" \
  "$(issue 5 '' 'complexity:XXL')" "$(issue 6 '' 'SIZE:s' 'complexity:m')"
want "1:low-s:S 2:low-s:S" "size/complexity labels"
# highest label wins when both appear
list "$(issue 7 '' 'size:S' 'complexity:L')"
want "" "higher complexity label excludes low-s"

# every size above S is excluded from the fallback, for both label families
for family in size complexity; do
  for size in M L XL XXL; do
    list "$(issue 1 'Complexity: S' "$family:$size")" "$(issue 2 '' ai-build "$family:$size")"
    want "2:ai-build:$size" "$family:$size"
  done
done

# a label overrides the body; an unknown size label is just another label
list "$(issue 1 'Complexity: L' 'size:S')" "$(issue 2 '' 'size:huge')"
want "1:low-s:S" "label precedence"

# ai-build still matches beside other labels; case-insensitive
list "$(issue 3 '' bug AI-Build)"
want "3:ai-build:unknown" "case-insensitive ai-build"

# unlabeled M/L/XL/XXL, other labels, and machine-managed threads are left out
list "$(issue 1 'Complexity: M (estimate — small scope)')" \
  "$(issue 2 $'## Complexity\nL\n')" \
  "$(issue 3 '- Complexity: medium')" \
  "$(issue 4 'Complexity: S' enhancement)" \
  "$(issue 5 'Health thread for `feature`. Machine-managed.')" \
  "$(issue 6 '' 'complexity:S' enhancement)"
want "" "ineligible issues"
[ "$got" = 1 ] || fail "no candidate should exit 1, got $got"

# body complexity formats still work; XL/XXL recognized
list "$(issue 1 '**Complexity:** S')" "$(issue 2 $'## Complexity\n\nS\n')" \
  "$(issue 3 'Priority: P1, complexity: small')" "$(issue 4 'Reduce the complexity of small helpers')" \
  "$(issue 5 'Complexity: XL')" "$(issue 6 'Complexity: XXL')"
want "3:low-s:S 1:low-s:S 2:low-s:S 4:unlabeled-unrated:unknown" "complexity formats"

# within a tier: priority, then complexity, then age
list "$(issue 1 'Complexity: L' ai-build)" "$(issue 2 'Complexity: S' ai-build)" \
  "$(issue 3 $'Priority: P2\nComplexity: S' ai-build)" \
  "$(issue 4 $'## Priority\nP0\n\n## Complexity\nM' ai-build)" \
  "$(issue 5 'Complexity: S' ai-build)" "$(issue 6 '' 'complexity:XXL' ai-build)"
want "4:ai-build:M 3:ai-build:S 2:ai-build:S 5:ai-build:S 1:ai-build:L 6:ai-build:XXL" "order within a tier"

# an issue waits only while a blocker is still open
list "$(issue 1 'Complexity: L')" \
  "$(issue 2 'Blocked by #1' ai-build)" \
  "$(issue 3 'Blocked by #40' ai-build)" \
  "$(issue 4 'Dependencies: Blocked by #40 (a) https://github.com/acme/demo/issues/40 and #1 (b).' ai-build)" \
  "$(issue 5 'Dependencies: Blocked by #40 https://github.com/acme/demo/issues/40. Related: #1' ai-build)" \
  "$(issue 6 'Dependencies: Storage policy: #1 https://github.com/acme/demo/issues/1.' ai-build)" \
  "$(issue 7 'Dependencies: None. Unblocks #1' ai-build)" \
  "$(issue 8 'Coordinates with, but is not blocked by #1' ai-build)" \
  "$(issue 9 $'## Dependencies\n- #1\n' ai-build)" \
  "$(issue 10 'Depends on other/repo#5' ai-build)" \
  "$(issue 11 '' ai-build blocked)" \
  "$(issue 12 $'Complexity: S\nBlocked by #1')"
want "3:ai-build:unknown 5:ai-build:unknown 7:ai-build:unknown 8:ai-build:unknown" "blockers"

# closed issues and pull requests are never candidates
printf '%s\n' "$(issue 1 '' ai-build | jq -c '.state = "CLOSED"')" \
  "$(issue 2 '' ai-build | jq -c '.pull_request = {}')" | jq -s . > "$TEST_ISSUES"
expect 1 bash "$CHECK" candidates acme/demo

# unreadable or partial lists fail closed
TEST_ISSUE_LIST_FAIL=1 expect 2 bash "$CHECK" candidates acme/demo
echo '{"message":"nope"}' > "$TEST_ISSUES"
expect 2 bash "$CHECK" candidates acme/demo
jq -nc '[range(1; 1001) | {number: ., title: "t", body: "", labels: [], url: "u", state: "OPEN"}]' > "$TEST_ISSUES"
expect 2 bash "$CHECK" candidates acme/demo

# bad input
expect 2 bash "$CHECK" candidates 'acme/demo;rm'
expect 2 bash "$CHECK" candidates acme/demo extra
expect 2 bash "$CHECK" pick acme/demo

# skill contract
FEATURE="$ROOT/skills/feature/SKILL.md"
has() { grep -Fq -- "$1" "$FEATURE" || fail "feature skill missing: $1"; }
lacks() { if grep -Fq -- "$1" "$FEATURE"; then fail "feature skill still has: $2"; fi; }
has './scripts/feature-pick-issue.sh candidates'
has '### Default (no `--fix-issues`) — open GitHub issues only'
has 'Do **not** fall back to `repo-actions` or `memory/MEMORY.md`'
has '### With `--fix-issues` — MEMORY.md and repo-actions only'
has 'output/articles/repo-actions-*.md'
has 'memory/MEMORY.md'
has 'FEATURE_SKIP: <repo> — no eligible open issue'
has 'FEATURE_SKIP: <repo> — no eligible MEMORY.md / repo-actions item'
has 'EXTERNAL_SKIP: <repo> — no eligible open issue'
has 'EXTERNAL_SKIP: <repo> — no eligible MEMORY.md / repo-actions item'
has 'REPO_REVIVE_SKIP: <repo> — no eligible open issue'
has 'REPO_REVIVE_SKIP: <repo> — no eligible MEMORY.md / repo-actions item'
has 'repair:<owner/repo#N>@'
has 'external:<owner/repo>#N'
has 'build:'
has 'issue URL or owner/repo#N required'
has './scripts/feature-open-pr.sh covered'
has './scripts/feature-open-pr.sh issue-open'
has 'size:<S|M|L|XL|XXL>'
has 'complexity:<S|M|L|XL|XXL>'
lacks 'Priority 2 — Code improvements' 'proactive external picks'
lacks 'Audit what' 'dormant stale audit'
lacks 'using the trailing text' 'free-text build:'
lacks 'unlabeled-s' 'old tier name'
lacks 'still check repo-actions / MEMORY.md unless' 'default falling through to MEMORY/repo-actions'
lacks 'restrict the pick to open issues only (skip repo-actions' 'inverted --fix-issues'
[ "$(grep -c 'Closes #N' "$FEATURE")" -ge 4 ] || fail 'every branch must add Closes #N for an issue'

echo "feature-pick-issue: ok"
