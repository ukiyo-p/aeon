#!/usr/bin/env bash
# cmd adapter - Command Code CLI (`cmd`, npm command-code) behind the Claude Code
# contract, authenticated with COMMAND_CODE_API_KEY (Command Code Studio API key;
# the Go/GOAT/Pro/Max plans all use the same CLI and key env).
#
# cmd quirks this adapter absorbs (checked against command-code 1.100.3 and its
# docs: quickstart + core-concepts/headless):
#   * headless: `cmd -p` with the query on stdin (or as the -p argument) plus
#     `--output-format json` emits NDJSON: event frames, then one final
#     {type:"result", subtype, finalText, usage{inputTokens,outputTokens,
#     cacheReadTokens,cacheWriteTokens}, sessionId?, error?} line. Parse line by
#     line; take the last type=result. subtype is success | error | max_turns.
#   * auth: COMMAND_CODE_API_KEY in the env (overrides ~/.commandcode/auth.json).
#     No OpenRouter path — same shape as cursor/droid/qwen.
#   * default model deepseek/deepseek-v4.1-flash: marked "(default)" by
#     `cmd --list-models` on 1.100.3. -m / --model passes through.
#   * permissions: headless blocks writes/shell without `--yolo`. Always pass
#     `--yolo` (like qwen's always-yolo); read-only relies on the wrapper OS
#     sandbox. `--trust` skips the one-time project trust prompt on a fresh HOME;
#     `--skip-onboarding` skips taste onboarding in CI; `--no-auto-update` keeps
#     the pinned install from self-updating mid-run.
#   * state: scratch HOME per run (like droid/cursor/qwen) so ~/.commandcode
#     auth/sessions/taste never touch the user's own. MCP: copy RH_MCP_CONFIG into
#     ~/.commandcode/mcp.json (user-scope; Command Code also reads project
#     .mcp.json, which we leave alone).
#   * exit codes: docs list 0 ok / 3 auth / 8 max-turns / …, but a typed error
#     result can still exit 0 (observed 1.100.3 with a bad key). Always honour
#     subtype=error as failure; accept max_turns with finalText as a partial ok.
#   * structured output: prompt-with-schema + validate + one retry (shim), like
#     droid/qwen/kimi.
#
# rh-meta-start - capability manifest source of truth (bin/generate-harnesses-json)
# {
#   "id": "cmd",
#   "label": "Command Code",
#   "cli": { "install": "npm i -g --ignore-scripts command-code@1.100.3", "bin": "cmd", "min_version": "1.100.3" },
#   "invoke": "cmd -p --output-format json --yolo --trust --skip-onboarding",
#   "round_trip": true,
#   "token_usage": "full",
#   "cost": false,
#   "read_only": "sandbox",
#   "structured_output": "shim",
#   "mcp": "native",
#   "max_turns": "native",
#   "claude_md": "native",
#   "default_model": "deepseek/deepseek-v4.1-flash",
#   "credentials": [
#     { "secret": "COMMAND_CODE_API_KEY", "kind": "api_key", "auth_mode": "native-key", "label": "Command Code API key", "get_url": "https://commandcode.ai/docs/studio#api-keys", "aeon_cmd": "./diel-cloud auth --harness cmd --key <key>" }
#   ],
#   "native_control_path": "run-harness"
# }
# rh-meta-end
set -uo pipefail
. "$RH_LIB/envelope.sh"
. "$RH_LIB/schema-retry.sh"

command -v cmd >/dev/null 2>&1 || { echo "Command Code CLI not found (npm i -g command-code)" >&2; exit 1; }
[ -n "${COMMAND_CODE_API_KEY:-}" ] || { echo "error: COMMAND_CODE_API_KEY is not set (./diel-cloud auth --harness cmd --key <key>)" >&2; exit 1; }

CMD_DEFAULT_MODEL="deepseek/deepseek-v4.1-flash"
MODEL="${RH_MODEL:-}"
{ [ -z "$MODEL" ] || [ "$MODEL" = "default" ]; } && MODEL="$CMD_DEFAULT_MODEL"

CMD_SCRATCH_HOME="$RH_TMPDIR/cmd-home"; mkdir -p "$CMD_SCRATCH_HOME/.commandcode"
export HOME="$CMD_SCRATCH_HOME"
# Env key takes precedence over auth.json; keep the scratch home clean.
if [ -n "${RH_MCP_CONFIG:-}" ] && [ -f "${RH_MCP_CONFIG:-}" ]; then
  cp "$RH_MCP_CONFIG" "$HOME/.commandcode/mcp.json"
fi

ARGS=(-p --output-format json --yolo --trust --skip-onboarding --no-auto-update -m "$MODEL")
[ -n "${RH_MAX_TURNS:-}" ] && ARGS+=(--max-turns "$RH_MAX_TURNS")

BASE="$(cat "$RH_PROMPT_FILE")"
PREFIX="${RH_COMPAT_RULES:-}"
[ -n "${RH_APPEND_SYSTEM_PROMPT:-}" ] && PREFIX="${PREFIX:+$PREFIX$'\n'}${RH_APPEND_SYSTEM_PROMPT}"
[ -n "$PREFIX" ] && BASE="${PREFIX}

${BASE}"

run_once() {  # run_once PROMPT -> sets RESULT/SID/TIN/TOUT/TCR/TCW/SUBTYPE/ERRMSG; returns cmd's rc
  local out="$RH_TMPDIR/cmd-out.ndjson" pf="$RH_TMPDIR/cmd-prompt.txt" rc last
  printf '%s' "$1" > "$pf"
  # Query on stdin (documented headless input method) keeps argv short.
  cmd "${ARGS[@]}" < "$pf" > "$out" 2>"$RH_TMPDIR/cmd.err"; rc=$?
  RESULT=""; SID=""; TIN=0; TOUT=0; TCR=0; TCW=0; SUBTYPE=""; ERRMSG=""
  last=$(grep -E '^\{.*"type"[[:space:]]*:[[:space:]]*"result"' "$out" 2>/dev/null | tail -1 || true)
  if [ -n "$last" ] && jq -e . >/dev/null 2>&1 <<<"$last"; then
    SUBTYPE=$(jq -r '.subtype // ""' <<<"$last")
    ERRMSG=$(jq -r '.error // ""' <<<"$last")
    RESULT=$(jq -r '.finalText // "" | if type == "string" then . else tojson end' <<<"$last")
    SID=$(jq -r '.sessionId // ""' <<<"$last")
    TIN=$(jq -r '.usage.inputTokens // 0' <<<"$last")
    TOUT=$(jq -r '.usage.outputTokens // 0' <<<"$last")
    TCR=$(jq -r '.usage.cacheReadTokens // 0' <<<"$last")
    TCW=$(jq -r '.usage.cacheWriteTokens // 0' <<<"$last")
  fi
  return $rc
}

PROMPT="$BASE"
[ -n "${RH_JSON_SCHEMA:-}" ] && PROMPT="${PROMPT}$(schema_prompt_suffix "$RH_JSON_SCHEMA")"

run_once "$PROMPT"; rc=$?
if [ "$SUBTYPE" = "error" ]; then
  echo "error: cmd returned an error result: $(printf '%s' "$ERRMSG" | tr '\n' ' ')" >&2
  [ $rc -ne 0 ] && exit $rc
  exit 1
fi
if [ -z "$SUBTYPE" ]; then
  if [ $rc -ne 0 ]; then
    echo "cmd exited $rc: $(tail -c 4000 "$RH_TMPDIR/cmd.err" | tr '\n' ' ')" >&2
    exit $rc
  fi
  echo "error: cmd returned non-JSON output; rejecting raw output" >&2
  wrap_raw_output < "$RH_TMPDIR/cmd-out.ndjson"
  exit 3
fi
if [ $rc -ne 0 ] && [ "$SUBTYPE" != "max_turns" ]; then
  echo "cmd exited $rc (subtype=$SUBTYPE): $(tail -c 4000 "$RH_TMPDIR/cmd.err" | tr '\n' ' ')" >&2
  exit $rc
fi
if [ "$SUBTYPE" = "max_turns" ]; then
  echo "warning: cmd hit --max-turns before a final answer; returning partial finalText" >&2
fi

if [ -n "${RH_JSON_SCHEMA:-}" ]; then
  RESULT="$(schema_extract_json "$RESULT")"
  if ! schema_validate "$RH_JSON_SCHEMA" "$RESULT"; then
    echo "structured output failed validation - retrying once" >&2
    run_once "${PROMPT}$(schema_retry_suffix)" || true
    if [ "$SUBTYPE" = "error" ]; then
      echo "error: cmd returned an error result on retry: $(printf '%s' "$ERRMSG" | tr '\n' ' ')" >&2
      exit 1
    fi
    RESULT="$(schema_extract_json "$RESULT")"
    if ! schema_validate "$RH_JSON_SCHEMA" "$RESULT"; then
      echo "structured output still invalid after retry" >&2
      exit 3
    fi
  fi
fi

emit_envelope "$RESULT" "${TIN:-0}" "${TOUT:-0}" "${TCR:-0}" "${TCW:-0}" "" "${SID:-}"
