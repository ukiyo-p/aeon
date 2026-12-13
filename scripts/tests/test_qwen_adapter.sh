#!/usr/bin/env bash
# Tests for harness-adapter/adapters/qwen.sh — the Qwen Code CLI adapter.
#
# A fake `qwen` on PATH records its argv and the auth/HOME env it sees, then
# replays a canned `--output-format json` array (system event + a final
# {type:"result"} element, the real headless shape). Fixture/retry/call-count
# knobs exercise the structured-output prompt shim's one retry. No network, no
# real credential: QWEN_API_KEY is a dummy test value throughout.
set -uo pipefail

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin" "$TMP/emptybin"

fail=0
ok() { echo "ok   - $1"; }
bad() { echo "FAIL - $1"; fail=1; }

# shellcheck source=../../harness-adapter/lib/envelope.sh
. "$ROOT/harness-adapter/lib/envelope.sh"

# Fake qwen: records argv + the env the adapter mapped, counts invocations,
# replays $QWEN_FIXTURE (or $QWEN_FIXTURE_RETRY on the second call), and can
# exit non-zero via $QWEN_RC — with a stderr detail, or (when $QWEN_RC_FIXTURE
# is set) with that JSON fixture on stdout and an empty stderr, the real
# headless failure shape.
cat > "$TMP/bin/qwen" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$@" > "$QWEN_ARGS"
{
  printf 'OPENAI_API_KEY=%s\n' "${OPENAI_API_KEY:-}"
  printf 'OPENAI_BASE_URL=%s\n' "${OPENAI_BASE_URL:-}"
  printf 'HOME=%s\n' "$HOME"
} > "$QWEN_ENV"
echo x >> "$QWEN_CALLS"
# QWEN_CHAT=1: mimic 0.29.10's default chat recording under the scratch HOME,
# and snapshot the debug-file registry AS SEEN AT CLI TIME (pins that the
# adapter registers its evidence BEFORE the invocation, not after).
if [ "${QWEN_CHAT:-0}" = 1 ]; then
  mkdir -p "$HOME/.qwen/projects/fake-proj/chats"
  printf '{"type":"user","message":"fake chat event"}\n' > "$HOME/.qwen/projects/fake-proj/chats/fake-session.jsonl"
  cat "$RH_TMPDIR/rh-debug-files" > "$QWEN_ARGS.prereg" 2>/dev/null || : > "$QWEN_ARGS.prereg"
fi
if [ "${QWEN_RC:-0}" != 0 ]; then
  if [ -n "${QWEN_RC_FIXTURE:-}" ]; then
    cat "$QWEN_RC_FIXTURE"
  else
    echo "fake qwen stderr detail" >&2
  fi
  exit "$QWEN_RC"
fi
if [ -n "${QWEN_FIXTURE_RETRY:-}" ] && [ "$(wc -l < "$QWEN_CALLS")" -gt 1 ]; then
  cat "$QWEN_FIXTURE_RETRY"
else
  cat "$QWEN_FIXTURE"
fi
SH
chmod +x "$TMP/bin/qwen"
printf 'inspect this workspace' > "$TMP/prompt"

cat > "$TMP/success.json" <<'JSON'
[{"type":"system","subtype":"init","session_id":"qwen-test"},{"type":"result","subtype":"success","is_error":false,"result":"ok","usage":{"input_tokens":10,"output_tokens":5,"cache_read_input_tokens":2,"cache_creation_input_tokens":0},"session_id":"qwen-test"}]
JSON
cat > "$TMP/error.json" <<'JSON'
[{"type":"result","subtype":"error_during_execution","is_error":true,"result":"Authentication failed.","usage":{},"session_id":"err"}]
JSON
cat > "$TMP/nousage.json" <<'JSON'
[{"type":"result","is_error":false,"result":"hello world","session_id":"qwen-test"}]
JSON
cat > "$TMP/noresult.json" <<'JSON'
[{"type":"system","subtype":"init"}]
JSON
cat > "$TMP/autherr.json" <<'JSON'
[{"type":"system","subtype":"init"},{"type":"result","subtype":"error_during_execution","is_error":true,"error":{"message":"No auth type is selected. Please configure an auth type (e.g. via settings or `--auth-type`) before running in non-interactive mode."},"session_id":"err"}]
JSON
printf 'this is not json\n' > "$TMP/raw.txt"
cat > "$TMP/badjson.json" <<'JSON'
[{"type":"result","is_error":false,"result":"not json","usage":{"input_tokens":10,"output_tokens":5},"session_id":"qwen-test"}]
JSON
cat > "$TMP/goodjson.json" <<'JSON'
[{"type":"result","is_error":false,"result":"{\"score\": 4}","usage":{"input_tokens":10,"output_tokens":5},"session_id":"qwen-test"}]
JSON
cat > "$TMP/fenced.json" <<'JSON'
[{"type":"result","is_error":false,"result":"```json\n{\"score\": 4}\n```","usage":{"input_tokens":10,"output_tokens":5},"session_id":"qwen-test"}]
JSON
cat > "$TMP/prose.json" <<'JSON'
[{"type":"result","is_error":false,"result":"Here you go: {\"score\": 4} hope that helps","usage":{"input_tokens":10,"output_tokens":5},"session_id":"qwen-test"}]
JSON
SCHEMA='{"type":"object","required":["score"]}'

# run_qwen NAME [MODE] -> envelope on stdout, adapter rc. Fixture/env knobs
# (QWEN_FIXTURE, QWEN_FIXTURE_RETRY, QWEN_RC, QWEN_RC_FIXTURE, QWEN_BASE_URL, RH_MODEL,
# RH_MAX_TURNS, RH_COMPAT_RULES, RH_APPEND_SYSTEM_PROMPT, RH_JSON_SCHEMA,
# RH_MCP_CONFIG) are passed as prefix assignments on the call.
run_qwen() {
  local name=$1 mode=${2:-write} tmpd="$TMP/$1-tmp"
  mkdir -p "$tmpd"
  : > "$TMP/calls"
  QWEN_ARGS="$TMP/$name.args" QWEN_ENV="$TMP/$name.env" QWEN_CALLS="$TMP/calls" \
    QWEN_FIXTURE="${QWEN_FIXTURE:-$TMP/success.json}" QWEN_FIXTURE_RETRY="${QWEN_FIXTURE_RETRY:-}" \
    QWEN_RC="${QWEN_RC:-0}" QWEN_RC_FIXTURE="${QWEN_RC_FIXTURE:-}" QWEN_CHAT="${QWEN_CHAT:-0}" \
    QWEN_API_KEY="${QWEN_API_KEY:-qk-test-dummy}" \
    QWEN_BASE_URL="${QWEN_BASE_URL:-}" \
    PATH="$TMP/bin:$PATH" \
    RH_LIB="$ROOT/harness-adapter/lib" RH_TMPDIR="$tmpd" RH_PROMPT_FILE="$TMP/prompt" \
    RH_MODE="$mode" RH_MODEL="${RH_MODEL:-}" RH_MAX_TURNS="${RH_MAX_TURNS:-}" \
    RH_COMPAT_RULES="${RH_COMPAT_RULES:-}" RH_APPEND_SYSTEM_PROMPT="${RH_APPEND_SYSTEM_PROMPT:-}" \
    RH_JSON_SCHEMA="${RH_JSON_SCHEMA:-}" RH_MCP_CONFIG="${RH_MCP_CONFIG:-}" \
    bash "$ROOT/harness-adapter/adapters/qwen.sh" 2>"$TMP/stderr"
}
got() { jq -r "$1" <<<"$ENV_OUT"; }
calls() { wc -l < "$TMP/calls" | tr -d ' '; }

# --- 1. success envelope + argv + env mapping + HOME isolation ---------------
ENV_OUT=$(run_qwen success write)
if jq -e . >/dev/null 2>&1 <<<"$ENV_OUT"; then ok "adapter emits a JSON envelope"; else bad "no JSON envelope: $ENV_OUT $(cat "$TMP/stderr")"; fi
if validate_envelope <<<"$ENV_OUT"; then ok "envelope passes validate_envelope"; else bad "envelope fails validate_envelope"; fi
[ "$(got .result)" = ok ] && ok "result text from the last result element" || bad "result=$(got .result)"
[ "$(got .usage.input_tokens):$(got .usage.output_tokens):$(got .usage.cache_read_input_tokens):$(got .usage.cache_creation_input_tokens)" = "10:5:2:0" ] \
  && ok "usage 10/5/2/0 forwarded" || bad "usage: $(jq -c .usage <<<"$ENV_OUT")"
[ "$(got .session_id)" = qwen-test ] && ok "session id kept" || bad "session_id=$(got .session_id)"
[ "$(got 'has("total_cost_usd")')" = false ] && ok "no cost key (qwen reports no USD cost)" || bad "unexpected total_cost_usd"
grep -qx -- '-p' "$TMP/success.args" && ok "prompt passed via -p" || bad "-p missing"
[ "$(sed -n '2p' "$TMP/success.args")" = "inspect this workspace" ] \
  && ok "-p carries the prompt verbatim" || bad "prompt arg: $(sed -n '2p' "$TMP/success.args")"
grep -qx -- '--output-format' "$TMP/success.args" && grep -qx -- 'json' "$TMP/success.args" \
  && ok "--output-format json requested" || bad "--output-format json missing"
[ "$(grep -A1 -x -- '--auth-type' "$TMP/success.args" | tail -1)" = openai ] \
  && ok "--auth-type openai passed (headless rejects env-only auth)" || bad "--auth-type: $(grep -A1 -x -- '--auth-type' "$TMP/success.args")"
grep -qx -- '--yolo' "$TMP/success.args" && ok "write mode passes --yolo" || bad "write mode omitted --yolo"
grep -qx -- '-m' "$TMP/success.args" && bad "empty model must not pass -m" || ok "no model override -> no -m"
grep -qx -- '--append-system-prompt' "$TMP/success.args" && bad "empty prefix must not pass --append-system-prompt" \
  || ok "no compat/append -> no --append-system-prompt"
grep -qx -- '--max-session-turns' "$TMP/success.args" && bad "unset max turns must not pass --max-session-turns" \
  || ok "no max turns -> no --max-session-turns"
grep -qx "OPENAI_API_KEY=qk-test-dummy" "$TMP/success.env" \
  && ok "QWEN_API_KEY env-mapped onto OPENAI_API_KEY" || bad "OPENAI_API_KEY mapping: $(cat "$TMP/success.env")"
grep -qx 'OPENAI_BASE_URL=https://token-plan.maas.qwencloudapi.com/compatible-mode/v1' "$TMP/success.env" \
  && ok "default Token Plan base URL" || bad "base URL: $(grep OPENAI_BASE_URL "$TMP/success.env")"
grep -qx "HOME=$TMP/success-tmp/qwen-home" "$TMP/success.env" \
  && ok "HOME is the scratch dir under RH_TMPDIR" || bad "HOME: $(grep '^HOME=' "$TMP/success.env")"
[ ! -e "$TMP/success-tmp/qwen-home/.qwen/settings.json" ] \
  && ok "no MCP config -> no settings.json written" || bad "settings.json written without RH_MCP_CONFIG"

# --- 2. read-only holds --yolo back ------------------------------------------
run_qwen readonly read-only >/dev/null
grep -qx -- '--yolo' "$TMP/readonly.args" && bad "read-only run received --yolo" || ok "read-only mode omits --yolo"
[ "$(grep -A1 -x -- '--auth-type' "$TMP/readonly.args" | tail -1)" = openai ] \
  && ok "read-only also passes --auth-type openai" || bad "read-only --auth-type: $(grep -A1 -x -- '--auth-type' "$TMP/readonly.args")"

# --- 3. model forwarding ------------------------------------------------------
RH_MODEL=qwen3-coder-plus run_qwen model write >/dev/null
[ "$(grep -A1 -x -- '-m' "$TMP/model.args" | tail -1)" = qwen3-coder-plus ] \
  && ok "explicit model forwarded via -m" || bad "-m value: $(grep -A1 -x -- '-m' "$TMP/model.args")"
RH_MODEL=default run_qwen modeldefault write >/dev/null
grep -qx -- '-m' "$TMP/modeldefault.args" && bad "'default' model must not pass -m" || ok "'default' model -> no -m"

# --- 4. max turns -------------------------------------------------------------
RH_MAX_TURNS=30 run_qwen turns write >/dev/null
[ "$(grep -A1 -x -- '--max-session-turns' "$TMP/turns.args" | tail -1)" = 30 ] \
  && ok "max turns forwarded via --max-session-turns" || bad "turns: $(grep -A1 -x -- '--max-session-turns' "$TMP/turns.args")"

# --- 5. compat rules + operator append ride --append-system-prompt ------------
RH_COMPAT_RULES='- rule one' RH_APPEND_SYSTEM_PROMPT='- operator note' run_qwen prefix read-only >/dev/null
grep -qx -- '--append-system-prompt' "$TMP/prefix.args" || bad "--append-system-prompt missing"
[ "$(tail -2 "$TMP/prefix.args")" = "$(printf '%s\n' '- rule one' '- operator note')" ] \
  && ok "compat + append newline-joined into --append-system-prompt" || bad "prefix value: $(tail -2 "$TMP/prefix.args")"
[ "$(sed -n '2p' "$TMP/prefix.args")" = "inspect this workspace" ] \
  && ok "prefix not prepended to the prompt" || bad "prompt polluted: $(sed -n '2p' "$TMP/prefix.args")"
RH_COMPAT_RULES='- rule one' run_qwen compatonly read-only >/dev/null
[ "$(tail -1 "$TMP/compatonly.args")" = '- rule one' ] \
  && ok "compat rules alone still forwarded" || bad "compat-only value: $(tail -1 "$TMP/compatonly.args")"

# --- 6. failure paths ---------------------------------------------------------
QWEN_FIXTURE="$TMP/error.json" run_qwen iserr write >/dev/null
rc=$?
[ "$rc" = 1 ] && ok "is_error:true with exit 0 fails the run (exit 1)" || bad "is_error rc=$rc, want 1"
grep -q "error result" "$TMP/stderr" && ok "is_error diagnostics name the error result" || bad "is_error stderr: $(cat "$TMP/stderr")"

QWEN_RC=7 run_qwen exit7 write >/dev/null
rc=$?
[ "$rc" = 7 ] && ok "CLI exit code propagated (7)" || bad "exit7 rc=$rc, want 7"
grep -q "qwen exited 7" "$TMP/stderr" && grep -q "fake qwen stderr detail" "$TMP/stderr" \
  && ok "non-zero exit reports the stderr tail" || bad "exit7 stderr: $(cat "$TMP/stderr")"

# Headless failure shape: JSON error on stdout, empty stderr (the live CI
# "qwen exited 1: " blind spot) — the adapter must surface the stdout error.
QWEN_RC=1 QWEN_RC_FIXTURE="$TMP/autherr.json" run_qwen rcstdout write >/dev/null
rc=$?
[ "$rc" = 1 ] && ok "stdout-only JSON error propagates the exit code (1)" || bad "rcstdout rc=$rc, want 1"
grep -q "qwen exited 1" "$TMP/stderr" && grep -q "No auth type is selected" "$TMP/stderr" \
  && ok "stdout JSON error text surfaced on stderr despite empty CLI stderr" || bad "rcstdout stderr: $(cat "$TMP/stderr")"

QWEN_FIXTURE="$TMP/raw.txt" run_qwen raw write >/dev/null
rc=$?
[ "$rc" = 3 ] && ok "non-JSON output rejected with exit 3" || bad "raw rc=$rc, want 3"
grep -q "rh-wrap-fallback" "$TMP/stderr" && ok "raw output goes through wrap_raw_output" || bad "raw stderr: $(cat "$TMP/stderr")"

QWEN_FIXTURE="$TMP/noresult.json" run_qwen nores write >/dev/null
rc=$?
[ "$rc" = 3 ] && ok "array without a result element exits 3" || bad "noresult rc=$rc, want 3"
grep -q "no result element" "$TMP/stderr" && ok "missing result element named on stderr" || bad "noresult stderr: $(cat "$TMP/stderr")"

# --- 7. usage absent -> transparent char/4 estimate ---------------------------
if ENV_OUT=$(QWEN_FIXTURE="$TMP/nousage.json" run_qwen nousage write); then rc=0; else rc=$?; fi
[ "$rc" = 0 ] && ok "missing usage still succeeds" || bad "nousage rc=$rc"
[ "$(got .usage.input_tokens):$(got .usage.output_tokens)" = "5:2" ] \
  && ok "char/4 estimate of prompt (22/4) and result (11/4)" || bad "estimate: $(jq -c .usage <<<"$ENV_OUT")"
grep -q "char/4 estimate" "$TMP/stderr" && ok "estimate disclosed on stderr" || bad "nousage stderr: $(cat "$TMP/stderr")"

# --- 8. structured output: prompt shim + one retry ----------------------------
if ENV_OUT=$(QWEN_FIXTURE="$TMP/goodjson.json" RH_JSON_SCHEMA="$SCHEMA" run_qwen schemaclean write); then rc=0; else rc=$?; fi
[ "$rc" = 0 ] && [ "$(calls)" = 1 ] && ok "clean schema response: one call, exit 0" || bad "schemaclean rc=$rc calls=$(calls)"
[ "$(got .result)" = '{"score": 4}' ] && ok "clean JSON passed through untouched" || bad "schemaclean result=$(got .result)"

if ENV_OUT=$(QWEN_FIXTURE="$TMP/fenced.json" RH_JSON_SCHEMA="$SCHEMA" run_qwen fenced write); then rc=0; else rc=$?; fi
[ "$rc" = 0 ] && [ "$(calls)" = 1 ] && jq -e '.score == 4' <<<"$(got .result)" >/dev/null 2>&1 \
  && ok "markdown fences recovered without a retry" || bad "fenced rc=$rc calls=$(calls) result=$(got .result)"

if ENV_OUT=$(QWEN_FIXTURE="$TMP/prose.json" RH_JSON_SCHEMA="$SCHEMA" run_qwen prose write); then rc=0; else rc=$?; fi
[ "$rc" = 0 ] && [ "$(calls)" = 1 ] && jq -e '.score == 4' <<<"$(got .result)" >/dev/null 2>&1 \
  && ok "prose-wrapped JSON recovered without a retry" || bad "prose rc=$rc calls=$(calls) result=$(got .result)"

if ENV_OUT=$(QWEN_FIXTURE="$TMP/badjson.json" QWEN_FIXTURE_RETRY="$TMP/goodjson.json" RH_JSON_SCHEMA="$SCHEMA" run_qwen retry write); then rc=0; else rc=$?; fi
[ "$rc" = 0 ] && [ "$(calls)" = 2 ] && jq -e '.score == 4' <<<"$(got .result)" >/dev/null 2>&1 \
  && ok "invalid response retried exactly once, then succeeds" || bad "retry rc=$rc calls=$(calls) result=$(got .result)"
grep -q "retrying once" "$TMP/stderr" && ok "retry disclosed on stderr" || bad "retry stderr: $(cat "$TMP/stderr")"

QWEN_FIXTURE="$TMP/badjson.json" RH_JSON_SCHEMA="$SCHEMA" run_qwen persistent write >/dev/null
rc=$?
[ "$rc" = 3 ] && [ "$(calls)" = 2 ] \
  && ok "persistently invalid response exits 3 after one retry" || bad "persistent rc=$rc calls=$(calls)"
grep -q "still invalid after retry" "$TMP/stderr" && ok "persistent failure named on stderr" || bad "persistent stderr: $(cat "$TMP/stderr")"

# --- 9. MCP overlay mirrors into the scratch HOME -----------------------------
printf '%s\n' '{"mcpServers":{"glim":{"type":"http","url":"https://glim.sh/mcp"}}}' > "$TMP/mcp.json"
RH_MCP_CONFIG="$TMP/mcp.json" run_qwen mcp write >/dev/null
SETTINGS="$TMP/mcp-tmp/qwen-home/.qwen/settings.json"
if [ -f "$SETTINGS" ] && jq -e '.mcpServers == {"glim":{"type":"http","url":"https://glim.sh/mcp"}}' "$SETTINGS" >/dev/null 2>&1; then
  ok "RH_MCP_CONFIG mirrored into scratch ~/.qwen/settings.json"
else
  bad "settings.json missing or wrong: $(cat "$SETTINGS" 2>/dev/null)"
fi
grep -qx "HOME=$TMP/mcp-tmp/qwen-home" "$TMP/mcp.env" \
  && ok "MCP run uses the scratch HOME, not the real one" || bad "mcp HOME: $(grep '^HOME=' "$TMP/mcp.env")"

# --- 10. base URL override ----------------------------------------------------
QWEN_BASE_URL=https://example.test/v1 run_qwen baseurl write >/dev/null
grep -qx 'OPENAI_BASE_URL=https://example.test/v1' "$TMP/baseurl.env" \
  && ok "QWEN_BASE_URL overrides the Token Plan endpoint" || bad "override: $(grep OPENAI_BASE_URL "$TMP/baseurl.env")"

# --- 11. fail closed: missing key / missing binary ----------------------------
mkdir -p "$TMP/nokey-tmp"
env -u QWEN_API_KEY PATH="$TMP/bin:$PATH" RH_LIB="$ROOT/harness-adapter/lib" \
  RH_TMPDIR="$TMP/nokey-tmp" RH_PROMPT_FILE="$TMP/prompt" RH_MODE=write \
  bash "$ROOT/harness-adapter/adapters/qwen.sh" >/dev/null 2>"$TMP/stderr"
rc=$?
[ "$rc" = 1 ] && grep -q "needs QWEN_API_KEY" "$TMP/stderr" \
  && ok "missing QWEN_API_KEY exits 1 and names the secret" || bad "nokey rc=$rc stderr=$(cat "$TMP/stderr")"

mkdir -p "$TMP/nobin-tmp"
env PATH="$TMP/emptybin" QWEN_API_KEY=qk-test-dummy RH_LIB="$ROOT/harness-adapter/lib" \
  RH_TMPDIR="$TMP/nobin-tmp" RH_PROMPT_FILE="$TMP/prompt" RH_MODE=write \
  "$(command -v bash)" "$ROOT/harness-adapter/adapters/qwen.sh" >/dev/null 2>"$TMP/stderr"
rc=$?
[ "$rc" = 1 ] && grep -q "not found" "$TMP/stderr" \
  && ok "missing qwen binary exits 1 with install hint" || bad "nobin rc=$rc stderr=$(cat "$TMP/stderr")"

# --- 12. failure-evidence registration (rh-debug-files) -----------------------
# A wrapper timeout deletes the scratch dir; the registry is what lets
# run-harness dump the CLI's stderr/stdout and the chat JSONL first. The
# projects entry must be the DIRECTORY (session id is minted at runtime).
QWEN_CHAT=1 run_qwen debugreg write >/dev/null
REG="$TMP/debugreg-tmp/rh-debug-files"
if [ -f "$REG" ] && grep -qx "$TMP/debugreg-tmp/qwen.err" "$REG" \
  && grep -qx "$TMP/debugreg-tmp/qwen-out.json" "$REG" \
  && grep -qx "$TMP/debugreg-tmp/qwen-home/.qwen/projects" "$REG"; then
  ok "rh-debug-files registers qwen.err, qwen-out.json and the projects dir"
else
  bad "rh-debug-files wrong or missing: $(cat "$REG" 2>/dev/null)"
fi
if [ "$(wc -l < "$TMP/debugreg.args.prereg" | tr -d ' ')" = 3 ]; then
  ok "registration precedes the CLI invocation (registry already full at CLI time)"
else
  bad "registry at CLI time: $(cat "$TMP/debugreg.args.prereg" 2>/dev/null)"
fi
[ -f "$TMP/debugreg-tmp/qwen-home/.qwen/projects/fake-proj/chats/fake-session.jsonl" ] \
  && ok "chat JSONL lands under the registered projects dir (scratch HOME)" \
  || bad "fake chat JSONL missing under scratch HOME"

[ "$fail" -eq 0 ] && echo "all qwen adapter checks passed"
exit "$fail"
