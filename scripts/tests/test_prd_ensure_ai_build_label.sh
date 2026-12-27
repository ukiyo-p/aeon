#!/usr/bin/env bash
# prd-ensure-ai-build-label.sh creates ai-build and every complexity:* label
# when missing so prd-issues can always attach them.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
CHECK="$ROOT/scripts/prd-ensure-ai-build-label.sh"
SKILL="$ROOT/skills/prd-issues/SKILL.md"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$TMP/bin"
cat > "$TMP/bin/gh" <<'STUB'
#!/usr/bin/env bash
if [ "$1" = api ] && [ "$2" = -i ]; then
  path=$3
  case "$path" in
  repos/acme/demo/labels/*)
    name=${path##*/}
    # decode jq @uri's %3A → :
    name=${name//'%3A'/:}
    name=${name//'%3a'/:}
    printf '%s\n' "$name" >> "$TEST_READS"
    if printf '%s\n' "${TEST_EXISTING:-}" | grep -Fxq -- "$name"; then
      printf 'HTTP/2.0 200\r\n\r\n{}\n'
      exit 0
    fi
    # After a create, treat the label as present (race / success path).
    if [ -f "$TEST_CREATED" ] && grep -Fxq -- "$name" "$TEST_CREATED"; then
      printf 'HTTP/2.0 200\r\n\r\n{}\n'
      exit 0
    fi
    printf 'HTTP/2.0 404\r\n\r\n{}\n'
    exit 1
    ;;
  esac
fi
if [ "$1" = label ] && [ "$2" = create ]; then
  printf '%s\n' "$*" >> "$TEST_CREATE_ARGS"
  name=$3
  [ -n "${TEST_LABEL_CREATE_FAIL:-}" ] && exit 1
  printf '%s\n' "$name" >> "$TEST_CREATED"
  exit 0
fi
exit 1
STUB
chmod +x "$TMP/bin/gh"
export PATH="$TMP/bin:$PATH"
export TEST_CREATE_ARGS="$TMP/create-args"
export TEST_CREATED="$TMP/created-labels"
export TEST_READS="$TMP/reads"
: > "$TEST_CREATE_ARGS"
: > "$TEST_CREATED"
: > "$TEST_READS"

fail() { echo "FAIL: $*" >&2; exit 1; }
expect() {
  local want=$1; shift
  set +e; out=$("$@" 2>/dev/null); got=$?; set -e
  [ "$got" = "$want" ] || fail "$* exited $got, want $want (out: $out)"
}

REQUIRED=(ai-build complexity:S complexity:M complexity:L complexity:XL complexity:XXL)

# all present → exists, no create
export TEST_EXISTING
TEST_EXISTING=$(printf '%s\n' "${REQUIRED[@]}")
expect 0 bash "$CHECK" acme/demo
[ "$out" = exists ] || fail "wanted exists, got $out"
if [ -s "$TEST_CREATE_ARGS" ]; then fail "create should not run when labels exist"; fi

# none present → create every required label
TEST_EXISTING=
: > "$TEST_CREATE_ARGS"
: > "$TEST_CREATED"
expect 0 bash "$CHECK" acme/demo
[ "$out" = created ] || fail "wanted created, got $out"
for name in "${REQUIRED[@]}"; do
  grep -Fq -- "label create $name -R acme/demo" "$TEST_CREATE_ARGS" \
    || fail "missing create for $name: $(cat "$TEST_CREATE_ARGS")"
done

# partial: only create the missing ones
TEST_EXISTING=$'ai-build\ncomplexity:S\ncomplexity:M'
: > "$TEST_CREATE_ARGS"
: > "$TEST_CREATED"
expect 0 bash "$CHECK" acme/demo
[ "$out" = created ] || fail "partial should create, got $out"
grep -Fq -- 'label create complexity:L' "$TEST_CREATE_ARGS" || fail "should create complexity:L"
grep -Fq -- 'label create complexity:XL' "$TEST_CREATE_ARGS" || fail "should create complexity:XL"
grep -Fq -- 'label create complexity:XXL' "$TEST_CREATE_ARGS" || fail "should create complexity:XXL"
if grep -Fq -- 'label create ai-build' "$TEST_CREATE_ARGS"; then fail "should not recreate ai-build"; fi

# create failure → 2
TEST_EXISTING=
: > "$TEST_CREATE_ARGS"
: > "$TEST_CREATED"
TEST_LABEL_CREATE_FAIL=1 expect 2 bash "$CHECK" acme/demo
expect 2 bash "$CHECK"
expect 2 bash "$CHECK" 'acme/demo;rm'
expect 2 bash "$CHECK" acme/demo extra

# skill contract
grep -Fq './scripts/prd-ensure-ai-build-label.sh' "$SKILL" || fail 'prd-issues missing ensure helper'
grep -Fq -- '--label ai-build' "$SKILL" || fail 'prd-issues create missing --label ai-build'
grep -Fq -- '--label complexity:' "$SKILL" || fail 'prd-issues create missing --label complexity:'
grep -Fq 'S|M|L|XL|XXL' "$SKILL" || grep -Fq '`S`, `M`, `L`, `XL`, or `XXL`' "$SKILL" \
  || fail 'prd-issues must document S|M|L|XL|XXL complexity'
grep -Fq 'do not invent any other labels' "$SKILL" || fail 'prd-issues must still forbid inventing other labels'
if grep -Fq 'never create or assume labels' "$SKILL"; then
  fail 'prd-issues still forbids creating the required labels'
fi
if grep -Fq 'The sole label this skill attaches is `ai-build`' "$SKILL"; then
  fail 'prd-issues must attach complexity labels too'
fi

echo "prd-ensure-ai-build-label: ok"
