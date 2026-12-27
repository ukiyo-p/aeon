#!/usr/bin/env bash
# cmd adapter - Command Code CLI (`command-code`, npm command-code) behind the
# Claude Code contract, authenticated with COMMAND_CODE_API_KEY (a Command Code
# Studio API key; the Go, GOAT, Pro and Max plans all use the same CLI and key).
#
# cmd quirks this adapter absorbs (checked against command-code 1.100.3 and its
# docs: quickstart + core-concepts/headless):
#   * headless: `-p` with the query on stdin plus `--output-format json` emits
#     NDJSON: event frames, then one final {type:"result", subtype, finalText,
#     usage{inputTokens,outputTokens,cacheReadTokens,cacheWriteTokens},
#     sessionId?, error?} line. subtype is success | error | max_turns.
#   * usage.inputTokens is the total prompt size, cache reads and writes
#     included, so both are subtracted to match the contract's input_tokens.
#   * auth: COMMAND_CODE_API_KEY in the env. No OpenRouter path.
#   * default model deepseek/deepseek-v4.1-flash: the CLI's own default, served
#     on every plan from Go up. An unknown id is refused before the run starts.
#   * permissions: headless blocks writes and shell without `--yolo`. Always
#     pass it (like qwen); read-only relies on the wrapper OS sandbox.
#   * state: scratch HOME per run, so ~/.commandcode never touches the user's
#     own. Taste learning is off so a run does not write .commandcode/taste into
#     the workspace.
#   * MCP: `--yolo` also trusts the project, so the CLI would start every server
#     in the workspace .mcp.json, including ones run-harness dropped. The local
#     scope (~/.commandcode/projects/<slug>/mcp.json) overrides the project, so
#     the run's config goes there and every other project server is disabled.
#   * exit codes: 3 is cmd's auth error but the contract's abnormal stop, so it
#     is reported as 1.
#   * structured output: prompt-with-schema + validate + one retry (shim).
#
# rh-meta-start - capability manifest source of truth (bin/generate-harnesses-json)
# {
#   "id": "cmd",
#   "label": "Command Code",
#   "cli": { "install": "npm i -g --ignore-scripts command-code@1.100.3", "bin": "command-code", "min_version": "1.100.3" },
#   "invoke": "command-code -p --output-format json --yolo --skip-onboarding < prompt",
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

command -v command-code >/dev/null 2>&1 || { echo "Command Code CLI not found (npm i -g command-code)" >&2; exit 1; }
[ -n "${COMMAND_CODE_API_KEY:-}" ] || { echo "error: COMMAND_CODE_API_KEY is not set (./diel-cloud auth --harness cmd --key <key>)" >&2; exit 1; }

CMD_DEFAULT_MODEL="deepseek/deepseek-v4.1-flash"
MODEL="${RH_MODEL:-}"
{ [ -z "$MODEL" ] || [ "$MODEL" = "default" ]; } && MODEL="$CMD_DEFAULT_MODEL"

CMD_SCRATCH_HOME="$RH_TMPDIR/cmd-home"; mkdir -p "$CMD_SCRATCH_HOME/.commandcode"
export HOME="$CMD_SCRATCH_HOME"
export COMMANDCODE_SKIP_UPDATES=1 DO_NOT_TRACK=1
printf '%s\n' '{"tasteLearning":false}' > "$HOME/.commandcode/config.json"

stage_mcp() {
  local run_cfg="$RH_TMPDIR/cmd-mcp-run.json" project="$RH_TMPDIR/cmd-mcp-project.json" f local_cfg
  printf '%s\n' '{"mcpServers":{}}' > "$run_cfg"
  if [ -n "${RH_MCP_CONFIG:-}" ] && [ -f "${RH_MCP_CONFIG:-}" ]; then
    jq -e 'type == "object"' "$RH_MCP_CONFIG" >/dev/null 2>&1 \
      || { echo "error: cmd MCP config is not a JSON object" >&2; exit 1; }
    cp "$RH_MCP_CONFIG" "$run_cfg"
  fi
  for f in .mcp.json .commandcode/settings.json .commandcode/settings.local.json; do
    [ -f "$f" ] && jq -r 'if type == "object" then
        ((.mcpServers // {} | if type == "object" then keys[] else empty end),
         (.mcp // {} | if type == "object" then (.servers // [] | if type == "array" then .[] else empty end) else empty end
          | if type == "object" then .name | strings else empty end))
      else empty end' "$f" 2>/dev/null
  done | jq -Rn '[inputs]' > "$project"

  jq -e '(.mcpServers // {}) | length > 0' "$run_cfg" >/dev/null 2>&1 \
    || jq -e 'length > 0' "$project" >/dev/null 2>&1 || return 0

  # Let the CLI name its own per-project directory rather than copy its slug rules.
  command-code mcp add-json --scope local diel-cloud-seed '{"type":"stdio","command":"true","enabled":false}' \
    </dev/null >/dev/null 2>"$RH_TMPDIR/cmd-mcp.err"
  local_cfg=$(find "$HOME/.commandcode/projects" -name mcp.json -type f 2>/dev/null | head -1)
  [ -n "$local_cfg" ] || { echo "error: cmd could not stage its MCP config: $(tail -c 500 "$RH_TMPDIR/cmd-mcp.err" | tr '\n' ' ')" >&2; exit 1; }

  # run-harness already expanded ${VAR}; cmd expands headers and env again.
  jq --slurpfile project "$project" '
    def literal: if type == "object" then
        with_entries(.value |= (if type == "string"
          then gsub("(?<v>\\$\\{[A-Za-z_][A-Za-z0-9_]*(:-[^}]*)?\\})"; "$\(.v)") else . end))
      else . end;
    {mcpServers: (
      ($project[0] | map({key: ., value: {transport: "stdio", command: "true", enabled: false}}) | from_entries)
      + ((.mcpServers // {}) | with_entries(.value |= (if type == "object"
          then (if has("headers") then .headers |= literal else . end)
             | (if has("env") then .env |= literal else . end)
          else . end))))}' "$run_cfg" > "$local_cfg" \
    || { echo "error: cmd could not write its MCP config" >&2; exit 1; }
}
stage_mcp

ARGS=(-p --output-format json --yolo --skip-onboarding --no-auto-update --no-session --no-plugins)
[ -n "${RH_MAX_TURNS:-}" ] && ARGS+=(--max-turns "$RH_MAX_TURNS")
ARGS+=(--model "$MODEL")

BASE="$(cat "$RH_PROMPT_FILE")"
PREFIX="${RH_COMPAT_RULES:-}"
[ -n "${RH_APPEND_SYSTEM_PROMPT:-}" ] && PREFIX="${PREFIX:+$PREFIX$'\n'}${RH_APPEND_SYSTEM_PROMPT}"
[ -n "$PREFIX" ] && BASE="${PREFIX}

${BASE}"

OUT="$RH_TMPDIR/cmd-out.ndjson"
ERR="$RH_TMPDIR/cmd.err"
printf '%s\n' "$ERR" "$OUT" >> "$RH_TMPDIR/rh-debug-files"

fail_with() {  # fail_with RC MESSAGE
  echo "$2" >&2
  case "$1" in 0|3) exit 1 ;; *) exit "$1" ;; esac
}

run_once() {  # run_once PROMPT -> sets RESULT/SID/TIN/TOUT/TCR/TCW/RAN_MODEL or exits
  local pf="$RH_TMPDIR/cmd-prompt.txt" rc last subtype
  printf '%s' "$1" > "$pf"
  command-code "${ARGS[@]}" < "$pf" > "$OUT" 2>"$ERR"; rc=$?
  # A config model meant for another harness (an OpenRouter-only id) is refused
  # before any work happens; run on the default instead, as codex does.
  if [ $rc -ne 0 ] && [ "$MODEL" != "$CMD_DEFAULT_MODEL" ] && [ ! -s "$OUT" ] \
     && grep -q 'Error: unknown model' "$ERR"; then
    echo "::warning::cmd refused model ${MODEL//[^A-Za-z0-9._:\/@+-]/_}; retried on $CMD_DEFAULT_MODEL" >&2
    MODEL="$CMD_DEFAULT_MODEL"
    ARGS[${#ARGS[@]}-1]="$MODEL"
    command-code "${ARGS[@]}" < "$pf" > "$OUT" 2>"$ERR"; rc=$?
  fi
  last=$(jq -cR 'fromjson? | objects | select(.type == "result")' "$OUT" 2>/dev/null | tail -1)
  if [ -z "$last" ]; then
    [ $rc -ne 0 ] && fail_with $rc "cmd exited $rc: $(tail -c 4000 "$ERR" | tr '\n' ' ')"
    echo "error: cmd returned non-JSON output; rejecting raw output" >&2
    wrap_raw_output < "$OUT"
    exit 3
  fi
  subtype=$(jq -r '.subtype // ""' <<<"$last")
  case "$subtype" in
    success) ;;
    error) fail_with $rc "error: cmd returned an error result: $(jq -r '.error // "" | if type == "string" then . else tojson end' <<<"$last" | tr '\n' ' ')" ;;
    max_turns) fail_with $rc "error: cmd reached its --max-turns limit before a final answer" ;;
    *) fail_with $rc "error: cmd returned an unknown result subtype '$subtype'" ;;
  esac
  [ $rc -ne 0 ] && fail_with $rc "cmd exited $rc: $(tail -c 4000 "$ERR" | tr '\n' ' ')"

  RESULT=$(jq -r '.finalText // "" | if type == "string" then . else tojson end' <<<"$last")
  SID=$(jq -r '.sessionId // ""' <<<"$last")
  read -r TIN TOUT TCR TCW <<<"$(jq -r '
    def n: if type == "number" and . > 0 then floor else 0 end;
    (.usage // {}) as $u
    | ($u.cacheReadTokens | n) as $cr | ($u.cacheWriteTokens | n) as $cw
    | [([($u.inputTokens | n) - $cr - $cw, 0] | max), ($u.outputTokens | n), $cr, $cw] | @tsv' <<<"$last")"
  RAN_MODEL=$(jq -rR 'fromjson? | objects | select(.type == "event") | .event | objects
    | select(.type == "model_request_start") | .model | strings' "$OUT" 2>/dev/null | head -1)
}

PROMPT="$BASE"
[ -n "${RH_JSON_SCHEMA:-}" ] && PROMPT="${PROMPT}$(schema_prompt_suffix "$RH_JSON_SCHEMA")"

run_once "$PROMPT"

if [ -n "${RH_JSON_SCHEMA:-}" ]; then
  RESULT="$(schema_extract_json "$RESULT")"
  if ! schema_validate "$RH_JSON_SCHEMA" "$RESULT"; then
    echo "structured output failed validation - retrying once" >&2
    run_once "${PROMPT}$(schema_retry_suffix)"
    RESULT="$(schema_extract_json "$RESULT")"
    if ! schema_validate "$RH_JSON_SCHEMA" "$RESULT"; then
      echo "structured output still invalid after retry" >&2
      exit 3
    fi
  fi
fi

emit_envelope "$RESULT" "${TIN:-0}" "${TOUT:-0}" "${TCR:-0}" "${TCW:-0}" "" "${SID:-}" "${RAN_MODEL:-}"
