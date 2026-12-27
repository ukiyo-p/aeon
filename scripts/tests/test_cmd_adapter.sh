#!/usr/bin/env bash
# cmd adapter tests: a fake `command-code` records its argv, env and stdin, then
# prints the real `command-code -p --output-format json` NDJSON shape (event
# frames + a final {type:"result"} line, checked against command-code 1.100.3).
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin" "$TMP/ws"
fail=0
pass() { echo "ok   - $1"; }
bad()  { echo "FAIL - $1"; fail=1; }

cat > "$TMP/bin/command-code" <<'SH'
#!/usr/bin/env bash
if [ "${1:-}" = mcp ]; then
  [ "${CMD_FAKE:-ok}" = nomcp ] && { echo "cannot write" >&2; exit 1; }
  mkdir -p "$HOME/.commandcode/projects/ws-slug"
  printf '{"mcpServers":{}}' > "$HOME/.commandcode/projects/ws-slug/mcp.json"
  exit 0
fi
printf '%s\n' "$@" > "$CMD_ARGS"
cat > "$CMD_ARGS.stdin"
{ echo "COMMAND_CODE_API_KEY=$COMMAND_CODE_API_KEY"; echo "HOME=$HOME"; } > "$CMD_ARGS.env"
cp "$HOME/.commandcode/config.json" "$CMD_ARGS.config"
[ -f "$HOME/.commandcode/projects/ws-slug/mcp.json" ] && cp "$HOME/.commandcode/projects/ws-slug/mcp.json" "$CMD_ARGS.mcp"
usage='"usage":{"inputTokens":20,"outputTokens":6,"cacheReadTokens":3,"cacheWriteTokens":2}'
case "${CMD_FAKE:-ok}" in
  ok)
    printf '%s\n' \
      '{"type":"event","event":{"type":"run_start","sessionId":"cmd-test"}}' \
      '{"type":"event","event":{"type":"model_request_start","model":"deepseek/deepseek-v4.1-flash"}}' \
      '{"type":"event","event":{"type":"tool_done","result":{"type":"result","finalText":"nested"}}}' \
      "{\"type\":\"result\",\"subtype\":\"success\",\"sessionId\":\"cmd-test\",\"stopReason\":\"end_turn\",$usage,\"durationMs\":42,\"finalText\":\"ok\"}"
    ;;
  json)
    n=0; [ -f "$CMD_ARGS.n" ] && n=$(cat "$CMD_ARGS.n"); n=$((n + 1)); echo "$n" > "$CMD_ARGS.n"
    text=nope; [ "$n" -gt 1 ] && text='{"a":1}'
    jq -cn --arg t "$text" '{type:"result",subtype:"success",usage:{},finalText:$t}'
    ;;
  denied)
    printf '%s\n' '{"type":"result","subtype":"error","usage":{"inputTokens":0,"outputTokens":0,"cacheReadTokens":0,"cacheWriteTokens":0},"durationMs":1,"finalText":"","error":"Error: Authentication failed."}'
    exit 3
    ;;
  err0)
    printf '%s\n' '{"type":"result","subtype":"error","usage":{},"finalText":"","error":{"message":"boom"}}'
    ;;
  maxturns)
    printf '%s\n' "{\"type\":\"result\",\"subtype\":\"max_turns\",\"sessionId\":\"cmd-mt\",\"stopReason\":\"max_turns\",$usage,\"durationMs\":9,\"finalText\":\"\"}"
    exit 8
    ;;
  badmodel) echo 'Error: unknown model "nope/nope".' >&2; exit 1 ;;
  fallback)
    case " $* " in *" nope/nope "*) echo 'Error: unknown model "nope/nope".' >&2; exit 1 ;; esac
    printf '%s\n' '{"type":"event","event":{"type":"model_request_start","model":"deepseek/deepseek-v4.1-flash"}}' \
      "{\"type\":\"result\",\"subtype\":\"success\",$usage,\"finalText\":\"ok\"}"
    ;;
  raw) echo "not json" ;;
esac
SH
chmod +x "$TMP/bin/command-code"
printf 'inspect this workspace' > "$TMP/prompt"

run_adapter() {  # run_adapter NAME [ENV=VAL...] -> envelope on $TMP/NAME.out
  local name=$1; shift
  mkdir -p "$TMP/$name-tmp"
  ( cd "$TMP/ws" && env CMD_ARGS="$TMP/$name.args" PATH="$TMP/bin:$PATH" RH_LIB="$ROOT/harness-adapter/lib" \
    RH_TMPDIR="$TMP/$name-tmp" RH_PROMPT_FILE="$TMP/prompt" RH_MODE=write \
    COMMAND_CODE_API_KEY=cc-test-key "$@" \
    bash "$ROOT/harness-adapter/adapters/cmd.sh" ) > "$TMP/$name.out" 2> "$TMP/$name.err"
}

# 1. defaults
run_adapter default
a="$TMP/default.args"
for flag in -p --output-format json --yolo --skip-onboarding --no-auto-update --no-session --no-plugins --model; do
  grep -qx -- "$flag" "$a" && pass "passes $flag" || bad "missing $flag"
done
grep -qx -- 'deepseek/deepseek-v4.1-flash' "$a" && pass "default model deepseek/deepseek-v4.1-flash" || bad "default model not passed"
grep -qx 'COMMAND_CODE_API_KEY=cc-test-key' "$a.env" && pass "COMMAND_CODE_API_KEY reaches cmd" || bad "key not in env"
grep -qx "HOME=$TMP/default-tmp/cmd-home" "$a.env" && pass "scratch HOME under RH_TMPDIR" || bad "HOME not scratch"
jq -e '.tasteLearning == false' "$a.config" >/dev/null && pass "taste learning off" || bad "taste learning on"
[ ! -f "$a.mcp" ] && pass "no MCP staging without MCP servers" || bad "unexpected MCP staging"
[ "$(cat "$a.stdin")" = "inspect this workspace" ] && pass "prompt goes on stdin" || bad "prompt not on stdin"
o="$TMP/default.out"
[ "$(jq -r .result "$o")" = "ok" ] && pass "result from finalText" || bad "result: $(cat "$o")"
[ "$(jq -r '.usage | [.input_tokens, .output_tokens, .cache_read_input_tokens, .cache_creation_input_tokens] | join("/")' "$o")" = "15/6/3/2" ] \
  && pass "token usage mapped with cache excluded from input" || bad "usage: $(cat "$o")"
[ "$(jq -r .session_id "$o")" = "cmd-test" ] && pass "session_id mapped" || bad "session_id missing"
[ "$(jq -r .model "$o")" = "deepseek/deepseek-v4.1-flash" ] && pass "model that ran reported" || bad "model missing"
eff=$(bash "$ROOT/scripts/effective-model.sh" cmd claude-sonnet-5-5 deepseek/deepseek-v4.1-flash < "$o" 2>/dev/null)
grep -qx 'SKILL_MODEL_SOURCE=reported' <<<"$eff" && pass "effective model comes from the run" || bad "effective model: $eff"

# 2. overrides
run_adapter over RH_MODEL=deepseek/deepseek-v4-pro RH_MAX_TURNS=7
a="$TMP/over.args"
grep -qx -- 'deepseek/deepseek-v4-pro' "$a" && ! grep -qx -- 'deepseek/deepseek-v4.1-flash' "$a" && pass "model override forwarded" || bad "model override"
grep -qx -- '--max-turns' "$a" && grep -qx -- '7' "$a" && pass "max turns forwarded" || bad "max turns"
run_adapter dflt RH_MODEL=default
grep -qx -- 'deepseek/deepseek-v4.1-flash' "$TMP/dflt.args" && pass "model 'default' means deepseek/deepseek-v4.1-flash" || bad "model default"

# 3. compat rules + append system prompt are prepended
run_adapter prefix RH_COMPAT_RULES='- rule one' RH_APPEND_SYSTEM_PROMPT='extra sys'
[ "$(cat "$TMP/prefix.args.stdin")" = "$(printf -- '- rule one\nextra sys\n\ninspect this workspace')" ] \
  && pass "compat rules + append system prompt newline-joined" || bad "prefix: $(cat "$TMP/prefix.args.stdin")"

# 4. MCP: only the run's servers are enabled; other project servers are disabled
printf '%s' '{"mcpServers":{"keep":{"type":"http","url":"https://x"},"drop":{"command":"d"}}}' > "$TMP/ws/.mcp.json"
mkdir -p "$TMP/ws/.commandcode"
printf '%s' '{"mcp":{"servers":[{"name":"legacy","command":"l"}]}}' > "$TMP/ws/.commandcode/settings.json"
printf '%s' '{"mcpServers":{"keep":{"type":"http","url":"https://x","headers":{"A":"v${HOME}"}}}}' > "$TMP/mcp.json"
run_adapter mcp RH_MCP_CONFIG="$TMP/mcp.json" RH_MCP_DROPPED=drop
m="$TMP/mcp.args.mcp"
jq -e '.mcpServers.keep.url == "https://x" and .mcpServers.keep.enabled != false' "$m" >/dev/null && pass "run MCP server staged" || bad "keep: $(cat "$m")"
jq -e '.mcpServers.drop.enabled == false and .mcpServers.legacy.enabled == false' "$m" >/dev/null \
  && pass "project servers outside the run config disabled" || bad "drop: $(cat "$m")"
[ "$(jq -r .mcpServers.keep.headers.A "$m")" = 'v$${HOME}' ] && pass "expanded MCP values are not expanded again" || bad "escape: $(cat "$m")"
run_adapter nomcpcfg
jq -e '[.mcpServers[].enabled] == [false, false, false]' "$TMP/nomcpcfg.args.mcp" >/dev/null \
  && pass "no run MCP config disables every project server" || bad "nomcpcfg: $(cat "$TMP/nomcpcfg.args.mcp")"
if run_adapter mcpfail CMD_FAKE=nomcp; then bad "failed MCP staging should fail"; else
  [ ! -f "$TMP/mcpfail.args" ] && pass "failed MCP staging fails closed" || bad "cmd ran without MCP staging"; fi
rm -rf "$TMP/ws/.mcp.json" "$TMP/ws/.commandcode"

# 5. structured output shim retries once
run_adapter schema CMD_FAKE=json RH_JSON_SCHEMA='{"type":"object","required":["a"]}'
[ "$(jq -r .result "$TMP/schema.out")" = '{"a":1}' ] && pass "schema retry returns valid JSON" || bad "schema: $(cat "$TMP/schema.out")"
rc=0; run_adapter schemabad RH_JSON_SCHEMA='{"type":"object"}' || rc=$?
[ "$rc" = 3 ] && pass "invalid schema output exits 3" || bad "schema rc=$rc"

# 6. failures
rc=0; run_adapter denied CMD_FAKE=denied || rc=$?
[ "$rc" = 1 ] && grep -q 'Authentication failed' "$TMP/denied.err" && pass "auth error fails with exit 1 and its message" || bad "denied rc=$rc"
rc=0; run_adapter err0 CMD_FAKE=err0 || rc=$?
[ "$rc" = 1 ] && grep -q 'boom' "$TMP/err0.err" && pass "error result fails even on exit 0" || bad "err0 rc=$rc"
rc=0; run_adapter mt CMD_FAKE=maxturns || rc=$?
[ "$rc" = 8 ] && grep -q 'max-turns' "$TMP/mt.err" && pass "max_turns fails the run" || bad "max_turns rc=$rc"
run_adapter fallback CMD_FAKE=fallback RH_MODEL=nope/nope
[ "$(jq -r .model "$TMP/fallback.out")" = "deepseek/deepseek-v4.1-flash" ] && grep -q 'cmd refused model nope/nope' "$TMP/fallback.err" \
  && pass "unknown model retries once on the default" || bad "fallback: $(cat "$TMP/fallback.err")"
rc=0; run_adapter badmodel CMD_FAKE=badmodel || rc=$?
[ "$rc" = 1 ] && grep -q 'unknown model' "$TMP/badmodel.err" && pass "CLI error on stderr is surfaced" || bad "badmodel rc=$rc"
if run_adapter nokey COMMAND_CODE_API_KEY=; then bad "missing COMMAND_CODE_API_KEY should fail"; else pass "missing COMMAND_CODE_API_KEY fails closed"; fi
rc=0; run_adapter raw CMD_FAKE=raw || rc=$?
[ "$rc" = 3 ] && pass "non-JSON output exits 3" || bad "non-JSON rc=$rc"

[ "$fail" = 0 ] && echo 'cmd adapter tests passed' || { echo 'cmd adapter tests FAILED' >&2; exit 1; }
