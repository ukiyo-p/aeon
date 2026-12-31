#!/usr/bin/env bash
# Deterministic skip rules for the pr-review skill.
#
# Model check: a bot PR is skipped only when the model that wrote it
# (feature:model or pr-rework:model) is this run's reviewer model. A PR with no
# such label is unknown-model and stays reviewable.
#
# Head check: a pr-review:commit:<sha12> label for the current head skips it. A
# push changes the head, so new code is reviewable again without any cleanup.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/handover.sh
source "$HERE/handover.sh"

usage() {
  echo "usage: $0 model <author-login> <labels-csv> [reviewer-model]" >&2
  echo "       $0 decide <owner/repo#pr> <sha> <author> <draft> <labels-csv> <review-state> <unresolved> [reviewer-model] [explicit]" >&2
  echo "       $0 decide-pr <owner/repo#pr> [reviewer-model] [explicit]" >&2
  exit 64
}

case "${1:-}" in
  model)
    [ "$#" -ge 3 ] && [ "$#" -le 4 ] || usage
    model_decision "$2" "$3" "${4:-}"
    ;;
  decide)
    [ "$#" -ge 8 ] && [ "$#" -le 10 ] || usage
    decide pr-review "${@:2}"
    ;;
  decide-pr)
    [ "$#" -ge 2 ] && [ "$#" -le 4 ] || usage
    pr_decide "$2" pr-review "${3:-}" "${4:-false}"
    ;;
  *) usage ;;
esac
