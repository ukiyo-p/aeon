# shellcheck shell=bash
# envelope.sh — emit/validate the Claude Code-compatible JSON envelope.
#
# The contract every adapter must satisfy on stdout:
#   { "result": "<text>",
#     "usage": { "input_tokens": N, "output_tokens": N,
#                "cache_read_input_tokens": N, "cache_creation_input_tokens": N },
#     "session_id": "<optional>", "total_cost_usd": <optional>,
#     "model": "<optional: the model the harness reports it actually ran>" }
# Diagnostics go to stderr. Exit 0 on success; non-zero on failure; an abnormal
# model stop with no output must FAIL, never emit partial-as-success.

emit_envelope() {
  # emit_envelope RESULT INPUT OUTPUT CACHE_READ CACHE_CREATION [COST] [SESSION_ID] [MODEL]
  local result="$1" tin="${2:-0}" tout="${3:-0}" tcr="${4:-0}" tcc="${5:-0}" cost="${6:-}" sid="${7:-}" model="${8:-}"
  local n
  for n in tin tout tcr tcc; do   # guard non-numeric extractions back to 0
    case "${!n}" in ''|*[!0-9]*) printf -v "$n" 0 ;; esac
  done
  jq -cn --arg result "$result" \
    --argjson tin "$tin" --argjson tout "$tout" --argjson tcr "$tcr" --argjson tcc "$tcc" \
    --arg cost "$cost" --arg sid "$sid" --arg model "$model" '
    {result: $result,
     usage: {input_tokens: $tin, output_tokens: $tout,
             cache_read_input_tokens: $tcr, cache_creation_input_tokens: $tcc}}
    + (if $sid != "" then {session_id: $sid} else {} end)
    + (if $model != "" then {model: $model} else {} end)
    + (if ($cost != "") and ($cost | test("^[0-9]+(\\.[0-9]+)?$")) then {total_cost_usd: ($cost | tonumber)} else {} end)'
}

validate_envelope() {
  # reads an envelope on stdin; exit 0 iff it satisfies the contract
  jq -e '
    type == "object"
    and (.result | type == "string")
    and (.usage | type == "object")
    and ([.usage.input_tokens, .usage.output_tokens,
          .usage.cache_read_input_tokens, .usage.cache_creation_input_tokens]
         | all(type == "number"))' >/dev/null
}

wrap_raw_output() {
  # Report unparseable adapter output without publishing it as a successful
  # envelope. Callers must terminate with this function's documented status.
  local buf="${RH_TMPDIR:-${TMPDIR:-/tmp}}/wrap-raw-$$.txt"
  cat > "$buf"
  local bytes
  bytes=$(wc -c < "$buf" | tr -d ' ')
  echo "rh-wrap-fallback: harness=${RH_HARNESS:-unknown} bytes=$bytes; unparseable harness output rejected (raw output follows)" >&2
  if [ -s "$buf" ]; then
    echo "rh-wrap-fallback raw output (last 4000 bytes):" >&2
    tail -c 4000 "$buf" >&2
    printf '\n' >&2
  fi
  return 3
}

# Failure-evidence dump: adapters register paths in $RH_TMPDIR/rh-debug-files
# (one per line, BEFORE the CLI invocation) so a timeout still shows WHY the run
# stalled before the EXIT trap deletes the scratch dir. A directory entry means
# "newest regular file beneath" — qwen's chat JSONL session id is minted at
# runtime, so only its parent dir is knowable up front. Bounded and
# schema-agnostic; every line is prefixed rh-debug: so gateway-error.sh can
# exclude the whole dump from the saved error signature. Job-log stderr is
# secret-masked by the runner; artifacts are NOT — hence no artifact upload.
rh_dump_debug_files() {
  local reg="${RH_TMPDIR:-}/rh-debug-files" f newest
  [ -f "$reg" ] || return 0
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    if [ -d "$f" ]; then
      newest=$(find "$f" -type f -printf '%T@\t%p\n' 2>/dev/null | sort -n | tail -1 | cut -f2-)
      [ -n "$newest" ] || continue; f="$newest"
    fi
    [ -f "$f" ] || continue
    echo "rh-debug: tail of $f" >&2
    case "$f" in
      *.jsonl) tail -n 30 "$f" | cut -c1-400 | sed 's/^/rh-debug: /' >&2 ;;
      *)       tail -c 4000 "$f" | sed 's/^/rh-debug: /' >&2 ;;
    esac
  done < "$reg"
  return 0
}
