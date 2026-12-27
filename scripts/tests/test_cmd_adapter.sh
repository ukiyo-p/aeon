#!/usr/bin/env bash
# cmd adapter tests: a fake `cmd` records its argv, env and stdin, then prints
# the real `cmd -p --output-format json` NDJSON shape (event frames + a final
# {type:"result"} line, checked against command-code 1.100.3).
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin"
fail=0
pass() { echo "ok   - $1"; }
bad()  { echo "FAIL - $1"; fail=1; }

cat > "$TMP/bin/cmd" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$@" > "$CMD_ARGS"
cat > "$CMD_ARGS.stdin"
{ echo "COMMAND_CODE_API_KEY=$COMMAND_CODE_API_KEY"; echo "HOME=$HOME"; } > "$CMD_ARGS.env"
[ -f "$HOME/.commandcode/mcp.json" ] && cp "$HOME/.commandcode/mcp.json" "$CMD_ARGS.mcp" || true
case "${CMD_FAKE:-ok}" in
  ok)
    printf '%s\n' \
      '{"type":"event","event":{"type":"run_start","sessionId":"cmd-test"}}' \
      '{"type":"event","event":{"type":"model_request_start","model":"deepseek/deepseek-v4.1-flash"}}' \
      '{"type":"result","subtype":"success","sessionId":"cmd-test","stopReason":"end_turn","usage":{"inputTokens":11,"outputTokens":6,"cacheReadTokens":3,"cacheWriteTokens":1},"durationMs":42,"finalText":"ok"}'
    ;;
  denied)
    printf '%s\n' \
      '{"type":"result","subtype":"error","usage":{"inputTokens":0,"outputTokens":0,"cacheReadTokens":0,"cacheWriteTokens":0},"durationMs":1,"finalText":"","error":"Error: Authentication failed. Please run \"cmd login\" first."}'
    exit 0
    ;;
  maxturns)
    printf '%s\n' \
      '{"type":"result","subtype":"max_turns","sessionId":"cmd-mt","usage":{"inputTokens":4,"outputTokens":2,"cacheReadTokens":0,"cacheWriteTokens":0},"durationMs":9,"finalText":"partial"}'
    exit 8
    ;;
  raw) echo "not json" ;;
esac
SH
chmod +x "$TMP/bin/cmd"
printf 'inspect this workspace' > "$TMP/prompt"

run_adapter() {  # run_adapter NAME [ENV=VAL...] -> envelope on $TMP/NAME.out
  local name=$1; shift
  mkdir -p "$TMP/$name-tmp"
  env CMD_ARGS="$TMP/$name.args" PATH="$TMP/bin:$PATH" RH_LIB="$ROOT/harness-adapter/lib" \
    RH_TMPDIR="$TMP/$name-tmp" RH_PROMPT_FILE="$TMP/prompt" RH_MODE=write \
    COMMAND_CODE_API_KEY=cc-test-key "$@" \
    bash "$ROOT/harness-adapter/adapters/cmd.sh" > "$TMP/$name.out" 2> "$TMP/$name.err"
}

# 1. defaults: json out, yolo/trust/skip-onboarding, default model, scratch HOME
run_adapter default
a="$TMP/default.args"
grep -qx -- '-p' "$a" && pass "passes -p" || bad "missing -p"
grep -qx -- '--output-format' "$a" && grep -qx -- 'json' "$a" && pass "passes --output-format json" || bad "missing --output-format json"
grep -qx -- '--yolo' "$a" && pass "passes --yolo" || bad "missing --yolo"
grep -qx -- '--trust' "$a" && pass "passes --trust" || bad "missing --trust"
grep -qx -- '--skip-onboarding' "$a" && pass "passes --skip-onboarding" || bad "missing --skip-onboarding"
grep -qx -- '--no-auto-update' "$a" && pass "passes --no-auto-update" || bad "missing --no-auto-update"
grep -qx -- '-m' "$a" && grep -qx -- 'deepseek/deepseek-v4.1-flash' "$a" && pass "default model deepseek/deepseek-v4.1-flash" || bad "default model not passed"
grep -qx 'COMMAND_CODE_API_KEY=cc-test-key' "$a.env" && pass "COMMAND_CODE_API_KEY reaches cmd" || bad "key not in env"
grep -qx "HOME=$TMP/default-tmp/cmd-home" "$a.env" && pass "scratch HOME under RH_TMPDIR" || bad "HOME not scratch"
[ "$(cat "$a.stdin")" = "inspect this workspace" ] && pass "prompt goes on stdin" || bad "prompt not on stdin"
o="$TMP/default.out"
[ "$(jq -r .result "$o")" = "ok" ] && pass "result from finalText" || bad "result: $(cat "$o")"
[ "$(jq -r .usage.input_tokens "$o")/$(jq -r .usage.output_tokens "$o")/$(jq -r .usage.cache_read_input_tokens "$o")/$(jq -r .usage.cache_creation_input_tokens "$o")" = "11/6/3/1" ] \
  && pass "token usage mapped (incl. cache write)" || bad "usage: $(cat "$o")"
[ "$(jq -r .session_id "$o")" = "cmd-test" ] && pass "session_id mapped" || bad "session_id missing"

# 2. overrides: model, max turns, MCP config
printf '{"mcpServers":{}}' > "$TMP/mcp.json"
run_adapter over RH_MODEL=deepseek/deepseek-v4-pro RH_MAX_TURNS=7 RH_MCP_CONFIG="$TMP/mcp.json"
a="$TMP/over.args"
grep -qx -- 'deepseek/deepseek-v4-pro' "$a" && ! grep -qx -- 'deepseek/deepseek-v4.1-flash' "$a" && pass "model override forwarded" || bad "model override"
grep -qx -- '--max-turns' "$a" && grep -qx -- '7' "$a" && pass "max turns forwarded" || bad "max turns"
[ -f "$a.mcp" ] && jq -e '.mcpServers' "$a.mcp" >/dev/null && pass "MCP config copied to ~/.commandcode/mcp.json" || bad "MCP config"
run_adapter dflt RH_MODEL=default
grep -qx -- 'deepseek/deepseek-v4.1-flash' "$TMP/dflt.args" && pass "model 'default' means deepseek/deepseek-v4.1-flash" || bad "model default"

# 3. compat rules + append system prompt are prepended
run_adapter prefix RH_COMPAT_RULES='- rule one' RH_APPEND_SYSTEM_PROMPT='extra sys'
[ "$(cat "$TMP/prefix.args.stdin")" = "$(printf -- '- rule one\nextra sys\n\ninspect this workspace')" ] \
  && pass "compat rules + append system prompt newline-joined" || bad "prefix: $(cat "$TMP/prefix.args.stdin")"

# 4. failures: subtype=error (even with exit 0), no key, non-JSON, max_turns partial ok
if run_adapter denied CMD_FAKE=denied; then bad "subtype=error should fail"; else
  grep -q 'Authentication failed' "$TMP/denied.err" && pass "subtype=error fails the run with the API error" || bad "error text lost"; fi
if run_adapter nokey COMMAND_CODE_API_KEY=; then bad "missing COMMAND_CODE_API_KEY should fail"; else pass "missing COMMAND_CODE_API_KEY fails closed"; fi
if run_adapter raw CMD_FAKE=raw; then bad "non-JSON output should fail"; else
  rc=0; run_adapter raw2 CMD_FAKE=raw || rc=$?; [ "$rc" = 3 ] && pass "non-JSON output exits 3" || bad "non-JSON rc=$rc"; fi
run_adapter mt CMD_FAKE=maxturns
[ "$(jq -r .result "$TMP/mt.out")" = "partial" ] && pass "max_turns returns partial finalText" || bad "max_turns result"
grep -q 'max-turns' "$TMP/mt.err" && pass "max_turns warns on stderr" || bad "max_turns warning missing"

[ "$fail" = 0 ] && echo 'cmd adapter tests passed' || { echo 'cmd adapter tests FAILED' >&2; exit 1; }
