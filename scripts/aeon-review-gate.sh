#!/usr/bin/env bash
# Deterministic PR handover gates for pr-rework and auto-merge.
#
# The handover state is the set of labels on the PR, read through
# scripts/handover.sh - never a hidden comment in a review body. A label is
# visible to every participant, so a human or another bot can stop a downstream
# run without being able to write code, and one `handover:disagreement` freezes
# the PR whatever any bot decided before it.
#
# A decision only counts while its `handover:head:<sha12>` label names the
# current head commit. A push applies the row-1 reset, so an older verdict
# cannot authorize a merge or block a rework after the code changed.
#
# Agent identities this instance authors and reviews as:
#   ukiyo-runner-bot[bot]   REST / App bot login
#   app/ukiyo-runner-bot    gh pr list / GraphQL author.login
#   github-actions[bot]     Actions GITHUB_TOKEN
# External bots (dependabot[bot], renovate[bot], aikido-autofix[bot], ...) stay
# out of pr-rework. Human authors remain reworkable.
#
# `needs-rework` is the operator override: it asks for rework whatever the
# current decision says. It does not override the draft or external-bot skips,
# and it never overrides `handover:disagreement`, which is row 1.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/handover.sh
source "$HERE/handover.sh"

usage() {
  echo "usage: $0 decide <pr-review|pr-rework|auto-merge|feature> <owner/repo#pr> <40-char-head-sha> <author-login> <true|false> <labels-csv> [reviewer-model] [true|false]" >&2
  echo "       $0 auto-merge|rework|review <owner/repo#pr> <40-char-head-sha> <author-login> <true|false> <labels-csv> [reviewer-model] [true|false]" >&2
  echo "       $0 rework-author <author-login>" >&2
  echo "       $0 auto-merge-pr|rework-pr|review-pr <owner/repo#pr> [reviewer-model] [true|false]" >&2
  echo "       $0 labels <owner/repo#pr>" >&2
  exit 64
}

# Prints the shared decision token for one consumer over the same six arguments.
# Exit 0 = act, 1 = skip, 2 = bad arguments or the labels could not be read.
gate() {
  local consumer="$1"
  shift
  decide "$consumer" "$@"
}

# Prints rework:<author-class> or skip:external-bot:<login>.
rework_author_decision() {
  local author="${1:-}"
  if is_external_bot "$author"; then
    printf 'skip:external-bot:%s\n' "$author"
    return 1
  fi
  if is_agent_identity "$author"; then
    printf 'rework:agent-bot\n'
  else
    printf 'rework:human\n'
  fi
  return 0
}

case "${1:-}" in
  decide)
    [ "$#" -ge 7 ] && [ "$#" -le 9 ] || usage
    decide "$2" "$3" "$4" "$5" "$6" "$7" "${8:-}" "${9:-false}"
    ;;
  auto-merge)
    [ "$#" -ge 6 ] && [ "$#" -le 8 ] || usage
    gate auto-merge "${@:2}"
    ;;
  rework)
    [ "$#" -ge 6 ] && [ "$#" -le 8 ] || usage
    gate pr-rework "${@:2}"
    ;;
  review)
    [ "$#" -ge 6 ] && [ "$#" -le 8 ] || usage
    gate pr-review "${@:2}"
    ;;
  rework-author)
    [ "$#" -eq 2 ] || usage
    rework_author_decision "$2"
    ;;
  auto-merge-pr)
    [ "$#" -ge 2 ] && [ "$#" -le 3 ] || usage
    pr_decide "$2" auto-merge "${3:-}"
    ;;
  rework-pr)
    [ "$#" -eq 2 ] || usage
    pr_decide "$2" pr-rework
    ;;
  review-pr)
    [ "$#" -ge 2 ] && [ "$#" -le 4 ] || usage
    pr_decide "$2" pr-review "${3:-}" "${4:-false}"
    ;;
  labels)
    [ "$#" -eq 2 ] || usage
    pr_labels_csv "$2"
    ;;
  *) usage ;;
esac
