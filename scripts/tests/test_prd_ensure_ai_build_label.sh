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
if [ "$1" = api ] && [ "$2" = -i ] && [ "$3" = repos/acme/demo/labels/ai-build ]; then
  code=${TEST_LABEL_CODE:-404}
  [ -n "${TEST_RACE:-}" ] && [ -s "$TEST_CREATE_ARGS" ] && code=200
  printf 'HTTP/2.0 %s\r\n\r\n{}\n' "$code"
  [ "$code" = 200 ] || exit 1
  exit 0
fi
if [ "$1" = label ] && [ "$2" = create ]; then
  printf '%s\n' "$*" > "$TEST_CREATE_ARGS"
  [ -n "${TEST_LABEL_CREATE_FAIL:-}" ] && exit 1
  exit 0
fi
exit 1
STUB
chmod +x "$TMP/bin/gh"
export PATH="$TMP/bin:$PATH"
export TEST_CREATE_ARGS="$TMP/create-args"
: > "$TEST_CREATE_ARGS"

fail() { echo "FAIL: $*" >&2; exit 1; }
expect() {
  local want=$1; shift
  set +e; out=$("$@" 2>/dev/null); got=$?; set -e
  [ "$got" = "$want" ] || fail "$* exited $got, want $want (out: $out)"
}

# already present: left alone
TEST_LABEL_CODE=200 expect 0 bash "$CHECK" acme/demo
[ "$out" = exists ] || fail "wanted exists, got $out"
if [ -s "$TEST_CREATE_ARGS" ]; then fail "create should not run when label exists"; fi

# missing: created
expect 0 bash "$CHECK" acme/demo
[ "$out" = created ] || fail "wanted created, got $out"
grep -q -- 'label create ai-build -R acme/demo' "$TEST_CREATE_ARGS" || fail "create args: $(cat "$TEST_CREATE_ARGS")"

# created by someone else in the meantime
: > "$TEST_CREATE_ARGS"
TEST_RACE=1 TEST_LABEL_CREATE_FAIL=1 expect 0 bash "$CHECK" acme/demo
[ "$out" = exists ] || fail "race should report exists, got $out"

# failures
: > "$TEST_CREATE_ARGS"
TEST_LABEL_CODE=500 expect 2 bash "$CHECK" acme/demo
if [ -s "$TEST_CREATE_ARGS" ]; then fail "create should not run after a failed read"; fi
TEST_LABEL_CREATE_FAIL=1 expect 2 bash "$CHECK" acme/demo
expect 2 bash "$CHECK"
expect 2 bash "$CHECK" 'acme/demo;rm'
expect 2 bash "$CHECK" acme/demo extra

# skill contract: every create uses ai-build and the ensure helper
grep -Fq './scripts/prd-ensure-ai-build-label.sh' "$SKILL" || fail 'prd-issues missing ensure helper'
grep -Fq -- '--label ai-build' "$SKILL" || fail 'prd-issues create missing --label ai-build'
grep -Fq 'do not invent any other labels' "$SKILL" || fail 'prd-issues must still forbid inventing other labels'
if grep -Fq 'never create or assume labels' "$SKILL"; then
  fail 'prd-issues still forbids creating the ai-build label'
fi

echo "prd-ensure-ai-build-label: ok"
