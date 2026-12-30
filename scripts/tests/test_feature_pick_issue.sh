#!/usr/bin/env bash
# feature-pick-issue.sh lists the open issues the feature skill may build:
# ai-build first, then low-effort (size:/effort:S or body S), then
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
  printf '%s\n' "${NO_COLOR-}" > "$TEST_NO_COLOR"
  # gh colors --json for any GH_FORCE_TTY value or a forcing CLICOLOR_FORCE.
  if [ -n "${GH_FORCE_TTY:-}" ] || [ "${CLICOLOR_FORCE:-0}" != 0 ]; then
    printf '\033[32m'
    cat "$TEST_ISSUES"
    printf '\033[0m\n'
    exit 0
  fi
  cat "$TEST_ISSUES"
  exit 0
fi
exit 1
STUB
chmod +x "$TMP/bin/gh"
export PATH="$TMP/bin:$PATH"
export TEST_ARGS="$TMP/issue-list-args"
export TEST_NO_COLOR="$TMP/no-color"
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

# inherited color and TTY settings must not reach gh's --json output
expect 0 env -u NO_COLOR GH_FORCE_TTY=0 CLICOLOR_FORCE=1 bash "$CHECK" candidates acme/demo
[ "$(cat "$TEST_NO_COLOR")" = 1 ] || fail "NO_COLOR must be 1 on gh (got: $(cat "$TEST_NO_COLOR"))"

# size: and effort: labels set effort; S and M are low-s without other labels
list "$(issue 1 '' 'size:S')" "$(issue 2 '' 'effort:S')" \
  "$(issue 3 '' 'size:M')" "$(issue 4 '' 'effort:XL')" \
  "$(issue 5 '' 'effort:XXL')" "$(issue 6 '' 'SIZE:s' 'effort:m')"
want "1:low-s:S 2:low-s:S 3:low-s:M 6:low-s:M" "size/effort labels"
# highest label wins when both appear
list "$(issue 7 '' 'size:S' 'effort:L')"
want "" "higher effort label excludes low-s"

# every size above M is excluded from the fallback, for both label families
for family in size effort; do
  for size in L XL XXL; do
    list "$(issue 1 'Complexity: S' "$family:$size")" "$(issue 2 '' ai-build "$family:$size")"
    want "2:ai-build:$size" "$family:$size"
  done
done
# M is eligible as low-s when it is the only non-size/effort signal
list "$(issue 1 'Complexity: S' 'size:M')" "$(issue 2 '' ai-build 'effort:M')"
want "2:ai-build:M 1:low-s:M" "size/effort M is low-s"

# a label overrides the body; an unknown size label is just another label
list "$(issue 1 'Complexity: L' 'size:S')" "$(issue 2 '' 'size:huge')"
want "1:low-s:S" "label precedence"

# ai-build still matches beside other labels; case-insensitive
list "$(issue 3 '' bug AI-Build)"
want "3:ai-build:unknown" "case-insensitive ai-build"

# unlabeled L/XL/XXL, other labels, and machine-managed threads are left out;
# unlabeled M is eligible as low-s
list "$(issue 1 'Complexity: M (estimate - small scope)')" \
  "$(issue 2 $'## Complexity\nL\n')" \
  "$(issue 3 '- Complexity: medium')" \
  "$(issue 4 'Complexity: S' enhancement)" \
  "$(issue 5 'Health thread for `feature`. Machine-managed.')" \
  "$(issue 6 '' 'effort:S' enhancement)"
want "1:low-s:M 3:low-s:M" "ineligible issues leave M"
[ "$got" = 0 ] || fail "M candidates should exit 0, got $got"

# body Effort:/Complexity: formats still work; XL/XXL recognized
list "$(issue 1 '**Effort:** S')" "$(issue 2 $'## Effort\n\nS\n')" \
  "$(issue 3 'Priority: P1, effort: small')" "$(issue 4 'Reduce the complexity of small helpers')" \
  "$(issue 5 'Effort: XL')" "$(issue 6 'Complexity: XXL')"
want "3:low-s:S 1:low-s:S 2:low-s:S 4:unlabeled-unrated:unknown" "effort/complexity body formats"

# within a tier: priority, then effort, then age
list "$(issue 1 'Effort: L' ai-build)" "$(issue 2 'Effort: S' ai-build)" \
  "$(issue 3 $'Priority: P2\nEffort: S' ai-build)" \
  "$(issue 4 $'## Priority\nP0\n\n## Effort\nM' ai-build)" \
  "$(issue 5 'Complexity: S' ai-build)" "$(issue 6 '' 'effort:XXL' ai-build)"
want "4:ai-build:M 3:ai-build:S 2:ai-build:S 5:ai-build:S 1:ai-build:L 6:ai-build:XXL" "order within a tier"

# an issue waits only while a blocker is still open
list "$(issue 1 'Complexity: L')" \
  "$(issue 2 $'## Dependencies\nBlocked by #1' ai-build)" \
  "$(issue 3 $'## Dependencies\nBlocked by #40' ai-build)" \
  "$(issue 4 'Dependencies: Blocked by #40 (a) https://github.com/acme/demo/issues/40 and #1 (b).' ai-build)" \
  "$(issue 5 'Dependencies: Blocked by #40 https://github.com/acme/demo/issues/40. Related: #1' ai-build)" \
  "$(issue 6 'Dependencies: Storage policy: #1 https://github.com/acme/demo/issues/1.' ai-build)" \
  "$(issue 7 'Dependencies: None. Unblocks #1' ai-build)" \
  "$(issue 8 'Coordinates with, but is not blocked by #1' ai-build)" \
  "$(issue 9 $'## Dependencies\n- #1\n' ai-build)" \
  "$(issue 10 $'## Dependencies\nDepends on other/repo#5' ai-build)" \
  "$(issue 11 '' ai-build blocked)" \
  "$(issue 12 $'Complexity: S\n## Dependencies\n- #1')"
want "3:ai-build:unknown 5:ai-build:unknown 7:ai-build:unknown 8:ai-build:unknown" "blockers"

# expect_pick <blocked|free> <body>: #1 is open, #40 is closed
OPEN_BLOCKER=$(issue 1 'Complexity: L')
expect_pick() {
  list "$OPEN_BLOCKER" "$(issue 2 "$2" ai-build)"
  case $1 in
  blocked) want "" "should block: $2" ;;
  free) want "2:ai-build:unknown" "should not block: $2" ;;
  esac
}
deps() { expect_pick "$1" "$(printf '## Dependencies\n\n%s\n' "$2")"; }

# blockers listed under ## Dependencies
deps blocked '#1'
deps blocked '#40, #1'
deps blocked '- [ ] #1'
deps blocked '1. #1 - the schema'
deps blocked '- **#1** schema'
deps blocked '- Schema work: #1'
deps blocked $'Blocked by:\n- #1'
deps blocked $'### Hard blockers\n- #1'
deps blocked '- https://github.com/acme/demo/issues/1'
deps blocked '- [#1](https://github.com/acme/demo/issues/1)'
deps blocked 'Blocked by #40. Depends on #1.'
deps blocked $'Related: #40\nBlocked by #1'
expect_pick blocked $'### Dependencies:\r\n- #1\r\n'
expect_pick blocked $'**Dependencies:**\n- #1'
expect_pick blocked '**Dependencies**: #1'

# refs outside ## Dependencies never block
expect_pick free 'Blocked by #1'
expect_pick free $'## Rationale\nThis depends on #1.'
expect_pick free $'## Related\n- #1'
expect_pick free $'## Related\nBlocked by #1'
expect_pick free $'```\n## Dependencies\n- #1\n```'
deps free $'- #40\n\n## Related\n- #1'
deps free $'None.\n\n## Related\n- #1'
deps free $'- #40\n\n---\n- #1'

# non-blocking prose inside ## Dependencies
deps free 'None. It is consumed by #1.'
deps free 'No open prerequisite - #1 is done.'
deps free $'No hard blockers.\n- #1'
deps free '_No response_'
deps free $'Related, not blocking:\n- #1'
deps free $'**Related issues:**\n- #1'
deps free $'### Related\n- #1'
deps free $'Coordinates with, but is not blocked by:\n- #1'
deps free '- #1 (not blocking)'
deps free 'Assumption, not a hard block: land after #1.'
deps free 'Unblocks: #1'
deps free '- #40, unblocks #1'
deps free 'Blocked by #40. Supports #1.'
expect_pick free 'Dependencies: #40; related: #1'

# cross-repo blockers always block; cross-repo refs elsewhere do not
deps blocked '- other/repo#5'
deps blocked 'other/repo#5'
deps blocked '- https://github.com/other/repo/issues/5'
deps blocked '- [#40](https://github.com/other/repo/issues/40)'
deps free '- Acme/Demo#40'
deps free $'- #40\n## Related\n- other/repo#5'

# ukiyo#103 and ukiyo#104 shapes, with same-repo refs and repeated URLs
U=https://github.com/acme/demo/issues
UKIYO103="Priority: P1

## Rationale
That work is unowned. See #88.

## Dependencies

No hard blockers. Assumption, stated because the dependency is ambiguous: \`crates/storage/storage-contract\` already exists on \`main\`, so this issue does not wait on #28 $U/28 or #46 $U/46 - it plugs into the harness.

Related, not blocking:
- #88 $U/88 - the later provider on an independent failure domain (see the flag above).
- #43 $U/43 (PR #100 in flight) - the replication worker drives copies onto this resource.
- #96 $U/96 - the storage-orchestrator loop that plans onto it.

Unblocks: CI execution of the provider conformance suite, and gives #88 a concrete first domain.
"
UKIYO104="Priority: P1

## Rationale
#103 $U/103 requires the conformance tests to skip cleanly.

## Dependencies

Blocked by #103 $U/103 (the S3-compatible first-provider adapter): there is nothing to point CI at until the adapter exists.

Related, not blocking:
- #46 $U/46 - contract suite in CI for the reference backends.
- #88 $U/88 - a later provider will need the same CI pattern.
"
related=("$(issue 28 'Complexity: L')" "$(issue 43 'Complexity: L')" "$(issue 46 'Complexity: L')" \
  "$(issue 88 'Complexity: L')" "$(issue 96 'Complexity: L')" "$(issue 100 'Complexity: L')")
list "${related[@]}" "$(issue 103 "$UKIYO103" ai-build)" "$(issue 104 "$UKIYO104" ai-build)"
want "103:ai-build:unknown" "ukiyo#103 is eligible and ukiyo#104 waits for it"
list "${related[@]}" "$(issue 104 "$UKIYO104" ai-build)"
want "104:ai-build:unknown" "ukiyo#104 is eligible once #103 closes"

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
has '### Default (no `--fix-issues`) - open GitHub issues only'
has 'Do **not** fall back to `repo-actions` or `memory/MEMORY.md`'
has '### With `--fix-issues` - MEMORY.md and repo-actions only'
has 'output/articles/repo-actions-*.md'
has 'memory/MEMORY.md'
has 'FEATURE_SKIP: <repo> - no eligible open issue'
has 'FEATURE_SKIP: <repo> - no eligible MEMORY.md / repo-actions item'
has 'EXTERNAL_SKIP: <repo> - no eligible open issue'
has 'EXTERNAL_SKIP: <repo> - no eligible MEMORY.md / repo-actions item'
has 'REPO_REVIVE_SKIP: <repo> - no eligible open issue'
has 'REPO_REVIVE_SKIP: <repo> - no eligible MEMORY.md / repo-actions item'
has 'repair:<owner/repo#N>@'
has 'external:<owner/repo>#N'
has 'build:'
has 'issue URL or owner/repo#N required'
has './scripts/feature-open-pr.sh covered'
has './scripts/feature-open-pr.sh issue-open'
has 'size:<S|M|L|XL|XXL>'
has 'effort:<S|M|L|XL|XXL>'
has '## Dependencies'
has '## Related'
has 'plain `#N`'
lacks 'complexity:<' 'old complexity: label prefix'
lacks 'Priority 2 - Code improvements' 'proactive external picks'
lacks 'Audit what' 'dormant stale audit'
lacks 'using the trailing text' 'free-text build:'
lacks 'unlabeled-s' 'old tier name'
lacks 'still check repo-actions / MEMORY.md unless' 'default falling through to MEMORY/repo-actions'
lacks 'restrict the pick to open issues only (skip repo-actions' 'inverted --fix-issues'
[ "$(grep -c 'Closes #N' "$FEATURE")" -ge 4 ] || fail 'every branch must add Closes #N for an issue'

# prd-issues documents the same Dependencies / Related shape and plain #N refs
PRD="$ROOT/skills/prd-issues/SKILL.md"
grep -Fq '## Dependencies' "$PRD" || fail "prd-issues missing ## Dependencies guidance"
grep -Fq '## Related' "$PRD" || fail "prd-issues missing ## Related guidance"
grep -Fq 'plain `#N`' "$PRD" || fail "prd-issues must require plain #N refs"
if grep -Fq 'with the prerequisite issue URL when available' "$PRD"; then
  fail "prd-issues still asks for duplicate issue URLs"
fi

echo "feature-pick-issue: ok"
