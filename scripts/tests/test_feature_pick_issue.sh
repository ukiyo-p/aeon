#!/usr/bin/env bash
# feature-pick-issue.sh ranks open issues for the feature skill: ai-build first,
# then unlabeled low-complexity only.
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
  printf '%s\n' "${TEST_ISSUES:-[]}"
  exit 0
fi
exit 1
STUB
chmod +x "$TMP/bin/gh"
export PATH="$TMP/bin:$PATH"
export TEST_ARGS="$TMP/issue-list-args"

fail() { echo "FAIL: $*" >&2; exit 1; }
expect() {
  local want=$1; shift
  set +e; out=$("$@" 2>/dev/null); got=$?; set -e
  [ "$got" = "$want" ] || fail "$* exited $got, want $want (out: $out)"
}

rank() { printf '%s' "$1" | bash "$CHECK" rank; }

# ai-build beats unlabeled-S, even when unlabeled is older / lower number
ISSUES='[
  {"number":1,"title":"tiny unlabeled","body":"Complexity: S\nClear scope.","labels":[],"url":"https://github.com/acme/demo/issues/1","state":"open"},
  {"number":9,"title":"labelled build","body":"Complexity: L\nBig but labelled.","labels":[{"name":"ai-build"}],"url":"https://github.com/acme/demo/issues/9","state":"open"}
]'
ranked=$(rank "$ISSUES")
echo "$ranked" | jq -e 'length == 2 and .[0].number == 9 and .[0].tier == "ai-build" and .[1].number == 1 and .[1].tier == "unlabeled-s"' >/dev/null \
  || fail "ai-build should rank above unlabeled-S: $ranked"

# unlabeled fallback requires complexity S and zero labels
NO_FALLBACK='[
  {"number":2,"title":"unlabeled medium","body":"Complexity: M","labels":[],"state":"open"},
  {"number":3,"title":"bug labelled small","body":"Complexity: S","labels":[{"name":"bug"}],"state":"open"},
  {"number":4,"title":"unlabeled unknown","body":"Do the thing","labels":[],"state":"open"}
]'
ranked=$(rank "$NO_FALLBACK")
echo "$ranked" | jq -e 'length == 0' >/dev/null || fail "non-S / labelled non-ai-build must be ineligible: $ranked"

# blocked issues are refused in both tiers
BLOCKED='[
  {"number":5,"title":"blocked ai","body":"Complexity: S\nBlocked by #1","labels":[{"name":"ai-build"}],"state":"open"},
  {"number":6,"title":"blocked unlabeled","body":"Complexity: S\nBlocked by #2 — wait","labels":[],"state":"open"},
  {"number":7,"title":"ready","body":"Complexity: S","labels":[{"name":"AI-Build"}],"state":"open"}
]'
ranked=$(rank "$BLOCKED")
echo "$ranked" | jq -e 'length == 1 and .[0].number == 7 and .[0].tier == "ai-build"' >/dev/null \
  || fail "blocked issues must drop; case-insensitive ai-build kept: $ranked"

# within ai-build, prefer lower complexity then lower number
ORDER='[
  {"number":20,"title":"L","body":"Complexity: L","labels":[{"name":"ai-build"}],"state":"open"},
  {"number":11,"title":"S late","body":"Complexity: S","labels":[{"name":"ai-build"}],"state":"open"},
  {"number":10,"title":"S early","body":"**Complexity:** S","labels":[{"name":"ai-build"}],"state":"open"},
  {"number":12,"title":"M","body":"complexity: medium","labels":[{"name":"ai-build"}],"state":"open"}
]'
ranked=$(rank "$ORDER")
echo "$ranked" | jq -e '.[0].number == 10 and .[1].number == 11 and .[2].number == 12 and .[3].number == 20' >/dev/null \
  || fail "within tier sort failed: $ranked"

# closed / pull_request shaped rows are refused
BAD='[
  {"number":8,"title":"closed","body":"Complexity: S","labels":[{"name":"ai-build"}],"state":"closed"},
  {"number":9,"title":"pr","body":"Complexity: S","labels":[{"name":"ai-build"}],"state":"open","pull_request":{"url":"x"}}
]'
ranked=$(rank "$BAD")
echo "$ranked" | jq -e 'length == 0' >/dev/null || fail "closed/PR rows must be empty: $ranked"

# select: wires gh issue list and returns the top pick
TEST_ISSUES="$ISSUES" expect 0 bash "$CHECK" select acme/demo
echo "$out" | jq -e '.number == 9 and .tier == "ai-build"' >/dev/null || fail "select top pick: $out"
grep -q -- '-R acme/demo' "$TEST_ARGS" || fail "select did not pass repo: $(cat "$TEST_ARGS")"
grep -q -- '--state open' "$TEST_ARGS" || fail "select must list open issues only"

# select with excludes skips the covered ai-build and falls back to unlabeled-S
TEST_ISSUES="$ISSUES" expect 0 bash "$CHECK" select acme/demo 9
echo "$out" | jq -e '.number == 1 and .tier == "unlabeled-s"' >/dev/null || fail "exclude fallback: $out"

# nothing eligible → exit 1
TEST_ISSUES="$NO_FALLBACK" expect 1 bash "$CHECK" select acme/demo
# API failure → exit 2
TEST_ISSUE_LIST_FAIL=1 expect 2 bash "$CHECK" select acme/demo
# bad input
expect 2 bash "$CHECK" select 'acme/demo;rm'
expect 2 bash "$CHECK" select acme/demo 4a
expect 2 bash "$CHECK" rank extra

# skill contract: issue-only helper is required; repo-actions / MEMORY picks are gone
FEATURE="$ROOT/skills/feature/SKILL.md"
grep -Fq './scripts/feature-pick-issue.sh select' "$FEATURE" || fail 'feature skill missing pick helper'
grep -Fq 'no eligible open issue' "$FEATURE" || fail 'feature skill missing skip language'
# Affirmative picks from repo-actions / MEMORY.md must be gone; prohibitions are fine.
if grep -Eq '^\s*[a-e]\.\s+\*\*.*repo-actions|Check `memory/MEMORY.md` for planned features|Pick the highest-impact idea.*repo-actions' "$FEATURE"; then
  fail 'feature skill still picks from repo-actions or MEMORY.md'
fi
if ! grep -Fq 'Do **not** consult `output/articles/repo-actions-*.md` or `memory/MEMORY.md`' "$FEATURE"; then
  fail 'feature skill must explicitly forbid repo-actions / MEMORY.md picks'
fi
# dormant and external stay on the same helper
for needle in 'EXTERNAL_SKIP: <repo> — no eligible open issue' 'REPO_REVIVE_SKIP: <repo> — no eligible open issue'; do
  grep -Fq "$needle" "$FEATURE" || fail "feature skill missing $needle"
done
# repair + explicit issue targets preserved
grep -Fq 'repair:<owner/repo#N>@' "$FEATURE" || fail 'repair interception missing'
grep -Fq 'external:<owner/repo>#N' "$FEATURE" || fail 'explicit external issue target missing'
grep -Fq './scripts/feature-open-pr.sh covered' "$FEATURE" || fail 'open-PR dedupe missing'
grep -Fq './scripts/feature-open-pr.sh issue-open' "$FEATURE" || fail 'Closes verification missing'

echo "feature-pick-issue: ok"
