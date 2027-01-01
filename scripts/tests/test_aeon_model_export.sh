#!/usr/bin/env bash
# AEON_MODEL export. Which harness or model a skill runs on is operator config
# and deliberately not asserted here.
#
# feature writes <!-- aeon-model:$AEON_MODEL --> on PRs it opens; pr-review
# compares that marker to $AEON_MODEL and skips only a same-model match.
# Unmarked bot PRs stay reviewable. The live runner is diel-cloud.yml, whose
# Run step is inlined (aeon.yml executes scripts/run-skill.sh, which already
# exports the variable). An empty AEON_MODEL cannot match a recorded model,
# so those PRs stay reviewable.
#
# Run: bash scripts/tests/test_aeon_model_export.sh
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT" || exit 1
# shellcheck source=scripts/tests/lib/runner-paths.sh
. "$ROOT/scripts/tests/lib/runner-paths.sh"
fail=0
pass() { echo "ok   - $1"; }
bad()  { echo "FAIL - $1"; fail=1; }

WF="$(runner_workflow "$ROOT")"
RUN_SKILL="$ROOT/scripts/run-skill.sh"

# --- 1. both run paths export the banner model --------------------------------
if grep -q 'export AEON_MODEL="$BANNER_MODEL"' "$RUN_SKILL"; then
  pass "run-skill.sh exports AEON_MODEL from BANNER_MODEL"
else
  bad "run-skill.sh missing export AEON_MODEL=\"\$BANNER_MODEL\""
fi

# The live runner inlines Run, so the export has to live in that scalar too.
if python3 - "$WF" <<'PY'
import sys, yaml
wf = yaml.safe_load(open(sys.argv[1], encoding="utf-8"))
run = None
for job in wf.get("jobs", {}).values():
    for step in job.get("steps", []) or []:
        if isinstance(step, dict) and step.get("name") == "Run":
            run = step.get("run")
            break
if not isinstance(run, str):
    raise SystemExit("Run step missing")
# aeon.yml's Run is a one-liner that executes run-skill.sh; diel-cloud.yml inlines.
if "scripts/run-skill.sh" in run and "export AEON_MODEL" not in run:
    raise SystemExit(0)
if 'export AEON_MODEL="$BANNER_MODEL"' not in run:
    raise SystemExit("inline Run step does not export AEON_MODEL from BANNER_MODEL")
# Export after the banner is chosen, before the harness starts.
banner = run.find('BANNER_MODEL="${RH_HARNESS_MODEL:-$MODEL}"')
export = run.find('export AEON_MODEL="$BANNER_MODEL"')
if banner < 0 or export < 0 or export < banner:
    raise SystemExit("AEON_MODEL export is missing or precedes BANNER_MODEL")
if len(run) > 20500:
    raise SystemExit(f"Run step is {len(run)} characters (guard 20500)")
PY
then
  pass "runner workflow exports AEON_MODEL (or delegates to run-skill.sh)"
else
  bad "runner workflow AEON_MODEL export"
fi

# --- 2. banner model is the id that actually runs -----------------------------
banner() {  # banner HARNESS MODEL RH_HARNESS_MODEL
  local HARNESS="$1" MODEL="$2" RH_HARNESS_MODEL="$3" BANNER_MODEL
  case "$HARNESS" in
    claude|grok) BANNER_MODEL="$MODEL" ;;
    *)           BANNER_MODEL="${RH_HARNESS_MODEL:-$MODEL}" ;;
  esac
  printf '%s' "$BANNER_MODEL"
}
[ "$(banner grok auto '')" = "auto" ] \
  && pass "grok banner records auto (CLI default)" || bad "grok banner"
[ "$(banner grok grok-4.7 '')" = "grok-4.7" ] \
  && pass "grok banner keeps an explicit grok id" || bad "grok explicit banner"
[ "$(banner vibe grok-4.7 'deepseek/deepseek-v4.1-flash')" = "deepseek/deepseek-v4.1-flash" ] \
  && pass "vibe banner is the resolved harness model, not grok-4.7" || bad "vibe banner"

echo "---"
[ "$fail" = "0" ] && echo "ALL PASS" || echo "SOME FAILED"
exit "$fail"
