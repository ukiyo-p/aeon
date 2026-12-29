#!/usr/bin/env bash
# Confirm one pull request's mergeStateStatus with a per-PR lookup.
#
# `gh pr list --json mergeStateStatus` and a repository-wide GraphQL
# `pullRequests { mergeStateStatus }` query can both report BLOCKED for a PR
# that `gh pr view` and a per-PR GraphQL query report as CLEAN. Auto-merge
# must gate on the value this script prints.
#
# GitHub also computes mergeStateStatus lazily. UNKNOWN is retried once after
# AUTO_MERGE_STATE_RETRY_SECONDS (default 3).
#
# usage: auto-merge-state.sh <owner/repo> <number>
# stdout: the confirmed status, one line
# exit 0: CLEAN
# exit 1: a definite status other than CLEAN
# exit 2: bad arguments, lookup failed, or still UNKNOWN
set -euo pipefail

usage() {
  echo "usage: $0 <owner/repo> <number>" >&2
  exit 2
}

repo=${1:-}
number=${2:-}
[ $# -eq 2 ] || usage
[[ "$repo" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || usage
[[ "$number" =~ ^[1-9][0-9]*$ ]] || usage

retry_seconds=${AUTO_MERGE_STATE_RETRY_SECONDS:-3}
[[ "$retry_seconds" =~ ^[0-9]+$ ]] || {
  echo "auto-merge-state: AUTO_MERGE_STATE_RETRY_SECONDS must be a non-negative integer" >&2
  exit 2
}

read_status() {
  local json status
  if ! json=$(env -u GH_FORCE_TTY -u CLICOLOR_FORCE NO_COLOR=1 \
    gh pr view "$number" -R "$repo" --json mergeStateStatus); then
    echo "auto-merge-state: gh pr view failed for ${repo}#${number}" >&2
    return 2
  fi
  if ! status=$(printf '%s' "$json" | jq -r '.mergeStateStatus // "UNKNOWN"' 2>/dev/null); then
    echo "auto-merge-state: gh pr view returned unreadable JSON for ${repo}#${number}" >&2
    return 2
  fi
  case "$status" in
    CLEAN|BLOCKED|BEHIND|DIRTY|DRAFT|HAS_HOOKS|UNKNOWN|UNSTABLE)
      printf '%s\n' "$status"
      ;;
    *)
      echo "auto-merge-state: unexpected mergeStateStatus '${status}' for ${repo}#${number}" >&2
      return 2
      ;;
  esac
}

status=$(read_status) || exit 2
if [ "$status" = UNKNOWN ]; then
  sleep "$retry_seconds"
  status=$(read_status) || exit 2
fi

printf '%s\n' "$status"
if [ "$status" = CLEAN ]; then
  exit 0
fi
if [ "$status" = UNKNOWN ]; then
  exit 2
fi
exit 1
