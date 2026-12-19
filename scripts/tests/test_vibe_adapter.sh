#!/usr/bin/env bash
# Tests for harness-adapter/adapters/vibe.sh — the Mistral Vibe adapter.
#
# A fake `vibe` on PATH records its argv, snapshots the --prompt-file it was
# handed, replays a canned `--output json` message array, and writes a canned
# export.json into whatever --output-dir it was given. Those are the three
# surfaces vibe 3.2.3 exposes and the adapter depends on, each measured against
# the real binary: --prompt-file reads the prompt INSTEAD of -p TEXT (and implies
# headless mode), --output-dir writes export.json on EVERY exit including
# failures, where "usage" is null, and cost_usd is a float only when the model
# config prices tokens. Fixture knobs exercise the export-missing / usage-null
# fallbacks and the structured-output retry. No network, no Mistral key.
set -uo pipefail

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin"

fail=0
ok() { echo "ok   - $1"; }
bad() { echo "FAIL - $1"; fail=1; }

# shellcheck source=../../harness-adapter/lib/envelope.sh
. "$ROOT/harness-adapter/lib/envelope.sh"

# Fake vibe: records argv, snapshots the prompt file AS SEEN AT CLI TIME (pins
# that the adapter writes it before invoking, not after), counts invocations,
# replays $VIBE_FIXTURE (or $VIBE_FIXTURE_RETRY from the second call on), and
# copies $VIBE_EXPORT_FIXTURE into the --output-dir it was passed. An empty
# $VIBE_EXPORT_FIXTURE writes no export at all — a build that stopped emitting
# one, which the adapter must survive on its char/4 fallback.
cat > "$TMP/bin/vibe" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$@" > "$VIBE_ARGS"
echo x >> "$VIBE_CALLS"
outdir=""; promptfile=""; prev=""
for a in "$@"; do
  case "$prev" in
    --output-dir)  outdir="$a" ;;
    --prompt-file) promptfile="$a" ;;
  esac
  prev="$a"
done
[ -n "$promptfile" ] && cat "$promptfile" > "$VIBE_ARGS.prompt" 2>/dev/null
if [ -n "$outdir" ] && [ -n "${VIBE_EXPORT_FIXTURE:-}" ]; then
  mkdir -p "$outdir"
  if [ -n "${VIBE_EXPORT_FIXTURE_RETRY:-}" ] && [ "$(wc -l < "$VIBE_CALLS")" -gt 1 ]; then
    cat "$VIBE_EXPORT_FIXTURE_RETRY" > "$outdir/export.json"
  else
    cat "$VIBE_EXPORT_FIXTURE" > "$outdir/export.json"
  fi
fi
if [ "${VIBE_RC:-0}" != 0 ]; then
  echo "fake vibe stderr detail" >&2
  exit "$VIBE_RC"
fi
if [ -n "${VIBE_FIXTURE_RETRY:-}" ] && [ "$(wc -l < "$VIBE_CALLS")" -gt 1 ]; then
  cat "$VIBE_FIXTURE_RETRY"
else
  cat "$VIBE_FIXTURE"
fi
SH
chmod +x "$TMP/bin/vibe"
printf 'inspect this workspace' > "$TMP/prompt"   # 22 chars -> char/4 estimate 5

# The 3.x `--output json` shape: an array of history entries, assistant content
# being an array of {type:"text"} parts. It carries no usage — that is exactly
# why the adapter reads export.json.
vibe_session() {  # vibe_session TEXT -> a one-reply message array (TEXT json-escaped)
  jq -cn --arg t "$1" '
    [ {type:"message", role:"user", sessionId:"sess-array",
       content:[{type:"text", text:"inspect this workspace"}]},
      {type:"message", role:"assistant", sessionId:"sess-array",
       content:[{type:"text", text:$t}]} ]'
}
vibe_session AEON_VIBE_OK > "$TMP/session.json"        # 12 chars -> estimate 3
vibe_session 'not json' > "$TMP/badjson.json"
vibe_session '{"score": 4}' > "$TMP/goodjson.json"

# export.json as 3.2.3 writes it on success: real counts propagated from the
# upstream response, a float cost_usd (the model config priced the tokens), and
# the authoritative session_id.
cat > "$TMP/export.json" <<'JSON'
{"schema_version":1,"vibe_version":"3.2.3","session_id":"sess-export","started_at":"2026-12-13T10:00:00Z","ended_at":"2026-12-13T10:00:04Z","exit_code":0,"outcome":"completed","stop_reason":"end_turn","error":null,"journal_dir":"/scratch/session","limits":{},"steps":[],"config":{"active_model":"or-cheap"},"usage":{"input_tokens":11,"output_tokens":7,"cached_input_tokens":3,"total_tokens":18},"cost_usd":0.0000128}
JSON
# cost_usd null: nothing was priced for this run at all.
sed 's/"cost_usd":0.0000128/"cost_usd":null/' "$TMP/export.json" > "$TMP/export-nocost.json"
# aeon's actual path, measured on 3.2.3: the staged OpenRouter config omits
# input_price/output_price and vibe DEFAULTS them to 0.0, so cost_usd comes back
# as the float 0.0 — not null. That 0 means "unpriced", not "free".
sed 's/"cost_usd":0.0000128/"cost_usd":0.0/' "$TMP/export.json" > "$TMP/export-zerocost.json"
# A run that failed before any model call still writes the export, with nulls.
cat > "$TMP/export-nousage.json" <<'JSON'
{"schema_version":1,"vibe_version":"3.2.3","session_id":null,"exit_code":1,"outcome":"config_error","stop_reason":null,"error":{"message":"Missing MISTRAL_API_KEY environment variable for mistral provider","code":null},"usage":null,"cost_usd":null}
JSON
sed -e 's/"session_id":"sess-export"/"session_id":"sess-retry"/' \
    -e 's/"input_tokens":11,"output_tokens":7,"cached_input_tokens":3,"total_tokens":18/"input_tokens":22,"output_tokens":9,"cached_input_tokens":4,"total_tokens":31/' \
    "$TMP/export-nocost.json" > "$TMP/export-retry.json"
SCHEMA='{"type":"object","required":["score"]}'

# Staged ~/.vibe/config.toml as scripts/install-harness.sh writes it (the OpenRouter
# path): top-level active_model holds the ALIAS, [[models]] maps alias -> the real
# provider id. The adapter resolves export.json's config.active_model through it.
mkdir -p "$TMP/vh-alias"
cat > "$TMP/vh-alias/config.toml" <<'TOML'
active_model = "or-cheap"

[[providers]]
name = "openrouter"
api_base = "https://openrouter.ai/api/v1"
api_key_env_var = "OPENROUTER_API_KEY"
api_style = "openai"

[[models]]
name = "mistralai/mistral-5-nano"
provider = "openrouter"
alias = "or-cheap"

[[models]]
name = "mistralai/mistral-medium-3-5"
provider = "openrouter"
alias = "or-medium"
TOML

# run_vibe NAME [MODE] -> envelope on stdout, adapter rc. Knobs (VIBE_FIXTURE,
# VIBE_FIXTURE_RETRY, VIBE_EXPORT_FIXTURE, VIBE_EXPORT_FIXTURE_RETRY, VIBE_RC,
# VIBE_HOME, RH_MODEL, RH_MAX_TURNS, RH_COMPAT_RULES, RH_APPEND_SYSTEM_PROMPT,
# RH_JSON_SCHEMA) are passed as prefix assignments on the call. Every call site
# below runs inside a command substitution, so those assignments cannot leak
# into the next test. VIBE_HOME defaults to a nonexistent dir so no test can
# read the real ~/.vibe.
run_vibe() {
  local name=$1 mode=${2:-write} tmpd="$TMP/$1-tmp"
  mkdir -p "$tmpd"
  : > "$TMP/calls"
  VIBE_ARGS="$TMP/$name.args" VIBE_CALLS="$TMP/calls" \
    VIBE_FIXTURE="${VIBE_FIXTURE:-$TMP/session.json}" VIBE_FIXTURE_RETRY="${VIBE_FIXTURE_RETRY:-}" \
    VIBE_EXPORT_FIXTURE="${VIBE_EXPORT_FIXTURE-$TMP/export.json}" \
    VIBE_EXPORT_FIXTURE_RETRY="${VIBE_EXPORT_FIXTURE_RETRY:-}" \
    VIBE_RC="${VIBE_RC:-0}" \
    VIBE_HOME="${VIBE_HOME:-$TMP/no-such-vibe-home}" \
    PATH="$TMP/bin:$PATH" \
    RH_LIB="$ROOT/harness-adapter/lib" RH_TMPDIR="$tmpd" RH_PROMPT_FILE="$TMP/prompt" \
    RH_MODE="$mode" RH_MODEL="${RH_MODEL:-}" RH_MAX_TURNS="${RH_MAX_TURNS:-}" \
    RH_COMPAT_RULES="${RH_COMPAT_RULES:-}" RH_APPEND_SYSTEM_PROMPT="${RH_APPEND_SYSTEM_PROMPT:-}" \
    RH_JSON_SCHEMA="${RH_JSON_SCHEMA:-}" RH_MCP_CONFIG="${RH_MCP_CONFIG:-}" \
    bash "$ROOT/harness-adapter/adapters/vibe.sh" 2>"$TMP/stderr"
}
got() { jq -r "$1" <<<"$ENV_OUT"; }
calls() { wc -l < "$TMP/calls" | tr -d ' '; }
argval() { grep -A1 -x -- "$1" "$2" | tail -1; }   # argval FLAG ARGSFILE -> its value

# --- 1. real usage + cost from export.json -----------------------------------
ENV_OUT=$(VIBE_HOME="$TMP/vh-alias" run_vibe success write)
if jq -e . >/dev/null 2>&1 <<<"$ENV_OUT"; then ok "adapter emits a JSON envelope"; else bad "no JSON envelope: $ENV_OUT $(cat "$TMP/stderr")"; fi
if validate_envelope <<<"$ENV_OUT"; then ok "envelope passes validate_envelope"; else bad "envelope fails validate_envelope"; fi
[ "$(got .result)" = AEON_VIBE_OK ] && ok "result is the last assistant text part" || bad "result=$(got .result)"
[ "$(got .usage.input_tokens):$(got .usage.output_tokens):$(got .usage.cache_read_input_tokens):$(got .usage.cache_creation_input_tokens)" = "11:7:3:0" ] \
  && ok "usage 11/7/3 taken from export.json (cached_input_tokens -> cache_read)" \
  || bad "usage: $(jq -c .usage <<<"$ENV_OUT")"
[ "$(got .total_cost_usd)" = 0.0000128 ] && ok "cost_usd 0.0000128 kept as a decimal, not 1.28e-05" \
  || bad "total_cost_usd=$(got '.total_cost_usd // "absent"')"
[ "$(got .session_id)" = sess-export ] && ok "export.json session_id wins over the array-scraped one" \
  || bad "session_id=$(got .session_id)"
[ "$(got .model)" = "mistralai/mistral-5-nano" ] \
  && ok ".model resolves export.json's config alias through the staged [[models]]" \
  || bad "model=$(got '.model // "absent"')"

# --- 1b. model reporting: name match, passthrough, and the no-config case ------
# active_model equals a [[models]] entry's NAME directly (not an alias).
jq -c '.config.active_model = "mistralai/mistral-5-nano"' "$TMP/export.json" > "$TMP/export-modelname.json"
ENV_OUT=$(VIBE_HOME="$TMP/vh-alias" VIBE_EXPORT_FIXTURE="$TMP/export-modelname.json" run_vibe modelname write)
[ "$(got .model)" = "mistralai/mistral-5-nano" ] \
  && ok "active_model matching a [[models]] name is reported directly" \
  || bad "modelname model=$(got '.model // "absent"')"

# No export.json at all: the config's own top-level active_model resolves too.
ENV_OUT=$(VIBE_HOME="$TMP/vh-alias" VIBE_EXPORT_FIXTURE="" run_vibe modelfromcfg write)
[ "$(got .model)" = "mistralai/mistral-5-nano" ] \
  && ok "no export.json falls back to the config's active_model, still alias-resolved" \
  || bad "modelfromcfg model=$(got '.model // "absent"')"

# No export.json and no config -> no .model (the old requested behaviour).
ENV_OUT=$(VIBE_EXPORT_FIXTURE="" run_vibe nomodel write)
[ "$(got 'has("model")')" = false ] && ok "no export.json and no config -> no .model" \
  || bad "nomodel unexpected .model=$(got .model)"

# active_model is a raw provider id the config does not map -> reported as-is:
# it is the CLI's own statement of what ran.
mkdir -p "$TMP/vh-raw"
cat > "$TMP/vh-raw/config.toml" <<'TOML'
active_model = "mistralai/other-model"

[[models]]
name = "mistralai/mistral-5-nano"
provider = "openrouter"
alias = "or-cheap"
TOML
jq -c '.config.active_model = "mistralai/other-model"' "$TMP/export.json" > "$TMP/export-modelraw.json"
ENV_OUT=$(VIBE_HOME="$TMP/vh-raw" VIBE_EXPORT_FIXTURE="$TMP/export-modelraw.json" run_vibe modelrawid write)
[ "$(got .model)" = "mistralai/other-model" ] \
  && ok "active_model matching no [[models]] entry is reported as-is" \
  || bad "modelrawid model=$(got '.model // "absent"')"

# active_model present, config missing -> reported as-is, envelope still valid.
ENV_OUT=$(run_vibe modelnocfg write)
[ "$(got .model)" = or-cheap ] \
  && ok "alias reported as-is when no config is available to map it" \
  || bad "modelnocfg model=$(got '.model // "absent"')"
if validate_envelope <<<"$ENV_OUT"; then ok "model-bearing envelope passes validate_envelope"; else bad "modelnocfg envelope: $ENV_OUT"; fi
grep -q "char/4 estimate" "$TMP/stderr" && bad "real usage must not fall back to the estimate: $(cat "$TMP/stderr")" \
  || ok "no estimate note when export.json carries usage"

# --- 2. unpriced runs report no cost, but still real usage --------------------
ENV_OUT=$(VIBE_EXPORT_FIXTURE="$TMP/export-nocost.json" run_vibe nocost write)
[ "$(got 'has("total_cost_usd")')" = false ] && ok "null cost_usd emits no total_cost_usd (never a \"null\")" \
  || bad "null cost became total_cost_usd=$(got .total_cost_usd)"
[ "$(got .usage.input_tokens):$(got .usage.output_tokens)" = "11:7" ] \
  && ok "usage still real with no cost priced" || bad "nocost usage: $(jq -c .usage <<<"$ENV_OUT")"

ENV_OUT=$(VIBE_EXPORT_FIXTURE="$TMP/export-zerocost.json" run_vibe zerocost write)
[ "$(got 'has("total_cost_usd")')" = false ] \
  && ok "cost_usd 0.0 from an unpriced config is not published as \$0.00" \
  || bad "unpriced 0.0 became total_cost_usd=$(got .total_cost_usd)"
[ "$(got .usage.input_tokens):$(got .usage.cache_read_input_tokens)" = "11:3" ] \
  && ok "usage still real on the unpriced aeon path" || bad "zerocost usage: $(jq -c .usage <<<"$ENV_OUT")"
grep -q "char/4 estimate" "$TMP/stderr" && bad "real usage must not fall back to the estimate: $(cat "$TMP/stderr")" \
  || ok "no estimate note when export.json carries usage (unpriced)"

# --- 3. no export.json -> char/4 estimate, disclosed --------------------------
ENV_OUT=$(VIBE_EXPORT_FIXTURE="" run_vibe noexport write)
if validate_envelope <<<"$ENV_OUT"; then ok "missing export.json still yields a valid envelope"; else bad "noexport envelope: $ENV_OUT"; fi
[ "$(got .usage.input_tokens):$(got .usage.output_tokens):$(got .usage.cache_read_input_tokens)" = "5:3:0" ] \
  && ok "char/4 estimate of prompt (22/4) and result (12/4)" || bad "estimate: $(jq -c .usage <<<"$ENV_OUT")"
grep -q "char/4 estimate" "$TMP/stderr" && ok "estimate disclosed on stderr" || bad "noexport stderr: $(cat "$TMP/stderr")"
[ "$(got .session_id)" = sess-array ] && ok "array-scraped session id is the fallback" || bad "session_id=$(got .session_id)"
[ "$(got 'has("total_cost_usd")')" = false ] && ok "no cost without an export" || bad "noexport cost: $(got .total_cost_usd)"

# --- 4. export.json present but usage null (failed run) -> same fallback ------
ENV_OUT=$(VIBE_EXPORT_FIXTURE="$TMP/export-nousage.json" run_vibe nullusage write)
[ "$(got .usage.input_tokens):$(got .usage.output_tokens)" = "5:3" ] \
  && ok '"usage": null falls back to the estimate' || bad "null-usage: $(jq -c .usage <<<"$ENV_OUT")"
grep -q "char/4 estimate" "$TMP/stderr" && ok "null usage disclosed on stderr" || bad "nullusage stderr: $(cat "$TMP/stderr")"

# --- 5. argv: --prompt-file (not -p), --output-dir, no --legacy-harness -------
PF=$(argval --prompt-file "$TMP/success.args")
case "$PF" in
  "$TMP/success-tmp"/*) ok "--prompt-file points under RH_TMPDIR: $PF" ;;
  *) bad "--prompt-file is '$PF', not under RH_TMPDIR $TMP/success-tmp" ;;
esac
[ "$(cat "$TMP/success.args.prompt")" = "inspect this workspace" ] \
  && ok "prompt file written before the call, carrying the prompt verbatim" \
  || bad "prompt file at CLI time: $(cat "$TMP/success.args.prompt" 2>/dev/null)"
grep -qxE -- '-p|--prompt' "$TMP/success.args" && bad "prompt must not ride argv any more: $(grep -nE '^--?-p' "$TMP/success.args")" \
  || ok "no -p/--prompt in argv (--prompt-file implies headless mode on its own)"
OD=$(argval --output-dir "$TMP/success.args")
case "$OD" in
  "$TMP/success-tmp"/*) ok "--output-dir points under RH_TMPDIR (rw-bound even read-only): $OD" ;;
  *) bad "--output-dir is '$OD', not under RH_TMPDIR $TMP/success-tmp" ;;
esac
grep -qx -- '--legacy-harness' "$TMP/success.args" && bad "3.x removed --legacy-harness; it must not be passed" \
  || ok "no --legacy-harness (removed in the 3.x Rust CLI)"
grep -qx -- '--output' "$TMP/success.args" && [ "$(argval --output "$TMP/success.args")" = json ] \
  && ok "--output json still requested" || bad "--output json missing"
grep -qx -- '--trust' "$TMP/success.args" && grep -qx -- '--auto-approve' "$TMP/success.args" \
  && ok "--trust and --auto-approve still passed" || bad "trust/auto-approve missing"

# --- 6. the assembled prompt lands in the file, in the adapter's order --------
ENV_OUT=$(RH_COMPAT_RULES='- compat rule' RH_APPEND_SYSTEM_PROMPT='- operator note' run_vibe assembled write)
EXPECTED=$(printf '%s\n\n%s\n\n%s' '- compat rule' '- operator note' 'inspect this workspace')
[ "$(cat "$TMP/assembled.args.prompt")" = "$EXPECTED" ] \
  && ok "compat preamble + operator append + base assembled into the prompt file" \
  || bad "assembled prompt: $(cat "$TMP/assembled.args.prompt" 2>/dev/null)"

# --- 7. --model: forwarded for an alias, withheld for a raw provider id -------
ENV_OUT=$(RH_MODEL=or-cheap run_vibe modelalias write)
[ "$(argval --model "$TMP/modelalias.args")" = or-cheap ] \
  && ok "config alias forwarded via --model" || bad "--model value: $(argval --model "$TMP/modelalias.args")"
grep -q "config alias" "$TMP/stderr" && bad "an alias must not warn: $(cat "$TMP/stderr")" || ok "alias forwarded without a warning"

ENV_OUT=$(RH_MODEL=mistralai/mistral-medium-3-5 run_vibe modelraw write)
grep -qx -- '--model' "$TMP/modelraw.args" && bad "a raw provider id must not reach --model (vibe exits 1: Unknown model)" \
  || ok "raw provider id withheld from --model"
grep -q "config alias" "$TMP/stderr" && grep -q "mistralai/mistral-medium-3-5" "$TMP/stderr" \
  && ok "withheld model warned about on stderr, naming the id" || bad "modelraw stderr: $(cat "$TMP/stderr")"
if validate_envelope <<<"$ENV_OUT"; then ok "withholding the model does not fail the run"; else bad "modelraw envelope: $ENV_OUT"; fi

ENV_OUT=$(RH_MODEL=default run_vibe modeldefault write)
grep -qx -- '--model' "$TMP/modeldefault.args" && bad "'default' must not pass --model" || ok "'default' model -> no --model"

# --- 8. schema retry rewrites the SAME prompt file; last export wins ----------
ENV_OUT=$(VIBE_FIXTURE="$TMP/badjson.json" VIBE_FIXTURE_RETRY="$TMP/goodjson.json" \
  VIBE_EXPORT_FIXTURE="$TMP/export.json" VIBE_EXPORT_FIXTURE_RETRY="$TMP/export-retry.json" \
  RH_JSON_SCHEMA="$SCHEMA" run_vibe retry write)
[ "$(calls)" = 2 ] && ok "invalid structured output retried exactly once" || bad "retry calls=$(calls)"
jq -e '.score == 4' <<<"$(got .result)" >/dev/null 2>&1 && ok "retry result is the valid JSON" || bad "retry result=$(got .result)"
[ "$(argval --prompt-file "$TMP/retry.args")" = "$TMP/retry-tmp/vibe-prompt.txt" ] \
  && ok "both calls used the one fixed --prompt-file path" || bad "retry prompt path: $(argval --prompt-file "$TMP/retry.args")"
grep -q "NOT valid against the schema" "$TMP/retry-tmp/vibe-prompt.txt" \
  && ok "the retry rewrote that file with the corrective suffix" \
  || bad "prompt file after retry: $(tail -c 200 "$TMP/retry-tmp/vibe-prompt.txt" 2>/dev/null)"
[ "$(got .usage.input_tokens):$(got .usage.output_tokens):$(got .usage.cache_read_input_tokens)" = "22:9:4" ] \
  && ok "usage is the retried run's (vibe overwrites export.json each call)" \
  || bad "retry usage: $(jq -c .usage <<<"$ENV_OUT")"
[ "$(got .session_id)" = sess-retry ] && ok "session id follows the retried run" || bad "retry session_id=$(got .session_id)"

# --- 9. failure path still reports the CLI's stderr ---------------------------
VIBE_RC=1 run_vibe exit1 write >/dev/null
rc=$?
[ "$rc" = 1 ] && ok "CLI exit code propagated (1)" || bad "exit1 rc=$rc, want 1"
grep -q "vibe exited 1" "$TMP/stderr" && grep -q "fake vibe stderr detail" "$TMP/stderr" \
  && ok "non-zero exit reports the stderr tail" || bad "exit1 stderr: $(cat "$TMP/stderr")"

[ "$fail" -eq 0 ] && echo "all vibe adapter checks passed"
exit "$fail"
