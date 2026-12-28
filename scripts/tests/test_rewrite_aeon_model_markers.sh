#!/usr/bin/env bash
# Tests for scripts/rewrite-aeon-model-markers.sh.
# Run: bash scripts/tests/test_rewrite_aeon_model_markers.sh
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="$ROOT/scripts/rewrite-aeon-model-markers.sh"
pass=0; fail=0
ok() { pass=$((pass+1)); echo "ok   - $1"; }
bad() { fail=$((fail+1)); echo "FAIL - $1"; }

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# Fake gh: records PATCH bodies and serves fixtures.
cat > "$TMP/gh" <<'GH'
#!/usr/bin/env bash
# Minimal gh stub for rewrite-aeon-model-markers.sh
set -euo pipefail
echo "$*" >> "${GH_LOG:?}"
cmd="${1:-}"; shift || true
case "$cmd" in
  api)
    if [ "${1:-}" = "user" ]; then
      echo 'rewrite-bot[bot]'
      exit 0
    fi
    if [ "${1:-}" = "-X" ] && [ "${2:-}" = "PATCH" ]; then
      shift 2
      repo_pr="" body=""
      while [ $# -gt 0 ]; do
        case "$1" in
          repos/*/pulls/[0-9]*) repo_pr="$1" ;;
          body=*) body="${1#body=}" ;;
          -f)
            shift
            case "${1:-}" in body=*) body="${1#body=}" ;; esac
            ;;
        esac
        shift || true
      done
      echo "PATCH $repo_pr" >> "${GH_PATCH_LOG:?}"
      printf '%s' "$body" > "${GH_PATCH_DIR:?}/$(echo "$repo_pr" | tr '/' '_')"
      exit 0
    fi
    target=""
    while [ $# -gt 0 ]; do
      case "$1" in repos/*/pulls/[0-9]*) target="$1" ;; esac
      shift || true
    done
    key=$(echo "$target" | tr '/' '_')
    if [ -f "${GH_BODY_DIR:?}/$key" ]; then
      cat "${GH_BODY_DIR}/$key"
      exit 0
    fi
    echo "missing fixture for $target" >&2
    exit 1
    ;;
  pr)
    repo=""
    while [ $# -gt 0 ]; do
      case "$1" in -R) shift; repo="${1:-}" ;; esac
      shift || true
    done
    fixture="${GH_LIST_DIR:?}/$(echo "$repo" | tr '/' '_').json"
    if [ -f "$fixture" ]; then cat "$fixture"; else echo '[]'; fi
    exit 0
    ;;
  auth)
    echo "Logged in to github.com account rewrite-bot[bot] (key)"
    echo "  Active account: true"
    exit 0
    ;;
  *)
    echo "unexpected gh $cmd $*" >&2
    exit 1
    ;;
esac
GH
chmod +x "$TMP/gh"

export PATH="$TMP:$PATH"
export GH_LOG="$TMP/gh.log"
export GH_PATCH_LOG="$TMP/patches.log"
export GH_PATCH_DIR="$TMP/patches"
export GH_BODY_DIR="$TMP/bodies"
export GH_LIST_DIR="$TMP/lists"
mkdir -p "$GH_PATCH_DIR" "$GH_BODY_DIR" "$GH_LIST_DIR"
: > "$GH_LOG" : > "$GH_PATCH_LOG"

# --- 1. refuses sentinel / empty effective model ------------------------------
out=$(bash "$SCRIPT" auto 2>&1) && rc=0 || rc=$?
[ "$rc" = 0 ] && echo "$out" | grep -q "not a concrete id" \
  && ok "skips when effective model is auto" || bad "auto effective ($rc / $out)"
out=$(bash "$SCRIPT" "" 2>&1) && rc=0 || rc=$?
[ "$rc" = 0 ] && echo "$out" | grep -q "no effective model" \
  && ok "skips when effective model is empty" || bad "empty effective"

# --- 2. rewrites a sentinel marker on a discovered PR -------------------------
: > "$GH_LOG" : > "$GH_PATCH_LOG"
printf 'Opened https://github.com/ukiyo-p/ukiyo/pull/99 for the fix\n' > /tmp/skill-result.txt
printf '%s\n' 'summary

<!-- aeon-model:auto -->' > "$GH_BODY_DIR/repos_ukiyo-p_ukiyo_pulls_99"
printf '%s\n' '[{"number":99,"url":"https://github.com/ukiyo-p/ukiyo/pull/99","body":"summary\n\n<!-- aeon-model:auto -->"}]' \
  > "$GH_LIST_DIR/ukiyo-p_ukiyo.json"

out=$(GITHUB_REPOSITORY=ukiyo-p/aeon bash "$SCRIPT" grok-4.7 auto default 2>&1) && rc=0 || rc=$?
[ "$rc" = 0 ] || bad "rewrite exit $rc: $out"
if grep -q 'PATCH repos/ukiyo-p/ukiyo/pulls/99' "$GH_PATCH_LOG" \
   && grep -q '<!-- aeon-model:grok-4.7 -->' "$GH_PATCH_DIR/repos_ukiyo-p_ukiyo_pulls_99" \
   && ! grep -q '<!-- aeon-model:auto -->' "$GH_PATCH_DIR/repos_ukiyo-p_ukiyo_pulls_99"; then
  ok "rewrites aeon-model:auto → grok-4.7 on cross-repo PR"
else
  bad "cross-repo rewrite (out=$out patch=$(cat "$GH_PATCH_LOG" 2>/dev/null; ls "$GH_PATCH_DIR"))"
fi

# --- 3. leaves a concrete marker alone ----------------------------------------
: > "$GH_LOG" : > "$GH_PATCH_LOG"
rm -f "$GH_PATCH_DIR"/*
printf 'Opened https://github.com/ukiyo-p/aeon/pull/7\n' > /tmp/skill-result.txt
printf '%s\n' 'body\n<!-- aeon-model:grok-4.7 -->' > "$GH_BODY_DIR/repos_ukiyo-p_aeon_pulls_7"
printf '%s\n' '[{"number":7,"url":"https://github.com/ukiyo-p/aeon/pull/7","body":"body\n<!-- aeon-model:grok-4.7 -->"}]' \
  > "$GH_LIST_DIR/ukiyo-p_aeon.json"

out=$(GITHUB_REPOSITORY=ukiyo-p/aeon bash "$SCRIPT" grok-4.6 auto default 2>&1) && rc=0 || rc=$?
[ "$rc" = 0 ] && [ ! -s "$GH_PATCH_LOG" ] \
  && ok "does not rewrite an already-concrete marker" \
  || bad "concrete marker touched (patches=$(cat "$GH_PATCH_LOG"))"

# --- 4. list-discovered PR with default sentinel ------------------------------
: > "$GH_LOG" : > "$GH_PATCH_LOG"
rm -f "$GH_PATCH_DIR"/* /tmp/skill-result.txt
printf '%s\n' '[{"number":3,"url":"https://github.com/ukiyo-p/aeon/pull/3","body":"x\n<!-- aeon-model:default -->"}]' \
  > "$GH_LIST_DIR/ukiyo-p_aeon.json"
printf '%s\n' 'x

<!-- aeon-model:default -->' > "$GH_BODY_DIR/repos_ukiyo-p_aeon_pulls_3"

out=$(GITHUB_REPOSITORY=ukiyo-p/aeon bash "$SCRIPT" grok-4.7 2>&1) && rc=0 || rc=$?
[ "$rc" = 0 ] && grep -q 'PATCH repos/ukiyo-p/aeon/pulls/3' "$GH_PATCH_LOG" \
  && grep -q '<!-- aeon-model:grok-4.7 -->' "$GH_PATCH_DIR/repos_ukiyo-p_aeon_pulls_3" \
  && ok "rewrites default sentinel found via pr list" \
  || bad "default sentinel rewrite ($out)"

# --- 5. API failure is non-fatal ----------------------------------------------
cat > "$TMP/gh" <<'GH'
#!/usr/bin/env bash
echo "boom" >&2
exit 1
GH
chmod +x "$TMP/gh"
printf 'https://github.com/ukiyo-p/ukiyo/pull/1\n' > /tmp/skill-result.txt
out=$(GITHUB_REPOSITORY=ukiyo-p/aeon bash "$SCRIPT" grok-4.7 2>&1) && rc=0 || rc=$?
[ "$rc" = 0 ] && ok "gh failures stay exit 0" || bad "gh failure aborted ($rc)"

# --- 6. wired into both run paths ---------------------------------------------
# shellcheck source=scripts/tests/lib/runner-paths.sh
. "$ROOT/scripts/tests/lib/runner-paths.sh"
WF=$(runner_workflow "$ROOT")
grep -q 'rewrite-aeon-model-markers.sh' "$WF" \
  && ok "runner workflow calls rewrite-aeon-model-markers" \
  || bad "runner workflow missing rewrite call"
grep -q 'rewrite-aeon-model-markers.sh' "$ROOT/scripts/run-skill.sh" \
  && ok "run-skill.sh calls rewrite-aeon-model-markers" \
  || bad "run-skill.sh missing rewrite call"

echo "---"
echo "rewrite-aeon-model-markers: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
