#!/usr/bin/env bash
# Mechanical checks for the feature skill, so "is this already open?" and
# "does this PR close a real issue?" are answered by the GitHub API, not by the
# model's reading of it.
#
#   feature-open-pr.sh covered <owner/repo> <branch> [issue-number]
#     exit 0 and print the PR URL when an open PR from this account already
#     covers the work: same head branch, or its title/body claims #issue with a
#     GitHub closing keyword (Closes/Fixes/Resolves).
#     A branch ending in * matches any head branch with that prefix (for names
#     that carry a date). For an exact name, also exit 0 (printing the branch)
#     when the branch already exists on the remote. exit 1 when nothing covers
#     it. exit 2 when GitHub could not be read: the caller must treat that as
#     covered and skip, never open blind. "This account" is the login the token
#     acts as: from /user when that can be read, else the account `gh auth
#     status` reports (a GitHub App bot reads as "<app-slug>[bot]"), else
#     github-actions[bot]. The login it settled on goes to stderr, so a run can
#     tell which half of the gate answered.
#
#   feature-open-pr.sh issue-open <owner/repo> <issue-number>
#     exit 0 when #N is an open issue (not a pull request). exit 1 otherwise,
#     printing its state (closed, pull-request, missing). exit 2 on API error.
set -euo pipefail

usage() {
  echo "usage: $0 covered <owner/repo> <branch> [issue] | issue-open <owner/repo> <issue>" >&2
  exit 2
}

valid_repo() { [[ "$1" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]]; }
valid_num() { [[ "$1" =~ ^[1-9][0-9]*$ ]]; }
# A login is alphanumeric with hyphens, and a bot's ends in "[bot]". Anything
# else must not reach an --author filter: a filter that matches nothing answers
# "no open PRs", which this gate cannot tell from "nothing covers it".
valid_login() { [[ "$1" =~ ^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\[bot\])?$ ]]; }

cmd=${1:-}
case "$cmd" in
covered)
  [ $# -ge 3 ] && [ $# -le 4 ] || usage
  repo=$2 branch=$3 issue=${4:-}
  valid_repo "$repo" || usage
  [ -n "$branch" ] || usage
  [ -z "$issue" ] || valid_num "$issue" || usage
  # Resolve the token's own login explicitly instead of passing "@me": "@me"
  # needs /user, which 403s for the Actions GITHUB_TOKEN and for a GitHub App
  # installation token, and that would turn every run into exit 2 (skip). The
  # exit status is what decides, not whether the output is empty: a 403 there
  # prints the API error body on stdout, so reading the output alone handed the
  # author filter a JSON blob that matched no PR. `gh auth status` answers the
  # same question without /user, and names an App bot as "<app-slug>[bot]"; the
  # active account wins when several are logged in. github-actions[bot] is the
  # last resort, for a plain Actions token that cannot read either.
  actor=$(gh api user --jq .login 2>/dev/null) || actor=""
  valid_login "$actor" || actor=$(gh auth status --hostname github.com 2>&1 | awk '
    /Logged in to .* account / {
      for (i = 1; i <= NF; i++) if ($i == "account") { login = $(i + 1); if (first == "") first = login }
    }
    /Active account: true/ { if (login != "") { print login; active = 1; exit } }
    END { if (active != 1 && first != "") print first }
  ' || true)
  valid_login "$actor" || actor="github-actions[bot]"
  echo "feature-open-pr: covering $repo as $actor" >&2
  if ! prs=$(gh pr list -R "$repo" --state open --author "$actor" --limit 100 --json number,url,title,body,headRefName 2>/dev/null); then
    echo "could not list open PRs on $repo" >&2
    exit 2
  fi
  # A PR covers #issue only when it claims it the way GitHub reads a claim: one
  # of the nine closing keywords (close/closes/closed, fix/fixes/fixed,
  # resolve/resolves/resolved) and #N on the same line. A body that merely names
  # the issue - a dependency it needs, a follow-up it leaves behind - is not
  # work in flight on it, and counting a bare mention made one in-flight PR
  # block every issue it referenced. The gap cannot span lines either: a heading
  # ending in "does not close" would otherwise claim the "#30 ..." heading
  # below it. GitHub also reads the qualified form "Closes owner/repo#N" as a
  # claim, so that matches too - but only for the repo being covered, since a
  # claim on another repo is not work in flight on this one.
  if url=$(printf '%s' "$prs" | jq -er --arg b "$branch" --arg n "$issue" --arg r "$repo" '
      [ .[] | select((if ($b | endswith("*")) then (.headRefName | startswith($b | rtrimstr("*"))) else .headRefName == $b end)
        or ($n != "" and (((.title // "") + "\n" + (.body // ""))
          | test("(?i)\\b(closes|closed|close|fixes|fixed|fix|resolves|resolved|resolve)[ \\t]*:?[ \\t]*(#" + $n + "|" + ($r | gsub("[.]"; "[.]")) + "#" + $n + ")(?![0-9])")))) ]
      | first | .url'); then
    echo "$url"
    exit 0
  fi
  [[ "$branch" == *'*' ]] && exit 1
  code=$(gh api -i "repos/$repo/branches/$branch" 2>/dev/null | awk 'NR==1{sub(/\r$/, ""); print $2; exit}' || true)
  case "$code" in
  200) echo "branch $branch already exists on $repo"; exit 0 ;;
  404) exit 1 ;;
  *) echo "could not check branch $branch on $repo" >&2; exit 2 ;;
  esac
  ;;
issue-open)
  [ $# -eq 3 ] || usage
  repo=$2 issue=$3
  { valid_repo "$repo" && valid_num "$issue"; } || usage
  resp=$(gh api -i "repos/$repo/issues/$issue" 2>/dev/null || true)
  code=$(printf '%s' "$resp" | awk 'NR==1{sub(/\r$/, ""); print $2; exit}')
  case "$code" in
  200) ;;
  404 | 410) echo missing; exit 1 ;;
  *) echo "could not read $repo#$issue" >&2; exit 2 ;;
  esac
  state=$(printf '%s' "$resp" | awk 'body { print } /^\r?$/ { body = 1 }' | jq -r 'if .pull_request then "pull-request" else .state end')
  [ "$state" = open ] && exit 0
  echo "$state"
  exit 1
  ;;
*) usage ;;
esac
