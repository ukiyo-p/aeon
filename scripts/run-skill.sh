#!/usr/bin/env bash
set -e
# Run-step body of .github/workflows/aeon.yml. The step executes the pristine copy at
# GITHUB_SHA (`bash <(git show ...)`); every input arrives via the step's env: block.

TODAY=$(date -u +%Y-%m-%d)
export SKILL_NAME
# Operator config: legacy aeon.yml while it exists, else diel-cloud.yml.
# Sourced from the workspace: this script is executed via process substitution.
if [ -z "${CONFIG_FILE:-}" ]; then
  # shellcheck source=scripts/lib/names.sh
  . scripts/lib/names.sh
  CONFIG_FILE=$(DIELCLOUD_NAMES_QUIET=1 dielcloud_config_path .)
fi
CONFIG_MODEL=$(grep -E '^model:' "$CONFIG_FILE" | sed 's/^model: *//' | tr -d ' ')
# Per-skill model override in the operator config (single-line OR block entry shapes).
# scripts/skill_entry.sh captures the whole entry, so a block entry's model: is not missed.
SKILL_MODEL=$(bash scripts/skill_entry.sh "$SKILL_NAME" | sed -n 's/.*model:[[:space:]]*"\([^"]*\)".*/\1/p' | head -1)
if [ -n "$INPUT_MODEL" ] && [ "$INPUT_MODEL" != "(config default)" ]; then
  MODEL="$INPUT_MODEL"
elif [ -n "$SKILL_MODEL" ]; then
  MODEL="$SKILL_MODEL"
else
  MODEL="${CONFIG_MODEL:-claude-sonnet-5-5}"
fi

# --- Harness resolution (which agent CLI runs the skill) ---
# Resolved in the "Resolve harness" step above, which had to run before
# "Install harness CLI". Same 3-tier precedence as model, moved verbatim.
HARNESS="$RESOLVED_HARNESS"
# On the grok harness a claude-* model id is meaningless, so fall back to
# `auto` (omit --model; grok CLI picks its default; GROK_MODELS[0]) unless an
# explicit grok model was chosen. The grok adapter omits --model for auto /
# non-grok values as a safety net.
if [ "$HARNESS" = "grok" ]; then
  case "$MODEL" in claude-*|default|"") MODEL="auto" ;; esac
fi
# Banner must name the model that ACTUALLY runs: claude/grok use $MODEL (native id);
# adapter harnesses use the resolved HARNESS_MODEL — $MODEL there never runs.
case "$HARNESS" in
  claude|grok) BANNER_MODEL="$MODEL" ;;
  *)           BANNER_MODEL="${RH_HARNESS_MODEL:-$MODEL}" ;;
esac
# Skills stamp <!-- aeon-model:$AEON_MODEL --> while they run. Resolve grok's
# omit-model sentinels (auto/default) to the CLI default so the marker is a
# concrete id from the start. BASE_MODEL stays as $MODEL so --model is still
# omitted for auto. Post-run rewrite catches leftover sentinels.
if [ "$HARNESS" = grok ]; then
  case "$BANNER_MODEL" in
    auto|default|"") BANNER_MODEL="grok-4.7" ;;
  esac
fi
# The model label this run actually uses, for skills to record (PR model receipts)
# and compare (pr-review's same-model bot-PR skip). Exported so every child
# process the agent spawns inherits it. RH_HARNESS_MODEL is the resolved adapter
# model; claude/grok use their native $MODEL.
export AEON_MODEL="$BANNER_MODEL"
echo "Using harness: $HARNESS  |  model: $BANNER_MODEL"
echo "SKILL_MODEL=$MODEL" >> "$GITHUB_OUTPUT"
echo "HARNESS=$HARNESS" >> "$GITHUB_OUTPUT"   # read by the post-run scorer / feed-convert steps

# --- AI Gateway routing --- provider: auto cascades every keyed provider in priority
# order, failing over on ANY failure; an explicit provider pins one. Grok has own auth, no gateway.
BASE_MODEL="$MODEL"
GW="${GITHUB_WORKSPACE}/scripts/llm-gateway.sh"
# Optional Langfuse OTEL tracing — sourced after the gateway in each
# claude attempt below. Self-gates on LANGFUSE_* and never fails the run.
LF="${GITHUB_WORKSPACE}/scripts/langfuse-otel.sh"
if [ "$HARNESS" != "claude" ]; then
  # run-harness harnesses carry their own auth and never touch the gateway; emit
  # GATEWAY anyway so the output is always defined (readers gate on HARNESS == 'claude').
  echo "GATEWAY=$HARNESS" >> "$GITHUB_OUTPUT"
else
  GATEWAY=$(grep -A1 '^gateway:' "$CONFIG_FILE" | grep 'provider:' | sed 's/.*provider:[[:space:]]*//' | sed "s/[\"' ]//g" || true)
  GATEWAY="${GATEWAY:-auto}"
  if [ "$GATEWAY" = "auto" ]; then
    CANDIDATES=$(AEON_LIST_CANDIDATES=1 bash "$GW")
  else
    CANDIDATES="$GATEWAY"   # explicit pin → single provider, no failover
  fi
  echo "Gateway: $GATEWAY  |  cascade order: $CANDIDATES"
  echo "GATEWAY=${CANDIDATES%% *}" >> "$GITHUB_OUTPUT"   # provisional; overwritten with the winner below
fi

# Generate notify script in workspace (the agent calls: ./notify "message"). Staging lives in
# $AEON_PENDING_DIR outside the repo: the read-only sandbox mounts it RO; committed .pending-*.md leaked old digests.
AEON_PENDING_DIR="${RUNNER_TEMP:-/tmp}/aeon-pending"
mkdir -p "$AEON_PENDING_DIR/notify-queue"
: > "$AEON_PENDING_DIR/notify-sent-hashes"
echo "AEON_PENDING_DIR=$AEON_PENDING_DIR" >> "$GITHUB_ENV"
export AEON_PENDING_DIR

# Structured audit log (scripts/audit.sh): one append-only JSON line per privileged
# action. Outside the workspace (sandbox-writable); touched now so it ends empty, not missing.
AEON_AUDIT_LOG="$AEON_PENDING_DIR/audit.jsonl"
: > "$AEON_AUDIT_LOG"
echo "AEON_AUDIT_LOG=$AEON_AUDIT_LOG" >> "$GITHUB_ENV"
export AEON_AUDIT_LOG
# Name the running skill in every audit record (audit.sh reads AEON_SKILL).
# Without this the notify/secretcurl subprocesses don't see $SKILL and each
# record's skill field falls back to "unknown".
AEON_SKILL="$SKILL_NAME"
echo "AEON_SKILL=$AEON_SKILL" >> "$GITHUB_ENV"
export AEON_SKILL

# notify / notify-jsonrender are the committed scripts/*.sh (testable; see scripts/tests/).
cp scripts/notify.sh ./notify
cp scripts/notify-jsonrender.sh ./notify-jsonrender
chmod +x ./notify ./notify-jsonrender
# secretcurl: generic auth'd curl that substitutes {ENV_KEY} placeholders
# internally, so a secret never lands on the agent's Bash command line
# (the permission analyzer blocks $SECRET expansions). Allow-listed in
# scripts/skill_mode.sh as Bash(./secretcurl:*).
cp scripts/secretcurl.sh ./secretcurl
chmod +x ./secretcurl

# Capability tier (hardening §6), per-skill from scripts/skill_mode.sh; default write.
# mode: read-only gets no Write/Edit/git/gh, so it physically cannot mutate the repo.
source scripts/resolve-riva-capabilities.sh

# MCP (opt-in): ${VAR}s in .mcp.json resolve from ALL_SECRETS; a missing one warns and
# skips MCP rather than breaking the run. Exported vars also feed grok's native expansion.
MCP_FLAGS=()
if [ "$SHADOW_MODE" != "1" ] && [ -f .mcp.json ] && jq -e '.mcpServers' .mcp.json >/dev/null 2>&1; then
  # MCP OAuth (durable): mint a fresh access token from any captured refresh
  # token (MCP_<SLUG>_OAUTH secret) and export MCP_<SLUG>_TOKEN BEFORE the
  # ${VAR} loop, so its "already in env" check keeps the live token over the
  # stored (stale) one. Sourced; never fails the run. See mcp-oauth-refresh.sh.
  if [ -f "${GITHUB_WORKSPACE}/scripts/mcp-oauth-refresh.sh" ]; then
    source "${GITHUB_WORKSPACE}/scripts/mcp-oauth-refresh.sh" || true
  fi
  MCP_MISSING=""
  # ALL_SECRETS is toJSON(secrets). Guard the empty case via a temp var —
  # NOT the inline ${ALL_SECRETS:-{}} form: bash closes ${...} at the first
  # '}', so the default is just '{' and a stray '}' gets appended to the
  # value, corrupting the JSON (jq: parse error "Unmatched '}'").
  SECRETS_JSON="${ALL_SECRETS:-}"; [ -z "$SECRETS_JSON" ] && SECRETS_JSON='{}'
  for v in $(grep -oE '\$\{[A-Z_][A-Z0-9_]*\}' .mcp.json | sed -E 's/[${}]//g' | sort -u); do
    [ -n "${!v:-}" ] && continue                                  # already in env (built-in)
    val="$(jq -r --arg k "$v" '.[$k] // empty' <<<"$SECRETS_JSON")"
    if [ -n "$val" ]; then export "$v=$val"; else MCP_MISSING="$MCP_MISSING $v"; fi
  done
  if [ -n "$MCP_MISSING" ]; then
    echo "::warning::.mcp.json references secret(s) not set:${MCP_MISSING} — add them in the dashboard (Settings or the MCP tab); the next run picks them up. Skipping MCP this run."
    echo "MCP_STATUS=skipped:${MCP_MISSING}" >> "$GITHUB_OUTPUT"
  else
    for srv in $(jq -r '.mcpServers | keys[]' .mcp.json); do
      ALLOWED="$ALLOWED,mcp__${srv}"
    done
    MCP_FLAGS=(--mcp-config .mcp.json --strict-mcp-config)
    # Run-time tool blocks: catalog/mcp-denied-tools.json
    MCP_DENY="$(bash scripts/mcp-denied-tools.sh .mcp.json)"
    [ -n "$MCP_DENY" ] && echo "MCP tools blocked: $MCP_DENY"
    MCP_ON="$(jq -r '.mcpServers | keys | join(", ")' .mcp.json | tr -d '\r\n')"
    echo "MCP enabled: $MCP_ON"; echo "MCP_STATUS=on:$MCP_ON" >> "$GITHUB_OUTPUT"
  fi
fi

# Inject only secrets declared by this skill's requires: frontmatter.
SECRETS_JSON="${ALL_SECRETS:-}"; [ -z "$SECRETS_JSON" ] && SECRETS_JSON='{}'
INJECTED=""
if [ "$SHADOW_MODE" != "1" ]; then
  while IFS= read -r key; do
    [ -z "$key" ] && continue
    [ -n "${!key:-}" ] && continue                     # already in env (infra) — leave it
    val="$(jq -r --arg k "$key" '.[$k] // empty' <<<"$SECRETS_JSON")"
    [ -n "$val" ] && { export "$key=$val"; INJECTED="$INJECTED $key"; }
  done < <(bash scripts/skill_requires.sh "$SKILL_NAME" 2>/dev/null)
else
  # Shadow is research-only. Remove both declared and ambient credentials
  # before the harness starts; post-run workflow steps retain their own env.
  unset ALL_SECRETS GH_GLOBAL GH_TOKEN GITHUB_TOKEN AEON_GH_TOKEN RESEND_API_KEY RESEND_FROM RESEND_REPLY_TO XAI_API_KEY
  echo "Riva shadow mode: declared and disclosure credentials withheld"
fi
# Classic-PAT escape hatch: advisory/PVR skills declare requires: GH_GLOBAL; when it
# injected above, the ambient gh auth (GITHUB_TOKEN/GH_TOKEN) goes back onto the PAT.
if [ -n "${GH_GLOBAL:-}" ]; then export GITHUB_TOKEN="$GH_GLOBAL" GH_TOKEN="$GH_GLOBAL"; fi
[ -n "$INJECTED" ] && echo "::notice::Injected declared secrets for ${SKILL_NAME}:${INJECTED}"
export AEON_SECRETCURL_ALLOW="$([ "$SHADOW_MODE" = "1" ] || bash scripts/skill_requires.sh "$SKILL_NAME" 2>/dev/null | tr '\n' ' ')"

unset ALL_SECRETS   # drop the secrets blob before any skill/Claude code runs

VAR="$SKILL_VAR"

# Inject path-contained chain context when present. (GHSA-cqvj-gr78-24mc)
CHAIN_CTX="$INPUT_CHAIN_CTX"
if [ -n "$CHAIN_CTX" ]; then
  case "$CHAIN_CTX" in
    *..*) echo "::error::chain_context_file must not contain '..'"; exit 1 ;;
  esac
  case "$CHAIN_CTX" in
    output/.chains/*) : ;;
    *) echo "::error::chain_context_file must be under output/.chains/"; exit 1 ;;
  esac
fi
if [ -n "$CHAIN_CTX" ] && [ -f "$CHAIN_CTX" ]; then
  CONTEXT=$(cat "$CHAIN_CTX")
  PROMPT="Today is $TODAY.

## Context from prior chain steps
$CONTEXT

Read and execute the skill defined in skills/${SKILL_NAME}/SKILL.md
Use the chain context above instead of re-running those skills. Synthesize and build on their outputs."
else
  PROMPT="Today is $TODAY. Read and execute the skill defined in skills/${SKILL_NAME}/SKILL.md"
fi
if [ -n "$VAR" ]; then
  PROMPT="$PROMPT

Use this variable (override the default in the skill file):
var=$VAR"
fi
if [[ "$AEON_DISPATCH_ID" =~ ^chain-[0-9a-f]{32}$ ]]; then
  PROMPT="$PROMPT

Workflow correlation ID: $AEON_DISPATCH_ID
Follow the selected skill's instructions for recording this ID in any artifact it creates."
elif [ -n "$AEON_DISPATCH_ID" ]; then
  echo "::warning::ignoring malformed dispatch correlation ID"
fi
# Unified execution through harness-adapter; all harnesses run under the bwrap read-only
# OS sandbox — vital for grok (bypassPermissions, no allowlist): writes are refused outright.
CLAUDE_OK=0
RH=$(bash scripts/harness-adapter-snapshot.sh)
RH_ARGS=(--mode "$SKILL_MODE" --allowed-tools "$ALLOWED" --timeout 3600)
# Tier notes (skill_mode.sh run-notes): notify, shell shape, keys set.
RUN_NOTES=$(bash scripts/skill_mode.sh run-notes "$SKILL_MODE" "$SKILL_NAME")
if [ -n "$RUN_NOTES" ]; then RH_ARGS+=(--append-system-prompt "$RUN_NOTES"); fi
# Pass --mcp-config only when the MCP preflight actually ENABLED MCP (every
# required ${VAR} resolved) — MCP_FLAGS is set to the flags in that case and
# left empty otherwise, so it doubles as the "MCP on" gate. run-harness does
# its own ${VAR} expansion + per-harness translation from the same file.
if [ "${#MCP_FLAGS[@]}" -gt 0 ]; then RH_ARGS+=(--mcp-config .mcp.json); fi
if [ -n "${MCP_DENY:-}" ]; then RH_ARGS+=(--disallowed-tools "$MCP_DENY"); fi

if [ "$HARNESS" = "claude" ]; then
  # Cascade providers in order; fall over only on provider-shaped failures, never timeouts
  # or skill failures (scripts/gateway-failover.sh). AEON_GATEWAY_ATTEMPT>=2 caps 429 waits.
  USED_GATEWAY=""; ATTEMPT=0; FAILS=""
  for cand in $CANDIDATES; do
    if [ "$cand" = "${CANDIDATES%% *}" ]; then echo "Routing attempt via '$cand'"; else echo "::notice::Failing over to '$cand'"; fi
    rm -f /tmp/harness-stderr.txt; RC=0; ATTEMPT=$((ATTEMPT + 1))
    CLAUDE_OUTPUT=$(
      set -o pipefail   # step bash -e lacks pipefail; local to $()
      GATEWAY="$cand"
      MODEL="$BASE_MODEL"
      export AEON_GATEWAY_ATTEMPT="$ATTEMPT"
      source "$GW" >&2
      source "$LF" >&2   # optional Langfuse tracing (no-op unless LANGFUSE_* set)
      # fd swap: stderr to tee (live+file), stdout stays captured; tee joins before reads.
      { echo "$PROMPT" | bash "$RH" claude --model "$MODEL" "${RH_ARGS[@]}" 2>&1 1>&3 \
          | tee /tmp/harness-stderr.txt >&2; } 3>&1
    ) || RC=$?
    # The adapter's permission-denial warning; stderr is only dumped on failure.
    grep '^::warning::claude denied' /tmp/harness-stderr.txt 2>/dev/null || true
    if [ "$RC" -eq 0 ]; then
      USED_GATEWAY="$cand"; CLAUDE_OK=1; break
    fi
    # stderr streamed live via tee; summary keeps each attempt's reason ("<provider>: <result text>").
    WHY=$(bash scripts/gateway-error.sh "$cand" "$RC" /tmp/harness-stderr.txt || echo "$cand: exit $RC")
    FAILS="${FAILS:+$FAILS | }$WHY"
    echo "::warning::provider failed: $WHY"
    bash scripts/gateway-failover.sh "$RC" /tmp/harness-stderr.txt || { echo "::warning::exit $RC is not a provider failure; not failing over"; break; }
  done
  if [ "$CLAUDE_OK" != "1" ]; then
    echo "::error::Gateway cascade failed ($CANDIDATES): $FAILS"
    # Error signature for quality tracking (cron-state step reads this)
    printf '%s' "${FAILS:0:200}" > /tmp/skill-error.txt
    exit 1
  fi
  [ "$USED_GATEWAY" != "${CANDIDATES%% *}" ] && echo "::notice::Skill ran via fallback provider '$USED_GATEWAY'"
  echo "GATEWAY=$USED_GATEWAY" >> "$GITHUB_OUTPUT"
else
  # grok / codex / pi / vibe / kimi — one run-harness call each.
  RH_MODEL_ARGS=()
  if [ "$HARNESS" = "grok" ]; then
    # Per-skill run-knobs (effort/max_turns/best_of_n/verify) → GROK_* env,
    # consumed by adapters/grok.sh — the same frontmatter mapping the
    # native path used. SKILL_MODEL was already set to grok's model above.
    eval "$(bash "${GITHUB_WORKSPACE}/scripts/skill_mode.sh" grok-run-env "$SKILL_NAME")"
    # Pass only a real grok id (the adapter falls back otherwise). BASE_MODEL, not MODEL:
    # MODEL is rewritten in the claude cascade's subshell; referencing it here is SC2031.
    case "$BASE_MODEL" in grok-*) RH_MODEL_ARGS=(--model "$BASE_MODEL") ;; esac
  else
    # RH_MODEL_ARG is decided in "Resolve harness" (empty = let the
    # harness's staged config choose). Never aeon's BASE_MODEL: that is
    # always a claude-*/grok-* id these CLIs cannot resolve.
    if [ -n "${RH_MODEL_ARG:-}" ]; then RH_MODEL_ARGS=(--model "$RH_MODEL_ARG"); fi
  fi

  # Tier-2 tracing: OTLP env for harness-adapter/lib/otel-span.sh gen_ai spans on
  # non-claude harnesses (claude self-traces above). No-op unless configured.
  AEON_OTEL_COMPONENT=harness source "$LF" >&2 || true
  RH_RC=0
  if CLAUDE_OUTPUT=$(
       set -o pipefail   # local pipefail
       { echo "$PROMPT" | bash "$RH" "$HARNESS" "${RH_MODEL_ARGS[@]}" "${RH_ARGS[@]}" 2>&1 1>&3 | tee /tmp/harness-stderr.txt >&2; } 3>&1
     ); then
    CLAUDE_OK=1
  else
    RH_RC=$?
  fi
  # diagnostics stream live via tee; file kept for the reads below.
  # An unparseable adapter response is rejected by run-harness with
  # exit 3, and its output is withheld from the successful envelope.
  # Keep surfacing the marker so the failure has a concise harness-
  # specific diagnostic in the Actions log.
  if grep -q 'rh-wrap-fallback:' /tmp/harness-stderr.txt 2>/dev/null; then
    echo "::warning::$HARNESS output was unparseable and rejected: $(grep -m1 'rh-wrap-fallback:' /tmp/harness-stderr.txt | tr -d '\r')"
  fi
  if [ "$CLAUDE_OK" != "1" ]; then
    echo "::error::run-harness $HARNESS failed: $(tail -c 200 /tmp/harness-stderr.txt | tr '\n' ' ')"
    # last_error: the envelope's error text, else the stderr reason
    printf '%s' "$CLAUDE_OUTPUT" > /tmp/harness-out.json
    bash scripts/gateway-error.sh "$HARNESS" "$RH_RC" /tmp/harness-stderr.txt /tmp/harness-out.json > /tmp/skill-error.txt || echo "$HARNESS: exit $RH_RC" > /tmp/skill-error.txt
    exit 1
  fi
fi

# Record the model the run's envelope reports, not the one config asked
# for: a gateway can remap it. Writes SKILL_MODEL, SKILL_MODEL_REQUESTED
# and SKILL_MODEL_SOURCE (token-usage.csv, signed run manifest).
# Run the pristine GITHUB_SHA copy (stdin+args only, no repo-relative
# imports): post-run bookkeeping must keep working even if the agent left
# the working tree on another branch or edited the file (2026-12-19
# pr-rework incident: `gh pr checkout` in the run checkout made
# scripts/effective-model.sh vanish → exit 127 here).
printf '%s' "$CLAUDE_OUTPUT" | bash <(git show "$GITHUB_SHA:scripts/effective-model.sh") "$HARNESS" "$BASE_MODEL" "${RH_MODEL_ARG:-}" >> "$GITHUB_OUTPUT"
# Same value for the Token usage notice below (the helper's line is the last one).
EFFECTIVE_MODEL=$(sed -n 's/^SKILL_MODEL=//p' "$GITHUB_OUTPUT" | tail -1)

# Extract and print the text result so logs still show skill output
RESULT_TEXT=$(echo "$CLAUDE_OUTPUT" | jq -r '.result // empty')
echo "$RESULT_TEXT"
# Save result for output capture step
echo "$RESULT_TEXT" > /tmp/skill-result.txt

# Post-run safety net: rewrite leftover <!-- aeon-model:auto --> markers on
# PRs this run opened to the effective model. Non-fatal; uses the pristine
# GITHUB_SHA copy so a dirty checkout cannot break bookkeeping.
if [ -n "${EFFECTIVE_MODEL:-}" ]; then
  bash <(git show "$GITHUB_SHA:scripts/rewrite-aeon-model-markers.sh") \
    "$EFFECTIVE_MODEL" auto default || \
    echo "::warning::rewrite-aeon-model-markers exited non-zero (ignored)"
fi

# Parse token usage from JSON response
INPUT_TOKENS=$(echo "$CLAUDE_OUTPUT" | jq '.usage.input_tokens // 0')
OUTPUT_TOKENS=$(echo "$CLAUDE_OUTPUT" | jq '.usage.output_tokens // 0')
CACHE_READ=$(echo "$CLAUDE_OUTPUT" | jq '.usage.cache_read_input_tokens // 0')
CACHE_CREATION=$(echo "$CLAUDE_OUTPUT" | jq '.usage.cache_creation_input_tokens // 0')
TOTAL_TOKENS=$((INPUT_TOKENS + OUTPUT_TOKENS))

echo "SKILL_INPUT_TOKENS=$INPUT_TOKENS" >> "$GITHUB_OUTPUT"
echo "SKILL_OUTPUT_TOKENS=$OUTPUT_TOKENS" >> "$GITHUB_OUTPUT"
echo "SKILL_CACHE_READ_TOKENS=$CACHE_READ" >> "$GITHUB_OUTPUT"
echo "SKILL_CACHE_CREATION_TOKENS=$CACHE_CREATION" >> "$GITHUB_OUTPUT"
echo "SKILL_TOTAL_TOKENS=$TOTAL_TOKENS" >> "$GITHUB_OUTPUT"
# Session id → lets the post-run "Under the hood" step locate this run's
# transcript (~/.claude/projects/*/<id>.jsonl) and tally tool actions.
# Empty on the grok harness (no Claude transcript) — the step then no-ops.
echo "SESSION_ID=$(echo "$CLAUDE_OUTPUT" | jq -r '.session_id // empty')" >> "$GITHUB_OUTPUT"

echo "::notice::Token usage — model: ${EFFECTIVE_MODEL:-$BANNER_MODEL}, input: $INPUT_TOKENS, output: $OUTPUT_TOKENS, cache_read: $CACHE_READ, cache_creation: $CACHE_CREATION, total: $TOTAL_TOKENS"
