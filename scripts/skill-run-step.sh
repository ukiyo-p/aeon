#!/usr/bin/env bash
# skill-run-step.sh - Run-step helpers sourced by .github/workflows/diel-cloud.yml.
#
# The inline Run scalar has to stay at or under 20500 characters. These helpers
# are loaded from the starting commit before the harness starts, so a skill
# cannot rewrite them mid-step.
#
#   resolve_harness_timeout   RH_TIMEOUT already holds the fallback seconds
#   record_skill_run          writes the model, result, and token outputs

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  echo "skill-run-step.sh must be sourced" >&2
  exit 1
fi

resolve_harness_timeout() {
  if ! SKILL_TIMEOUT=$(bash scripts/skill_mode.sh timeout "$SKILL_NAME"); then
    echo "::error::invalid skill timeout for ${SKILL_NAME}"
    exit 1
  fi
  if [ -n "$SKILL_TIMEOUT" ]; then RH_TIMEOUT="$SKILL_TIMEOUT"; fi
  echo "harness timeout ${RH_TIMEOUT}s"
}

record_skill_run() {
  # Record the model the run's envelope reports, not the one config asked
  # for: a gateway can remap it. Writes SKILL_MODEL, SKILL_MODEL_REQUESTED
  # and SKILL_MODEL_SOURCE (token-usage.csv, signed run manifest).
  printf '%s' "$CLAUDE_OUTPUT" | bash scripts/effective-model.sh "$HARNESS" "$BASE_MODEL" "${RH_MODEL_ARG:-}" >> "$GITHUB_OUTPUT"
  # Same value for the Token usage notice below (the helper's line is the last one).
  EFFECTIVE_MODEL=$(sed -n 's/^SKILL_MODEL=//p' "$GITHUB_OUTPUT" | tail -1)

  # Extract and print the text result so logs still show skill output
  RESULT_TEXT=$(echo "$CLAUDE_OUTPUT" | jq -r '.result // empty')
  echo "$RESULT_TEXT"
  # Save result for output capture step
  echo "$RESULT_TEXT" > /tmp/skill-result.txt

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
}
