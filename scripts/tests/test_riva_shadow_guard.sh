#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
RUN_SH="$ROOT/scripts/run-skill.sh"   # Run-step body, extracted from the workflow
SKILL="$ROOT/skills/vuln-scanner/SKILL.md"
CAPS="$ROOT/scripts/resolve-riva-capabilities.sh"

run_resolver() {
  local selector="$1" envfile
  envfile="$(mktemp -t riva-shadow-env.XXXXXX)"
  (
    cd "$ROOT"
    set +u
    SKILL_NAME=vuln-scanner
    SKILL_VAR="$selector"
    GITHUB_ENV="$envfile"
    ALL_SECRETS=secret GH_GLOBAL=secret GH_TOKEN=secret GITHUB_TOKEN=secret AEON_GH_TOKEN=secret
    RESEND_API_KEY=secret RESEND_FROM=secret RESEND_REPLY_TO=secret XAI_API_KEY=secret
    source "$CAPS"
    [ "$SHADOW_MODE" = 1 ]
    [ "$SKILL_MODE" = read-only ]
    [[ "$-" != *u* ]]
    for key in ALL_SECRETS GH_GLOBAL GH_TOKEN GITHUB_TOKEN AEON_GH_TOKEN RESEND_API_KEY RESEND_FROM RESEND_REPLY_TO XAI_API_KEY; do
      ! declare -p "$key" >/dev/null 2>&1 || exit 22
    done
    ! grep -q '^RIVA_SHADOW_MODE=' "$envfile"
    grep -q '^SKILL_MODE=read-only$' "$envfile"
  ) || { rm -f "$envfile"; return 1; }
  rm -f "$envfile"
}

for selector in shadow compare shadow:owner/repo compare:owner/repo; do
  run_resolver "$selector"
done

# A normal scan must retain its configured capability tier and credentials.
(
  cd "$ROOT"
  SKILL_NAME=vuln-scanner
  SKILL_VAR=owner/repo
  GH_TOKEN=kept
  GITHUB_ENV=/dev/null
  source "$CAPS"
  [ "$SHADOW_MODE" = 0 ]
  [ -n "${GH_TOKEN:-}" ]
)

grep -q 'resolve-riva-capabilities.sh' "$RUN_SH"
# Scheduled runs execute diel-cloud.yml's inline Run body, not run-skill.sh.
LIVE="$ROOT/.github/workflows/diel-cloud.yml"
if [ -f "$LIVE" ]; then
  grep -q 'source scripts/resolve-riva-capabilities.sh' "$LIVE"
  grep -q 'unset ALL_SECRETS GH_GLOBAL GH_TOKEN GITHUB_TOKEN AEON_GH_TOKEN' "$LIVE"
fi
grep -q 'SHADOW_MODE.*!=.*1' "$RUN_SH"
grep -q 'If `KERNEL=shadow`' "$SKILL"
grep -q 'do not execute A5' "$SKILL"
echo "ok - Riva shadow mode is workflow-isolated and comparison-only"
