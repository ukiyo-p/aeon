#!/usr/bin/env bash
# vibe adapter — Mistral Vibe (vibe) behind the Claude Code contract.
#
# vibe quirks this adapter absorbs:
#   * `vibe --prompt-file <path> --output json` prints a JSON ARRAY of all session
#     messages at the end -> .result is the last assistant message's text content
#     (a string on 2.20, an array of {type:"text"} parts from 2.25 through 3.x;
#     never reasoning). --prompt-file reads the prompt from a file INSTEAD of
#     -p TEXT or stdin and implies headless mode on its own (3.x).
#   * that json array still exposes no token usage; the real counts come from the
#     export.json that --output-dir writes on every exit (3.x), with a char/4
#     estimate kept as the fallback.
#   * native --max-turns is honored. vibe loads the repo AGENTS.md only for a
#     trusted folder, so the adapter passes `--trust` (this invocation only, not
#     persisted to trusted_folders.toml).
#   * NO native FS sandbox -> read-only relies on the dispatcher's wrapper OS
#     sandbox plus --disabled-tools write_file,edit. --auto-approve is passed in
#     BOTH modes: it gates PROMPTING, not writing, so withholding it headless
#     strands every tool call (reads and web included) rather than restricting
#     anything.
#   * no --json-schema flag -> prompt-with-schema + validate + one retry.
#   * MCP: config.toml [[mcp_servers]]; injected via a temp VIBE_HOME so nothing
#     touches the user's config or workspace.
#
# rh-meta-start - capability manifest source of truth (bin/generate-harnesses-json)
# {
#   "id": "vibe",
#   "label": "Mistral Vibe",
#   "cli": { "install": "pipx install mistral-vibe==3.2.3", "bin": "vibe", "min_version": "3.2.3" },
#   "invoke": "vibe --prompt-file --trust --output json",
#   "round_trip": true,
#   "token_usage": "full",
#   "cost": false,
#   "read_only": "sandbox",
#   "structured_output": "shim",
#   "mcp": "native",
#   "max_turns": "native",
#   "claude_md": "native",
#   "default_model": "mistralai/mistral-medium-3-5",
#   "credentials": [
#     { "secret": "MISTRAL_API_KEY", "kind": "api_key", "auth_mode": "native-key", "label": "Mistral API key", "get_url": "https://console.mistral.ai/api-keys", "aeon_cmd": "./diel-cloud auth --harness vibe --key <key>" },
#     { "secret": "ORCAROUTER_API_KEY", "kind": "api_key", "auth_mode": "orcarouter", "label": "OrcaRouter key", "prefix": "sk-orca-", "get_url": "https://docs.orcarouter.ai/getting-started/get-api-key", "aeon_cmd": "./diel-cloud secrets set ORCAROUTER_API_KEY --stdin" },
#     { "secret": "OPENROUTER_API_KEY", "kind": "api_key", "auth_mode": "openrouter", "label": "OpenRouter key (one key covers most harnesses)", "prefix": "sk-or-", "get_url": "https://openrouter.ai/settings/keys", "aeon_cmd": "./diel-cloud secrets set OPENROUTER_API_KEY --stdin" }
#   ],
#   "native_control_path": "run-harness"
# }
# rh-meta-end
set -uo pipefail
. "$RH_LIB/envelope.sh"
. "$RH_LIB/schema-retry.sh"
. "$RH_LIB/mcp-translate.sh"

command -v vibe >/dev/null 2>&1 || { echo "vibe CLI not found" >&2; exit 1; }

ARGS=(--output json)
# --trust: vibe gates every project-level file on folder trust, including the repo
# AGENTS.md (the generated copy of CLAUDE.md that non-claude harnesses read).
# Untrusted, vibe ran with no operating manual at all. Trust also enables a repo
# .vibe/ dir and .agents/skills/, neither of which Diel Cloud ships; it grants no write
# access (the wrapper OS sandbox and --disabled-tools still apply).
ARGS+=(--trust)
# --model takes a config ALIAS, never a raw provider id: 3.2.3 exits 1 with
# `Unknown model: <id>. Available: ...` on anything it does not recognise, and an
# alias never contains a `/` while every aeon model id does. install-harness.sh
# stages the config's [[models]] `name` from that same $HM, so dropping a raw id
# loses nothing — the staged config already selects it. resolve-harness.sh
# deliberately forwards no --model for vibe, so this branch only fires on a
# direct `run-harness vibe --model <raw id>` call.
if [ -n "${RH_MODEL:-}" ] && [ "${RH_MODEL}" != "default" ]; then
  case "$RH_MODEL" in
    */*) echo "warning: vibe selects models by config alias, not provider id — not forwarding '$RH_MODEL'; the staged ~/.vibe/config.toml decides" >&2 ;;
    *)   ARGS+=(--model "$RH_MODEL") ;;
  esac
fi
# --auto-approve in BOTH modes. It means "approve all tool calls without
# prompting" — withholding it headless does not restrict writes, it strands
# EVERY tool call (read and web included) on a prompt nobody answers. Measured on
# a real Diel Cloud runner: vibe ended github-trending with "network access is blocked
# in this environment" and committed a FABRICATED slate of invented repos, which
# the run reported as success. Mutation is blocked by the wrapper OS sandbox and
# by dropping the two write tools below, not by withholding approval.
ARGS+=(--auto-approve)
# Tool names are snake_case of vibe's class names (vibe/core/tools/base.py:368):
# WriteFile -> write_file, Edit -> edit. bash stays, so curl/network keep working;
# a write attempted through it hits the sandbox.
[ "${RH_MODE:-write}" = "read-only" ] && ARGS+=(--disabled-tools write_file --disabled-tools edit)
[ -n "${RH_MAX_TURNS:-}" ] && ARGS+=(--max-turns "$RH_MAX_TURNS")
# --output-dir: on EVERY exit, failures included, 3.x writes <DIR>/export.json
# (plus a session/ journal copy) carrying the run's real token counts, cost and
# session id. The dir is created by vibe itself. Measured on 3.2.3: usage =
# {input_tokens, output_tokens, cached_input_tokens, total_tokens} propagated
# from the upstream response, and "usage": null on a run that failed before any
# model call. Reusing one dir across invocations is fine — the schema retry
# below simply overwrites it, matching the run it reports on.
VIBE_EXPORT="$RH_TMPDIR/vibe-export"
ARGS+=(--output-dir "$VIBE_EXPORT")
# --prompt-file, not -p TEXT: the assembled prompt (compat preamble + operator
# append + base + schema suffix) can run to hundreds of KB and argv has a hard
# size limit; verified on 3.2.3 with a 200 KB prompt, alongside --output json
# --trust --auto-approve --output-dir. A FIXED path because run_once is called
# twice on the schema-retry path with different text — rewriting the same file
# per call is correct and keeps the flag on an ARGS line, where
# harness_cli_smoke.sh's flag scrape can still check it against --help.
VIBE_PROMPT_FILE="$RH_TMPDIR/vibe-prompt.txt"
ARGS+=(--prompt-file "$VIBE_PROMPT_FILE")

# vibe has no --append-system-prompt -> prepend compat preamble + operator append
BASE="$(cat "$RH_PROMPT_FILE")"
[ -n "${RH_APPEND_SYSTEM_PROMPT:-}" ] && BASE="${RH_APPEND_SYSTEM_PROMPT}

${BASE}"
[ -n "${RH_COMPAT_RULES:-}" ] && BASE="${RH_COMPAT_RULES}

${BASE}"

# MCP: translate to config.toml [[mcp_servers]] inside a temp VIBE_HOME (top-level
# config copied over to preserve auth), so we never edit the user's real config.
# Vibe seeds `mcp_servers = []` (inline empty array); strip that line first, since
# TOML won't let [[mcp_servers]] tables extend an inline-declared array.
if [ -n "${RH_MCP_CONFIG:-}" ] && [ -f "${RH_MCP_CONFIG:-}" ]; then
  VH="$RH_TMPDIR/vibe-home"; mkdir -p "$VH"
  SRC="${VIBE_HOME:-$HOME/.vibe}"
  [ -d "$SRC" ] && find "$SRC" -maxdepth 1 -type f -exec cp {} "$VH/" \; 2>/dev/null
  if [ -f "$VH/config.toml" ]; then
    grep -vE '^[[:space:]]*mcp_servers[[:space:]]*=' "$VH/config.toml" > "$VH/config.toml.tmp" \
      && mv "$VH/config.toml.tmp" "$VH/config.toml"
  fi
  mcp_to_vibe_toml "$RH_MCP_CONFIG" >> "$VH/config.toml"
  export VIBE_HOME="$VH"
fi

run_once() {  # run_once PROMPT -> sets RESULT/BADSHAPE; returns vibe's rc
  printf '%s' "$1" > "$VIBE_PROMPT_FILE"
  vibe "${ARGS[@]}" > "$RH_TMPDIR/vibe-out.json" 2>"$RH_TMPDIR/vibe.err"
  local rc=$?
  if jq -e 'type == "array"' "$RH_TMPDIR/vibe-out.json" >/dev/null 2>&1; then
    # 2.20 dumped {role, content:"<string>"}; 2.25 dumps history entries
    # {type:"message", role, content:[{type:"text", text}], sessionId, ...}.
    # Only text parts become .result (never reasoning).
    RESULT=$(jq -r '
      [.[] | select((.role // "") == "assistant")
           | (.content | if type == "string" then .
                         elif type == "array" then (map(select((.type // "text") == "text") | (.text // "")) | join("\n\n"))
                         else tostring end)]
      | map(select(. != "")) | last // ""' "$RH_TMPDIR/vibe-out.json")
    SID=$(jq -r '[.[] | (.sessionId // .session_id // empty)] | first // ""' "$RH_TMPDIR/vibe-out.json")
    BADSHAPE=0
  else
    RESULT=""; BADSHAPE=1
  fi
  return $rc
}

# structured output: no native flag -> prompt-with-schema + validate + one retry
PROMPT="$BASE"
[ -n "${RH_JSON_SCHEMA:-}" ] && PROMPT="${PROMPT}$(schema_prompt_suffix "$RH_JSON_SCHEMA")"

run_once "$PROMPT"
rc=$?
if [ $rc -ne 0 ] && [ -z "$RESULT" ]; then
  # 300 chars silently discarded the actual error whenever it was longer
  # than that; widened to match claude.sh's own harness-adapter precedent.
  echo "vibe exited $rc: $(tail -c 4000 "$RH_TMPDIR/vibe.err" | tr '\n' ' ')" >&2
  exit $rc
fi
if [ "${BADSHAPE:-0}" = "1" ]; then
  echo "error: vibe output was not a JSON array; rejecting raw output" >&2
  wrap_raw_output < "$RH_TMPDIR/vibe-out.json"
  exit 3
fi
if [ -z "$RESULT" ]; then
  echo "vibe produced no assistant message" >&2
  exit 3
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

# TOKEN USAGE: --output-dir's export.json is the source on 3.x; the --output json
# message array still carries no counts (vibe meters cost internally for
# --max-price but does not emit it there). cost_usd is a real measurement only
# when the model config prices the model: measured on 3.2.3, a config that omits
# input_price/output_price gets them DEFAULTED TO 0.0 (not null), so cost_usd
# comes back 0.0 — which is what aeon's staged OpenRouter config produces. A 0
# there means "unpriced", not "free", so it is dropped rather than published as
# $0.00; that is why the manifest keeps "cost": false. A priced config does
# report a float (measured 0.0000128 at 0.4/1.2), and that is forwarded.
# export.json's session_id is the authoritative one; the array-scraped SID is the
# fallback for a build that stops writing the export.
VX="$VIBE_EXPORT/export.json"
EUSED="" EIN="" EOUT="" ECR="" VCOST="" ESID=""
if [ -f "$VX" ]; then
  EXPLINE=$(jq -r '(if (.usage | type) == "object" then 1 else 0 end),
                   (.usage.input_tokens // 0), (.usage.output_tokens // 0),
                   (.usage.cached_input_tokens // 0),
                   (.cost_usd | if (type == "number" and . > 0) then tostring else "" end),
                   (.session_id // "")' "$VX" 2>/dev/null) || EXPLINE=""
  # One value per line, NOT @tsv: tab is IFS whitespace, so bash's read would
  # collapse the empty cost_usd field (empty on aeon's unpriced config, the
  # normal case) and shift session_id into it.
  { IFS= read -r EUSED; IFS= read -r EIN; IFS= read -r EOUT
    IFS= read -r ECR; IFS= read -r VCOST; IFS= read -r ESID; } <<<"$EXPLINE"
fi
[ -n "$ESID" ] && SID="$ESID"
if [ "${EUSED:-0}" = 1 ]; then
  VIN="$EIN"; VOUT="$EOUT"; VCR="$ECR"
else
  # No export.json, or its usage is null (measured: a run that failed before any
  # model call writes the file with "usage": null). Keep the pre-3.x behaviour —
  # probe the array in case a build ever emits counts there, else fall back to a
  # transparent char/4 ESTIMATE of the assembled input (BASE) and the result,
  # rather than reporting a misleading 0/0/0.
  VCR=0
  VIN=$(jq -r '[.[] | (.usage.input_tokens // .usage.prompt_tokens // .input_tokens // empty)] | add // 0' "$RH_TMPDIR/vibe-out.json" 2>/dev/null || echo 0)
  VOUT=$(jq -r '[.[] | (.usage.output_tokens // .usage.completion_tokens // .output_tokens // empty)] | add // 0' "$RH_TMPDIR/vibe-out.json" 2>/dev/null || echo 0)
  if [ "${VIN:-0}" = "0" ] && [ "${VOUT:-0}" = "0" ]; then
    VIN=$(( ${#BASE} / 4 )); VOUT=$(( ${#RESULT} / 4 ))
    echo "note: vibe reported no token usage — reporting a char/4 estimate (in~$VIN out~$VOUT)" >&2
  fi
fi
# Fixed-point, not jq's number printing: jq 1.7 renders a cost like 0.0000128 as
# 1.28e-05, which emit_envelope's decimal check drops as "no cost" (the trap
# pi.sh's pi_cost_fmt exists for).
[ -n "$VCOST" ] && VCOST=$(awk -v c="$VCOST" 'BEGIN { s = sprintf("%.10f", c); sub(/0+$/, "", s); sub(/\.$/, "", s); print s }')
# MODEL: export.json's config.active_model is the vibe config ALIAS (e.g.
# "or-cheap"), never a provider id — emitting it raw is noise to
# effective-model.sh. install-harness.sh stages the requested model into
# config.toml's [[models]] as `name` with that alias on `alias`, so mapping
# active_model through [[models]] (alias -> name) yields the id that actually
# ran. An active_model matching no [[models]] entry is still the CLI's own
# statement of what it ran, so it passes through as-is rather than being
# dropped. Absent/parse-failure anywhere leaves VMODEL empty (no .model key),
# exactly the old behaviour; the adapter runs under `set -uo pipefail`, so
# every step below must stay quiet and tolerant.
VCONF="${VIBE_HOME:-$HOME/.vibe}/config.toml"
VACTIVE=""
if [ -f "$VX" ]; then
  VACTIVE=$(jq -r '(.config.active_model // "") | if type == "string" then . else "" end' "$VX" 2>/dev/null) || VACTIVE=""
fi
if [ -z "$VACTIVE" ] && [ -f "$VCONF" ]; then
  VACTIVE=$(sed -n 's/^[[:space:]]*active_model[[:space:]]*=[[:space:]]*"\([^"]*\)".*/\1/p' "$VCONF" 2>/dev/null | head -n1)
fi
VMODEL=""
if [ -n "$VACTIVE" ]; then
  VMODEL=$(awk -v act="$VACTIVE" '
    function qval(s) { sub(/^[^"]*"/, "", s); sub(/".*$/, "", s); return s }
    function hit() { if (inblk && nm != "" && al == act) { found = 1; print nm; exit } }
    /^[[:space:]]*\[\[models\]\][[:space:]]*$/ { hit(); inblk = 1; nm = ""; al = ""; next }
    /^[[:space:]]*\[/ { hit(); inblk = 0; next }
    inblk && /^[[:space:]]*name[[:space:]]*=[[:space:]]*"/  { nm = qval($0); next }
    inblk && /^[[:space:]]*alias[[:space:]]*=[[:space:]]*"/ { al = qval($0); next }
    END { if (!found) hit() }
  ' "$VCONF" 2>/dev/null) || VMODEL=""
  [ -z "$VMODEL" ] && VMODEL="$VACTIVE"
fi
emit_envelope "$RESULT" "${VIN:-0}" "${VOUT:-0}" "${VCR:-0}" 0 "$VCOST" "${SID:-}" "${VMODEL:-}"
