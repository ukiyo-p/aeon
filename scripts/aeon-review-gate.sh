#!/usr/bin/env bash
# Deterministic PR handover gates for pr-rework and auto-merge.
#
# The table lives in scripts/handover.sh: approval and disagreement are native
# review state (APPROVED / CHANGES_REQUESTED at the current head, unresolved
# threads), and a push invalidates an older approval.
#
# Agent identities this instance authors and reviews as:
#   ukiyo-runner[bot]       REST / App bot login
#   app/ukiyo-runner        gh pr list / GraphQL author.login
#   ukiyo-reviewer[bot]     the review-only App; it posts pr-review's reviews
#   ukiyo-runner-bot[bot]   the earlier App, still on open PRs
#   app/ukiyo-runner-bot    gh pr list / GraphQL author.login
#   github-actions[bot]     Actions GITHUB_TOKEN
# External bots (dependabot[bot], renovate[bot], aikido-autofix[bot], ...) stay
# out of pr-rework. Human authors remain reworkable.
#
# `need:rework` asks for a rework whatever the last review said. It does not
# override the draft or external-bot skips.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/handover.sh
source "$HERE/handover.sh"

usage() {
  echo "usage: $0 decide <consumer> <owner/repo#pr> <sha> <author> <draft> <labels-csv> <review-state> <unresolved> [reviewer-model] [explicit]" >&2
  echo "       $0 auto-merge|rework|review <owner/repo#pr> <reviewed> <author> <draft> <labels-csv> <review-state> <unresolved> [reviewer-model] [explicit]" >&2
  echo "       $0 rework-author <author-login>" >&2
  echo "       $0 auto-merge-pr|rework-pr|review-pr <owner/repo#pr> [reviewer-model] [explicit]" >&2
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
    [ "$#" -ge 9 ] && [ "$#" -le 11 ] || usage
    decide "${@:2}"
    ;;
  auto-merge)
    [ "$#" -ge 8 ] && [ "$#" -le 10 ] || usage
    gate auto-merge "${@:2}"
    ;;
  rework)
    [ "$#" -ge 8 ] && [ "$#" -le 10 ] || usage
    gate pr-rework "${@:2}"
    ;;
  review)
    [ "$#" -ge 8 ] && [ "$#" -le 10 ] || usage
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
