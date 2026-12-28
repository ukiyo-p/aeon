#!/usr/bin/env bash
# AEON_MODEL export + pr-review harness/model resolution.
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
CFG="$(config_file "$ROOT")"
RUN_SKILL="$ROOT/scripts/run-skill.sh"
RESOLVE="$ROOT/scripts/resolve-harness.sh"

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
# Guard keeps the inlined Run step readable; marker rewrite lives in its own
# post-run step so this budget does not absorb that logic.
if len(run) > 21000:
    raise SystemExit(f"Run step is {len(run)} characters (guard 21000)")
text = open(sys.argv[1], encoding="utf-8").read()
if "rewrite-aeon-model-markers.sh" not in text:
    raise SystemExit("runner workflow missing rewrite-aeon-model-markers.sh")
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
  # Mirror run-skill.sh / diel-cloud.yml: grok omit-model sentinels → CLI default.
  if [ "$HARNESS" = grok ]; then
    case "$BANNER_MODEL" in
      auto|default|"") BANNER_MODEL="grok-4.7" ;;
    esac
  fi
  printf '%s' "$BANNER_MODEL"
}
[ "$(banner grok auto '')" = "grok-4.7" ] \
  && pass "grok banner resolves auto to CLI default" || bad "grok banner"
[ "$(banner grok grok-4.7 '')" = "grok-4.7" ] \
  && pass "grok banner keeps an explicit grok id" || bad "grok explicit banner"
[ "$(banner vibe grok-4.7 'deepseek/deepseek-v4.1-flash')" = "deepseek/deepseek-v4.1-flash" ] \
  && pass "vibe banner is the resolved harness model, not grok-4.7" || bad "vibe banner"

# --- 3. live config: feature on grok + auto, pr-review on cmd + GLM, pr-rework on vibe + DeepSeek 1214 ---
# Unquoted harness:/model: is silently ignored (skill_entry.sh requires quotes).
# cmd forwards catalog ids as MODEL_ARG. vibe stages OpenRouter provider ids
# (anything with a `/`) as the or-cheap alias name and leaves MODEL_ARG empty —
# flash-1214 takes that path, same as deepseek/deepseek-v4.1-flash.
# grok `auto` omits --model; AEON_MODEL resolves to the CLI default (grok-4.7).
ENTRY=$(bash "$ROOT/scripts/skill_entry.sh" pr-review "$CFG")
case "$ENTRY" in
  *'harness: "cmd"'*) pass "pr-review harness override is double-quoted" ;;
  *) bad "pr-review harness override missing or unquoted (got: $ENTRY)" ;;
esac
case "$ENTRY" in
  *'model: "z-ai/glm-5.3-flash"'*) pass "pr-review model is the cmd-supported GLM 5.3 Flash id" ;;
  *) bad "pr-review model override (got: $ENTRY)" ;;
esac
REWORK_ENTRY=$(bash "$ROOT/scripts/skill_entry.sh" pr-rework "$CFG")
case "$REWORK_ENTRY" in
  *'harness: "vibe"'*) pass "pr-rework harness override is double-quoted" ;;
  *) bad "pr-rework harness override missing or unquoted (got: $REWORK_ENTRY)" ;;
esac
case "$REWORK_ENTRY" in
  *'model: "deepseek/deepseek-v4.1-flash-1214"'*) pass "pr-rework model is the vibe-supported DeepSeek 1214 id" ;;
  *) bad "pr-rework model override (got: $REWORK_ENTRY)" ;;
esac
FEATURE_ENTRY=$(bash "$ROOT/scripts/skill_entry.sh" feature "$CFG")
case "$FEATURE_ENTRY" in
  *'harness: "grok"'*) pass "feature harness override is double-quoted" ;;
  *) bad "feature harness override missing or unquoted (got: $FEATURE_ENTRY)" ;;
esac
case "$FEATURE_ENTRY" in
  *'model: "auto"'*) pass "feature model is auto" ;;
  *) bad "feature model override (got: $FEATURE_ENTRY)" ;;
esac

# cmd has no OpenRouter path; without COMMAND_CODE_API_KEY auth is none.
# Native Mistral auth would ignore the DeepSeek pick on vibe; resolve as OpenRouter.
get() {
  local key="$1" skill="$2"
  env -u MISTRAL_API_KEY -u COMMAND_CODE_API_KEY -u INPUT_HARNESS -u INPUT_MODEL -u HARNESS_MODEL \
    bash "$RESOLVE" "$skill" 2>/dev/null | sed -n "s/^${key}=//p"
}
[ "$(get HARNESS pr-review)" = "cmd" ] \
  && pass "live config: pr-review resolves to cmd" || bad "live pr-review harness (got '$(get HARNESS pr-review)')"
[ "$(get HARNESS_MODEL pr-review)" = "z-ai/glm-5.3-flash" ] \
  && pass "live config: pr-review HARNESS_MODEL is GLM 5.3 Flash" || bad "live pr-review model (got '$(get HARNESS_MODEL pr-review)')"
[ "$(get MODEL_ARG pr-review)" = "z-ai/glm-5.3-flash" ] \
  && pass "live config: cmd MODEL_ARG forwards the GLM catalog id" || bad "live pr-review MODEL_ARG (got '$(get MODEL_ARG pr-review)')"
[ "$(get AUTH_MODE pr-review)" = "none" ] \
  && pass "live config: pr-review cmd auth is none without COMMAND_CODE_API_KEY" || bad "live pr-review auth (got '$(get AUTH_MODE pr-review)')"
[ "$(get HARNESS pr-rework)" = "vibe" ] \
  && pass "live config: pr-rework resolves to vibe" || bad "live pr-rework harness (got '$(get HARNESS pr-rework)')"
[ "$(get HARNESS_MODEL pr-rework)" = "deepseek/deepseek-v4.1-flash-1214" ] \
  && pass "live config: pr-rework HARNESS_MODEL is DeepSeek V4.1 Flash 1214" || bad "live pr-rework model (got '$(get HARNESS_MODEL pr-rework)')"
[ -z "$(get MODEL_ARG pr-rework)" ] \
  && pass "live config: vibe MODEL_ARG stays empty (staged alias)" || bad "live pr-rework MODEL_ARG"
[ "$(get AUTH_MODE pr-rework)" = "openrouter" ] \
  && pass "live config: pr-rework vibe auth is OpenRouter without MISTRAL_API_KEY" || bad "live pr-rework auth (got '$(get AUTH_MODE pr-rework)')"
[ "$(get HARNESS feature)" = "grok" ] \
  && pass "live config: feature stays on grok" || bad "live feature harness (got '$(get HARNESS feature)')"

# feature's grok banner vs pr-review's GLM banner must differ, otherwise
# pr-review would skip the bot PRs as bot-same-model once receipts exist.
FEATURE_MODEL=$(banner grok auto '')
REVIEW_MODEL=$(get HARNESS_MODEL pr-review)
if [ -n "$FEATURE_MODEL" ] && [ -n "$REVIEW_MODEL" ] && [ "$FEATURE_MODEL" != "$REVIEW_MODEL" ]; then
  pass "feature ($FEATURE_MODEL) and pr-review ($REVIEW_MODEL) resolve to different models"
else
  bad "feature/pr-review models are not distinct ($FEATURE_MODEL vs $REVIEW_MODEL)"
fi
# Pre-run AEON_MODEL resolution + post-run rewrite must both be wired so a
# leftover <!-- aeon-model:auto --> never sticks on a feature PR.
if grep -q 'BANNER_MODEL="grok-4.7"' "$RUN_SKILL" \
   && grep -q 'rewrite-aeon-model-markers.sh' "$RUN_SKILL"; then
  pass "run-skill.sh resolves grok auto and rewrites leftover markers"
else
  bad "run-skill.sh missing auto→grok-4.7 resolve or marker rewrite"
fi
if grep -q 'BANNER_MODEL="grok-4.7"' "$WF" \
   && grep -q 'rewrite-aeon-model-markers.sh' "$WF"; then
  pass "runner workflow resolves grok auto and rewrites leftover markers"
else
  bad "runner workflow missing auto→grok-4.7 resolve or marker rewrite"
fi

echo "---"
[ "$fail" = "0" ] && echo "ALL PASS" || echo "SOME FAILED"
exit "$fail"
