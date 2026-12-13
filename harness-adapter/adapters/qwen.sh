#!/usr/bin/env bash
# Qwen Code CLI adapter: documented `qwen -p` headless mode, Token Plan auth.
# rh-meta-start
# {
#   "id": "qwen",
#   "label": "Qwen Code",
#   "cli": { "install": "npm install -g --ignore-scripts @qwen-code/qwen-code@0.29.10", "bin": "qwen", "min_version": "0.29.10" },
#   "invoke": "qwen -p <prompt> --output-format json --auth-type openai",
#   "round_trip": true,
#   "token_usage": "full",
#   "cost": false,
#   "read_only": "sandbox",
#   "structured_output": "shim",
#   "mcp": "native+overlay",
#   "max_turns": "native",
#   "claude_md": "native",
#   "default_model": "default",
#   "credentials": [
#     { "secret": "QWEN_API_KEY", "kind": "api_key", "auth_mode": "native-key", "label": "Qwen Token Plan API key", "get_url": "https://docs.qwencloud.com/token-plan/overview", "aeon_cmd": "./aeon auth --harness qwen --key <key>" }
#   ],
#   "native_control_path": "run-harness"
# }
# rh-meta-end
set -uo pipefail
. "$RH_LIB/envelope.sh"
. "$RH_LIB/schema-retry.sh"
command -v qwen >/dev/null 2>&1 || { echo "Qwen Code CLI not found (npm install -g --ignore-scripts @qwen-code/qwen-code@0.29.10)" >&2; exit 1; }
[ -n "${QWEN_API_KEY:-}" ] || { echo "qwen needs QWEN_API_KEY (a Qwen Token Plan API key; set it with: ./aeon secrets set QWEN_API_KEY --stdin)" >&2; exit 1; }
# Token Plan headless auth is env-only: map the dedicated secret onto the
# OpenAI-compatible env the CLI reads. No credentials are written to disk.
export OPENAI_API_KEY="$QWEN_API_KEY"
export OPENAI_BASE_URL="${QWEN_BASE_URL:-https://token-plan.maas.qwencloudapi.com/compatible-mode/v1}"
# Scratch HOME so the user's ~/.qwen is never read or written. MCP servers live
# in settings.json (run-harness already expanded ${VAR}s / dropped denied servers).
QWEN_HOME="$RH_TMPDIR/qwen-home"; mkdir -p "$QWEN_HOME/.qwen"; export HOME="$QWEN_HOME"
if [ -n "${RH_MCP_CONFIG:-}" ] && [ -f "${RH_MCP_CONFIG:-}" ]; then
  jq -n --slurpfile m "$RH_MCP_CONFIG" '{mcpServers: ($m[0].mcpServers // {})}' > "$HOME/.qwen/settings.json"
fi
BASE="$(cat "$RH_PROMPT_FILE")"; PREFIX="${RH_COMPAT_RULES:-}"
[ -n "${RH_APPEND_SYSTEM_PROMPT:-}" ] && PREFIX="${PREFIX:+$PREFIX$'\n'}${RH_APPEND_SYSTEM_PROMPT}"
# qwen has a native --append-system-prompt, so the compat preamble + operator
# append ride there instead of being prepended to the prompt.
# 0.29.10 headless mode rejects env-only auth ("No auth type is selected") without an explicit --auth-type.
ARGS=(--output-format json --auth-type openai)
[ -n "$PREFIX" ] && ARGS+=(--append-system-prompt "$PREFIX")
# "default" means "let Qwen Code use its own default" and is not forwarded.
[ -n "${RH_MODEL:-}" ] && [ "$RH_MODEL" != "default" ] && ARGS+=(-m "$RH_MODEL")
[ -n "${RH_MAX_TURNS:-}" ] && ARGS+=(--max-session-turns "$RH_MAX_TURNS")
# --yolo auto-approves tool use; read-only holds entirely via the wrapper OS
# sandbox (qwen's -p mode has no permission-layer gate of its own).
[ "${RH_MODE:-write}" != "read-only" ] && ARGS+=(--yolo)

OUT="$RH_TMPDIR/qwen-out.json"
# Failure evidence for run-harness's timeout dump (scratch is deleted on EXIT).
# Registered BEFORE the CLI call; the projects entry is a DIRECTORY because the
# chat JSONL's session id is minted at runtime ("newest file beneath" wins).
# Chat recording is on by default in 0.29.10 — no --debug needed.
printf '%s\n' "$RH_TMPDIR/qwen.err" "$OUT" "$QWEN_HOME/.qwen/projects" >> "$RH_TMPDIR/rh-debug-files"
run_once() {  # run_once PROMPT -> sets RESULT/usage/SID; returns qwen's rc
  qwen -p "$1" "${ARGS[@]}" > "$OUT" 2>"$RH_TMPDIR/qwen.err"
  local rc=$?
  [ $rc -ne 0 ] && return $rc
  # `qwen -p --output-format json` prints a JSON array whose last
  # {type:"result"} element carries result/is_error/usage/session_id.
  if ! jq -e 'type == "array"' "$OUT" >/dev/null 2>&1; then
    echo "error: qwen returned non-array output; rejecting raw output" >&2
    wrap_raw_output < "$OUT"
    exit 3
  fi
  local res="$RH_TMPDIR/qwen-result.json"
  jq -c '[.[] | select(.type == "result")] | last // empty' "$OUT" > "$res"
  if [ ! -s "$res" ]; then
    echo "error: qwen output has no result element" >&2
    exit 3
  fi
  # qwen can set is_error on a provider/auth failure even with exit 0.
  if [ "$(jq -r '.is_error // false' "$res")" = "true" ]; then
    echo "error: qwen returned an error result: $(jq -r '.result // "unknown error"' "$res" | tr '\n' ' ')" >&2
    exit 1
  fi
  RESULT=$(jq -r 'if (.result // null) != null then (.result | if type == "string" then . else tojson end) else "" end' "$res")
  if [ -z "$RESULT" ]; then
    echo "qwen produced no result text" >&2
    exit 3
  fi
  TIN=$(jq -r '.usage.input_tokens // .usage.prompt_tokens // 0' "$res")
  TOUT=$(jq -r '.usage.output_tokens // .usage.completion_tokens // 0' "$res")
  TCR=$(jq -r '.usage.cache_read_input_tokens // .usage.cache_read_tokens // 0' "$res")
  TCC=$(jq -r '.usage.cache_creation_input_tokens // 0' "$res")
  SID=$(jq -r '.session_id // ""' "$res")
  # Defensive: a build that omits usage gets a transparent char/4 estimate of
  # the assembled input + result rather than a misleading 0/0; real counts win.
  if [ "${TIN:-0}" = "0" ] && [ "${TOUT:-0}" = "0" ]; then
    TIN=$(( ${#BASE} / 4 )); TOUT=$(( ${#RESULT} / 4 ))
    echo "note: qwen result carried no token usage — reporting a char/4 estimate (in~$TIN out~$TOUT)" >&2
  fi
  return 0
}

# structured output: no native flag -> prompt-with-schema + validate + one retry
PROMPT="$BASE"
[ -n "${RH_JSON_SCHEMA:-}" ] && PROMPT="${PROMPT}$(schema_prompt_suffix "$RH_JSON_SCHEMA")"

run_once "$PROMPT"
rc=$?
if [ $rc -ne 0 ]; then
  # Headless errors arrive as JSON on stdout (stderr can be empty), so tail both.
  msg="$(tail -c 4000 "$RH_TMPDIR/qwen.err" | tr '\n' ' ')"
  [ -s "$OUT" ] && msg="$msg $(tail -c 2000 "$OUT" | tr '\n' ' ')"
  echo "qwen exited $rc: $msg" >&2
  exit $rc
fi

if [ -n "${RH_JSON_SCHEMA:-}" ]; then
  RESULT="$(schema_extract_json "$RESULT")"
  if ! schema_validate "$RH_JSON_SCHEMA" "$RESULT"; then
    echo "structured output failed validation — retrying once" >&2
    run_once "${PROMPT}$(schema_retry_suffix)" || true
    RESULT="$(schema_extract_json "$RESULT")"
    if ! schema_validate "$RH_JSON_SCHEMA" "$RESULT"; then
      echo "structured output still invalid after retry" >&2
      exit 3
    fi
  fi
fi
emit_envelope "$RESULT" "${TIN:-0}" "${TOUT:-0}" "${TCR:-0}" "${TCC:-0}" "" "${SID:-}"
