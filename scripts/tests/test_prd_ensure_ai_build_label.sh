#!/usr/bin/env bash
# prd-ensure-ai-build-label.sh creates ai-build when missing so prd-issues can
# always attach it.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
CHECK="$ROOT/scripts/prd-ensure-ai-build-label.sh"
SKILL="$ROOT/skills/prd-issues/SKILL.md"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$TMP/bin"
cat > "$TMP/bin/gh" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$TEST_ARGS"
if [ "$1" = label ] && [ "$2" = list ]; then
  [ -n "${TEST_LABEL_LIST_FAIL:-}" ] && exit 1
  printf '%s\n' "${TEST_LABELS:-[]}"
  exit 0
fi
if [ "$1" = label ] && [ "$2" = create ]; then
  [ -n "${TEST_LABEL_CREATE_FAIL:-}" ] && exit 1
  printf '%s\n' "$*" > "$TEST_CREATE_ARGS"
  exit 0
fi
exit 1
STUB
chmod +x "$TMP/bin/gh"
export PATH="$TMP/bin:$PATH"
export TEST_ARGS="$TMP/gh-args"
export TEST_CREATE_ARGS="$TMP/create-args"
: > "$TEST_ARGS"

fail() { echo "FAIL: $*" >&2; exit 1; }
expect() {
  local want=$1; shift
  set +e; out=$("$@" 2>/dev/null); got=$?; set -e
  [ "$got" = "$want" ] || fail "$* exited $got, want $want (out: $out)"
}

# already present (any casing) → exists, no create
TEST_LABELS='[{"name":"bug"},{"name":"AI-Build"}]' expect 0 bash "$CHECK" acme/demo
[ "$out" = exists ] || fail "wanted exists, got $out"
if [ -s "$TEST_CREATE_ARGS" ]; then fail "create should not run when label exists"; fi

# missing → create with --force
: > "$TEST_CREATE_ARGS"
TEST_LABELS='[{"name":"bug"}]' expect 0 bash "$CHECK" acme/demo
[ "$out" = created ] || fail "wanted created, got $out"
grep -q -- 'label create ai-build' "$TEST_CREATE_ARGS" || fail "create args: $(cat "$TEST_CREATE_ARGS")"
grep -q -- '-R acme/demo' "$TEST_CREATE_ARGS" || fail "create missing repo"
grep -q -- '--force' "$TEST_CREATE_ARGS" || fail "create must use --force"

# empty label list → create
: > "$TEST_CREATE_ARGS"
TEST_LABELS='[]' expect 0 bash "$CHECK" acme/demo
[ "$out" = created ] || fail "empty list should create"

# list failure → 2
TEST_LABEL_LIST_FAIL=1 expect 2 bash "$CHECK" acme/demo
# create failure → 2
TEST_LABELS='[]' TEST_LABEL_CREATE_FAIL=1 expect 2 bash "$CHECK" acme/demo
# bad input
expect 2 bash "$CHECK"
expect 2 bash "$CHECK" 'acme/demo;rm'
expect 2 bash "$CHECK" acme/demo extra

# skill contract: every create uses ai-build and the ensure helper
grep -Fq './scripts/prd-ensure-ai-build-label.sh' "$SKILL" || fail 'prd-issues missing ensure helper'
grep -Fq -- '--label ai-build' "$SKILL" || fail 'prd-issues create missing --label ai-build'
grep -Fq 'do not invent any other labels' "$SKILL" || fail 'prd-issues must still forbid inventing other labels'
if grep -Eq 'only include labels already present in that repo, never create or assume labels' "$SKILL"; then
  fail 'prd-issues still forbids creating the ai-build label'
fi

echo "prd-ensure-ai-build-label: ok"
