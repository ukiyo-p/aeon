#!/usr/bin/env bash
# Contract: prd-issues always creates issues - no --create flag / plan-only mode.
# Run: bash scripts/tests/test_prd_issues_create_default.sh
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SKILL="$ROOT/skills/prd-issues/SKILL.md"
CONFIG="$ROOT/diel-cloud.yml"
fail=0
pass() { echo "ok   - $1"; }
bad()  { echo "FAIL - $1"; fail=1; }

[ -f "$SKILL" ] || { echo "FAIL - missing $SKILL"; exit 1; }
[ -f "$CONFIG" ] || { echo "FAIL - missing $CONFIG"; exit 1; }

# Config must not pass --create; empty var is the scheduled default.
if grep -E 'prd-issues:.*var:[[:space:]]*"--create"' "$CONFIG" >/dev/null; then
  bad "diel-cloud.yml prd-issues must not set var: \"--create\""
else
  pass "diel-cloud.yml prd-issues does not set var: \"--create\""
fi
if grep -E 'prd-issues:.*var:[[:space:]]*""' "$CONFIG" >/dev/null; then
  pass "diel-cloud.yml prd-issues uses empty var"
else
  bad "diel-cloud.yml prd-issues should use var: \"\""
fi

# Skill must not document a create flag or a plan-only exit.
if grep -nE '(^|[[:space:]])--create([[:space:]`]|$)' "$SKILL" >/dev/null; then
  bad "SKILL.md must not mention --create:"$'\n'"$(grep -nE '(^|[[:space:]])--create([[:space:]`]|$)' "$SKILL")"
else
  pass "SKILL.md has no --create flag"
fi

for needle in 'PRD_ISSUES_PLAN_ONLY' 'plan-only' 'preview-only'; do
  if grep -Fqi "$needle" "$SKILL"; then
    bad "SKILL.md must not retain $needle"
  else
    pass "SKILL.md has no $needle"
  fi
done

# Creating issues is mandatory after the plan.
grep -q 'gh issue create' "$SKILL" \
  && pass "SKILL.md still creates issues via gh issue create" \
  || bad "SKILL.md must instruct gh issue create"

grep -Eqi 'always proceed to create|Every run files issues|Creating issues is always on' "$SKILL" \
  && pass "SKILL.md states create is always on" \
  || bad "SKILL.md must state that creating issues is always on"

# ${var} still scopes the PRD source (path / URL), not create mode.
grep -q 'repo-relative' "$SKILL" && grep -qi 'HTTPS' "$SKILL" \
  && pass "SKILL.md keeps path/URL PRD selector in \${var}" \
  || bad "SKILL.md must keep path/URL PRD selector behavior"

grep -q 'watched-repos.md' "$SKILL" \
  && pass "SKILL.md still targets watched-repos.md" \
  || bad "SKILL.md must target watched-repos.md"

# Frontmatter default var stays empty (selector optional).
awk '
  /^---$/ { n++; next }
  n==1 && $0 ~ /^metadata:/ { inmeta=1; next }
  n==1 && inmeta && $0 ~ /^[^ \t#]/ { inmeta=0 }
  n==1 && inmeta && $0 ~ /^[ \t]+var:/ {
    line=$0; sub(/^[ \t]+var: */, "", line); gsub(/"/, "", line)
    if (line == "" || line ~ /^[[:space:]]*$/) exit 0
    exit 1
  }
  n>=2 { exit 2 }
' "$SKILL" \
  && pass "frontmatter metadata.var defaults to empty" \
  || bad "frontmatter metadata.var must default to empty"

[ "$fail" -eq 0 ] || exit 1
echo "ok - prd-issues create-default contract"
