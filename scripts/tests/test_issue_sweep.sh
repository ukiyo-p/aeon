#!/usr/bin/env bash
# issue-sweep.sh plans concrete MEMORY.md / repo-actions items and files only
# the ones no open or closed issue already covers.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
CHECK="$ROOT/scripts/issue-sweep.sh"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$TMP/bin" "$TMP/root/output/articles" "$TMP/root/memory"
cat > "$TMP/bin/gh" <<'STUB'
#!/usr/bin/env bash
if [ "$1" = issue ] && [ "$2" = list ]; then
  [ -n "${TEST_LIST_FAIL:-}" ] && exit 1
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
if [ "$1" = api ] && [ "$2" = -i ]; then
  path=$3
  name=${path##*/}
  name=${name//'%3A'/:}
  name=${name//'%3a'/:}
  if printf '%s\n' "${TEST_LABELS:-}" | grep -Fxq -- "$name"; then
    printf 'HTTP/2.0 200\r\n\r\n{}\n'
    exit 0
  fi
  printf 'HTTP/2.0 404\r\n\r\n{}\n'
  exit 1
fi
if [ "$1" = issue ] && [ "$2" = create ]; then
  [ -n "${TEST_CREATE_FAIL:-}" ] && exit 1
  printf '%s\n' "$*" >> "$TEST_CREATED"
  printf '%s\n' "https://github.com/acme/demo/issues/9"
  exit 0
fi
exit 1
STUB
chmod +x "$TMP/bin/gh"
export PATH="$TMP/bin:$PATH"
export TEST_ARGS="$TMP/args"
export TEST_NO_COLOR="$TMP/no-color"
export TEST_ISSUES="$TMP/issues.json"
export TEST_CREATED="$TMP/created"
export TEST_LABELS="ai-build
effort:S
effort:M"

fail() { echo "FAIL: $*" >&2; exit 1; }
expect() {
  local want=$1; shift
  set +e; out=$("$@" 2>"$TMP/err"); got=$?; set -e
  [ "$got" = "$want" ] || fail "$* exited $got, want $want (out: $out) (err: $(cat "$TMP/err"))"
  printf '%s' "$out"
}

echo '[]' > "$TEST_ISSUES"
cat > "$TMP/root/output/articles/repo-actions-2026-12-01.md" <<'EOF'
# Actions

## acme/demo

- Fix `scripts/notify.sh` so a flat button array still queues the alert.
- Operator should decide the export format.

## other/repo

- Add a retry loop in `lib/client.ts`.
EOF
cat > "$TMP/root/output/articles/repo-actions-2026-11-01.md" <<'EOF'
## acme/demo

- Add the old idea that a newer file replaced.
EOF
cat > "$TMP/root/memory/MEMORY.md" <<'EOF'
# Memory

## Next Priorities

- Restore `scripts/state_store.sh` reads on the demo fork.
- Fleet is healthy today.

## Lessons Learned

- Do not file this lesson as an issue.
EOF

out=$(expect 0 bash "$CHECK" plan "$TMP/root" acme/demo)
titles=$(printf '%s' "$out" | jq -r 'map(.title) | join(" | ")')
printf '%s' "$titles" | grep -q 'notify.sh' || fail "repo-actions item missing: $titles"
printf '%s' "$titles" | grep -q 'state_store.sh' || fail "MEMORY item missing: $titles"
printf '%s' "$titles" | grep -q 'export format' && fail "operator decision was filed"
printf '%s' "$titles" | grep -q 'old idea' && fail "an older repo-actions file was read"
printf '%s' "$titles" | grep -q 'retry loop' && fail "another repo's item was filed"
printf '%s' "$titles" | grep -q 'Fleet is healthy' && fail "a status line was filed"
grep -q -- '--state all' "$TEST_ARGS" || fail "must list open and closed issues"
printf '%s' "$out" | jq -e '
  .[0].effort == "S"
  and (.[0].body | test("Source: output/articles/repo-actions-2026-12-01.md"))
  and (.[0].body | test("(?m)^## Dependencies"))
  and (.[0].body | test("(?m)^## Related"))
' >/dev/null \
  || fail "plan item missing source, effort, or Dependencies/Related sections"

printf '%s' "$out" | jq -e '.[0].body | contains("## Dependencies\n\nNone.\n\n## Related\n\nNone.\n")' >/dev/null \
  || fail "an item without refs should declare no dependencies"

# refs in an item are split into blockers and related issues, without URLs
mkdir -p "$TMP/refs/output/articles" "$TMP/refs/memory"
cat > "$TMP/refs/output/articles/repo-actions-2026-12-01.md" <<'EOF'
## acme/demo

- Add caching to `lib/cache.ts`, blocked by #4 https://github.com/acme/demo/issues/4 and other/lib#7; see [#5](https://github.com/acme/demo/pull/5) and https://github.com/acme/demo/issues/6.
EOF
cat > "$TMP/refs/memory/MEMORY.md" <<'EOF'
## Next Priorities

- Restore `bin/upload` on demo after #34, following other/lib#8.
EOF
out=$(expect 0 bash "$CHECK" plan "$TMP/refs" acme/demo)
printf '%s' "$out" | jq -e '.[0].body | contains("blocked by #4 and other/lib#7; see #5 and #6.")
  and contains("## Dependencies\n\n- #4\n- other/lib#7\n\n## Related\n\n- #5\n- #6\n")
  and (contains("github.com") | not)' >/dev/null || fail "refs not split: $out"
printf '%s' "$out" | jq -e '.[1].body | contains("## Dependencies\n\nNone.\n\n## Related\n\n- other/lib#8\n")' >/dev/null \
  || fail "MEMORY refs not split: $out"

# inherited color and TTY settings must not reach gh's --json output
expect 0 env -u NO_COLOR GH_FORCE_TTY=0 CLICOLOR_FORCE=1 bash "$CHECK" plan "$TMP/root" acme/demo >/dev/null
[ "$(cat "$TEST_NO_COLOR")" = 1 ] || fail "NO_COLOR must be 1 on gh (got: $(cat "$TEST_NO_COLOR"))"

# a closed issue with the same words blocks a second filing
jq -nc '[{number: 3, title: "Fix scripts notify.sh so a flat button array still queues the alert", state: "CLOSED"}]' > "$TEST_ISSUES"
out=$(expect 0 bash "$CHECK" plan "$TMP/root" acme/demo)
printf '%s' "$out" | jq -e 'map(.title) | all(test("notify.sh") | not)' >/dev/null \
  || fail "closed issue did not dedupe"

# nothing new exits 1
jq -nc '[
  {number: 3, title: "Fix scripts notify.sh so a flat button array still queues the alert", state: "CLOSED"},
  {number: 4, title: "Restore scripts state_store.sh reads on the demo fork", state: "OPEN"}
]' > "$TEST_ISSUES"
expect 1 bash "$CHECK" plan "$TMP/root" acme/demo >/dev/null

# a truncated or unreadable list fails closed
echo '{"message":"nope"}' > "$TEST_ISSUES"
expect 2 bash "$CHECK" plan "$TMP/root" acme/demo >/dev/null
echo '[]' > "$TEST_ISSUES"
TEST_LIST_FAIL=1 expect 2 bash "$CHECK" plan "$TMP/root" acme/demo >/dev/null
unset TEST_LIST_FAIL
expect 2 bash "$CHECK" plan "$TMP/root" 'acme/demo;rm' >/dev/null
expect 2 bash "$CHECK" plan /no/such/root acme/demo >/dev/null

# file creates one labeled issue per planned item, and stops without retrying
echo '[]' > "$TEST_ISSUES"
plan=$(expect 0 bash "$CHECK" plan "$TMP/root" acme/demo)
printf '%s' "$plan" > "$TMP/plan.json"
: > "$TEST_CREATED"
filed=$(expect 0 bash "$CHECK" file "$TMP/root" acme/demo "$TMP/plan.json")
printf '%s' "$filed" | grep -q 'created https://github.com/acme/demo/issues/9' || fail "create did not print the url"
grep -q -- '--label ai-build' "$TEST_CREATED" || fail "create missing ai-build"
grep -q -- '--label effort:S' "$TEST_CREATED" || fail "create missing effort label"
[ "$(grep -c 'issue create' "$TEST_CREATED")" = "$(jq 'length' "$TMP/plan.json")" ] \
  || fail "create count does not match the plan"

set +e; TEST_CREATE_FAIL=1 bash "$CHECK" file "$TMP/root" acme/demo "$TMP/plan.json" >/dev/null 2>"$TMP/err"; got=$?; set -e
[ "$got" = 2 ] || fail "a failed create should exit 2, got $got (err: $(cat "$TMP/err"))"

# a missing label refuses the whole file
TEST_LABELS=ai-build expect 2 bash "$CHECK" file "$TMP/root" acme/demo "$TMP/plan.json" >/dev/null
export TEST_LABELS="ai-build
effort:S
effort:M"

# skill contract
SKILL="$ROOT/skills/issue-sweeper/SKILL.md"
[ -f "$SKILL" ] || fail "issue-sweeper skill missing"
has() { grep -Fq -- "$1" "$SKILL" || fail "issue-sweeper skill missing: $1"; }
has './scripts/issue-sweep.sh plan'
has './scripts/issue-sweep.sh file'
has './scripts/prd-ensure-labels.sh'
has 'ai-build'
has 'effort:'
has 'output/articles/repo-actions-'
has 'memory/MEMORY.md'
has 'ISSUE_SWEEP_OK'
has 'ISSUE_SWEEP_NONE'
has 'Do not file a duplicate'
has '## Dependencies'
has '## Related'

echo "issue-sweep: ok"
