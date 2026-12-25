#!/usr/bin/env bash
# Deterministic skip rules for the pr-review skill.
#
# Model check: a bot PR is skipped only when its recorded model matches this
# run's reviewer model. Unmarked / unknown-model PRs are reviewable. An empty
# reviewer model cannot match, so those PRs stay reviewable too.
#
# SHA check: once this account has posted a receipt-bearing review at the
# current head, later runs skip until the head SHA changes.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REVIEWED="$HERE/dev-loop-review.sh"

usage() {
  echo "usage: $0 model <author-login> <body-file> [reviewer-model]" >&2
  echo "       $0 decide <owner/repo#pr> <40-char-head-sha> <author-login> <body-file> [reviewer-model]" >&2
  exit 64
}

trim() {
  local value="${1:-}"
  value="${value#"${value%%[![:space:]]*}"}"
  value="${value%"${value##*[![:space:]]}"}"
  printf '%s' "$value"
}

is_bot_author() {
  local author="${1:-}"
  [[ "$author" == *'[bot]'* || "$author" == aeonframework ]]
}

# Last <!-- aeon-model:X --> marker in the body, trimmed. Empty when absent.
recorded_model() {
  local body_file="$1" marker model
  [ -f "$body_file" ] || {
    echo "pr-review skip: body file is missing: $body_file" >&2
    return 2
  }
  marker=$(grep -oE '<!--[[:space:]]*aeon-model:[^>]*-->' "$body_file" | tail -n 1 || true)
  [ -n "$marker" ] || {
    printf ''
    return 0
  }
  model=${marker#*aeon-model:}
  model=${model%-->}
  trim "$model"
}

reviewer_model() {
  trim "${1:-${AEON_MODEL:-}}"
}

# Prints review:<reason> or skip:bot-same-model.
# Exit 0 = reviewable on the model check, 1 = skip, 2 = could not read the body.
model_decision() {
  local author="$1" body_file="$2" reviewer recorded
  reviewer=$(reviewer_model "${3:-}")
  recorded=$(recorded_model "$body_file") || return $?

  if ! is_bot_author "$author"; then
    printf 'review:human\n'
    return 0
  fi

  if [ -n "$recorded" ] && [ -n "$reviewer" ] && [ "$recorded" = "$reviewer" ]; then
    printf 'skip:bot-same-model\n'
    return 1
  fi

  if [ -n "$recorded" ]; then
    printf 'review:bot-different-model\n'
  else
    printf 'review:bot-unknown-model\n'
  fi
  return 0
}

# Model check, then the SHA receipt check. Exit 0 review, 1 skip, 2 unavailable.
decide() {
  local target="$1" sha="$2" author="$3" body_file="$4" reviewer="${5:-}"
  local model_out model_rc=0 reviewed_rc=0

  model_out=$(model_decision "$author" "$body_file" "$reviewer") || model_rc=$?
  if [ "$model_rc" -eq 2 ]; then
    echo "pr-review skip: could not read PR body" >&2
    return 2
  fi
  if [ "$model_rc" -eq 1 ]; then
    printf '%s\n' "$model_out"
    return 1
  fi

  "$REVIEWED" reviewed "$target" "$sha" >/dev/null || reviewed_rc=$?
  case "$reviewed_rc" in
    0)
      printf 'skip:dup-SHA\n'
      return 1
      ;;
    1)
      printf '%s\n' "$model_out"
      return 0
      ;;
    *)
      printf 'skip:review-check-unavailable\n'
      return 2
      ;;
  esac
}

case "${1:-}" in
  model)
    [ "$#" -eq 3 ] || [ "$#" -eq 4 ] || usage
    model_decision "$2" "$3" "${4:-}"
    ;;
  decide)
    [ "$#" -eq 5 ] || [ "$#" -eq 6 ] || usage
    decide "$2" "$3" "$4" "$5" "${6:-}"
    ;;
  *) usage ;;
esac
