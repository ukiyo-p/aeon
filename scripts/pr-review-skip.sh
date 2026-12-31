#!/usr/bin/env bash
# Deterministic skip rules for the pr-review skill.
#
# Both checks read the labels on the PR (scripts/handover.sh), not a hidden
# comment in its body:
#
# Model check: a bot PR is skipped only when its `handover:model:<slug>` label
# equals this run's reviewer model. A PR with no model label is unknown-model
# and stays reviewable, and an empty reviewer model cannot match.
#
# Head check: once the current head carries a `handover:head:<sha12>` decision,
# later runs skip until the SHA changes. A push applies the row-1 reset, which
# drops that label, so new code is reviewable again without any cleanup.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/handover.sh
source "$HERE/handover.sh"

usage() {
  echo "usage: $0 model <author-login> <labels-csv> [reviewer-model]" >&2
  echo "       $0 decide <owner/repo#pr> <40-char-head-sha> <author-login> <true|false> <labels-csv> [reviewer-model] [true|false]" >&2
  echo "       $0 decide-pr <owner/repo#pr> [reviewer-model] [true|false]" >&2
  exit 64
}

# Prints review:<reason> or skip:bot-same-model.
# Exit 0 = reviewable on the model check, 1 = skip, 2 = bad arguments.
model_decision() {
  local author="$1" labels="${2:-}" reviewer="${3:-}"
  local lc recorded reviewer_slug
  if ! is_bot_author "$author"; then
    printf 'review:human\n'
    return 0
  fi
  lc=",$(printf '%s' "$labels" | tr '[:upper:]' '[:lower:]'),"
  if label_present "$lc" "$L_SKIP_SAME_MODEL"; then
    printf 'skip:bot-same-model\n'
    return 1
  fi
  recorded=$(recorded_model_slug "${lc#,}" || true)
  reviewer_slug=$(slug "${reviewer:-${AEON_MODEL:-}}")
  if [ -n "$recorded" ] && [ -n "$reviewer_slug" ] && [ "$recorded" = "$reviewer_slug" ]; then
    printf 'skip:bot-same-model\n'
    return 1
  fi
  if [ -n "$recorded" ]; then
    printf 'review:bot-different-model\n'
  else
    printf 'review:bot-unknown-model\n'
  fi
}

# The full nine-row table for pr-review. Exit 0 = review, 1 = skip,
# 2 = the state could not be read (treat as skip, never review blind).
decide_pr() {
  local target="$1" sha="$2" author="$3" draft="$4" labels="$5"
  local reviewer="${6:-}" explicit="${7:-false}"
  decide pr-review "$target" "$sha" "$author" "$draft" "$labels" "$reviewer" "$explicit"
}

case "${1:-}" in
  model)
    [ "$#" -ge 3 ] && [ "$#" -le 4 ] || usage
    model_decision "$2" "$3" "${4:-}"
    ;;
  decide)
    [ "$#" -ge 6 ] && [ "$#" -le 8 ] || usage
    decide_pr "$2" "$3" "$4" "$5" "$6" "${7:-}" "${8:-false}"
    ;;
  decide-pr)
    [ "$#" -ge 2 ] && [ "$#" -le 4 ] || usage
    pr_decide "$2" pr-review "${3:-}" "${4:-false}"
    ;;
  *) usage ;;
esac
