#!/usr/bin/env bash
# Resolve pr-review inline threads whose finding is no longer blocking at the
# current head. A later pr-rework push or operator commit can fix the code
# while the old thread stays unresolved, and an unresolved thread still blocks
# merge when the base branch requires review-thread resolution.
#
# Threads are only touched once pr-review has decided this head
# (pr-review:commit:<sha12>). The verdict comes from the findings in the review
# it posted there.
#
# usage: pr-review-resolve.sh <owner/repo#pr> <40-char-head-sha>
# stdout: resolved <n>, then one "resolved <thread-id> <path>" line per thread
# exit 0: lookup succeeded (n may be 0)
# exit 1: no decision at this head, or a participant requested changes
# exit 2: bad arguments, head mismatch, or GitHub lookup/mutation failed
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/handover.sh
source "$HERE/handover.sh"

usage() {
  echo "usage: $0 <owner/repo#pr> <40-char-head-sha>" >&2
  exit 2
}

gh_api() {
  env -u GH_FORCE_TTY -u CLICOLOR_FORCE NO_COLOR=1 gh api "$@"
}

target=${1:-}
sha=${2:-}
[ $# -eq 2 ] || usage
[[ "$target" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+#[1-9][0-9]*$ ]] || usage
[[ "$sha" =~ ^[0-9a-f]{40}$ ]] || usage

repo=${target%#*}
number=${target##*#}
owner=${repo%/*}
name=${repo#*/}

head=$(gh_api "repos/$repo/pulls/$number" --jq .head.sha) || {
  echo "pr-review-resolve: could not read head of $target" >&2
  exit 2
}
if [ "$head" != "$sha" ]; then
  echo "pr-review-resolve: head changed for $target (expected $sha, found ${head:-missing})" >&2
  exit 2
fi

labels=$(gh_api "repos/$repo/issues/$number/labels?per_page=100" --jq '[.[].name] | join(",")') || {
  echo "pr-review-resolve: could not read labels on $target" >&2
  exit 2
}
lc=",$(printf '%s' "$labels" | tr '[:upper:]' '[:lower:]'),"

# The finding paths come from the review text itself, which stays human-readable.
reviews=$(gh_api --paginate "repos/$repo/pulls/$number/reviews" | jq -s 'add // []') || {
  echo "pr-review-resolve: could not read reviews for $target" >&2
  exit 2
}
# Interim: an old receipt is a decision too.
receipt=$(legacy_receipt "$target" "$sha" "$reviews") || exit 2
if ! label_present "$lc" "$(commit_label pr-review "$sha")" && [ -z "$receipt" ]; then
  echo "skip:no-current-decision"
  exit 1
fi
body=$(printf '%s' "$reviews" | jq -r --arg sha "$sha" '
  def trusted:
    . == "ukiyo-runner-bot[bot]" or . == "ukiyo-runner-bot"
    or . == "github-actions[bot]" or . == "aeonframework";
  [ .[]
    | select(.user.login | trusted)
    | select(.commit_id == $sha)
    | select((.body // "") | test("(^|\n)\\*\\*Verdict\\*\\*:"))
    | {submitted_at, body: (.body // "")}
  ]
  | sort_by(.submitted_at)
  | last // empty
  | .body
') || {
  echo "pr-review-resolve: could not parse reviews for $target" >&2
  exit 2
}
# Someone else asking for changes at this head is not this run's to clear.
others=$(printf '%s' "$reviews" | jq -r --arg sha "$sha" '
  [ .[] | select(.commit_id == $sha)
    | select(.user.login | IN("ukiyo-runner-bot[bot]", "github-actions[bot]", "aeonframework") | not)
    | select(.state | IN("APPROVED", "CHANGES_REQUESTED", "DISMISSED")) ]
  | group_by(.user.login) | map(sort_by(.submitted_at) | last)
  | map(select(.state == "CHANGES_REQUESTED")) | length
') || exit 2
if [ "$others" != 0 ]; then
  echo "skip:blocked"
  exit 1
fi
if [ -z "$body" ]; then
  echo "skip:no-current-decision"
  exit 1
fi
if grep -qE '^- \[CRITICAL\] ' <<<"$body"; then
  verdict='blocked'
elif grep -qE '^- \[ISSUE\] ' <<<"$body"; then
  verdict='discussion-needed'
else
  verdict='approve-ready'
fi

cited_paths=$(printf '%s\n' "$body" | sed -nE 's/^- \[(CRITICAL|ISSUE)\] ([^[:space:]]+):[0-9]+.*/\2/p' | jq -R . | jq -s 'unique')


threads='[]'
cursor=''
while :; do
  if [ -z "$cursor" ]; then
    # shellcheck disable=SC2016 # GraphQL variables are not shell expansions
    page=$(gh_api graphql \
      -f query='query($o:String!,$r:String!,$n:Int!){repository(owner:$o,name:$r){pullRequest(number:$n){reviewThreads(first:100){pageInfo{hasNextPage endCursor} nodes{id isResolved isOutdated path comments(first:1){nodes{author{login} body}}}}}}}' \
      -f o="$owner" -f r="$name" -F n="$number") || {
      echo "pr-review-resolve: could not read review threads for $target" >&2
      exit 2
    }
  else
    # shellcheck disable=SC2016 # GraphQL variables are not shell expansions
    page=$(gh_api graphql \
      -f query='query($o:String!,$r:String!,$n:Int!,$c:String!){repository(owner:$o,name:$r){pullRequest(number:$n){reviewThreads(first:100,after:$c){pageInfo{hasNextPage endCursor} nodes{id isResolved isOutdated path comments(first:1){nodes{author{login} body}}}}}}}' \
      -f o="$owner" -f r="$name" -F n="$number" -f c="$cursor") || {
      echo "pr-review-resolve: could not read review threads for $target" >&2
      exit 2
    }
  fi
  # -n: this filter reads only --argjson values. Without it, jq consumes
  # stdin and prints nothing when stdin is closed.
  if ! printf '%s' "$page" | jq -e '.data.repository.pullRequest.reviewThreads.nodes | type == "array"' >/dev/null; then
    echo "pr-review-resolve: could not read review threads for $target" >&2
    exit 2
  fi
  threads=$(jq -cn --argjson page "$page" --argjson acc "$threads" '
    $acc + $page.data.repository.pullRequest.reviewThreads.nodes
  ') || {
    echo "pr-review-resolve: could not read review threads for $target" >&2
    exit 2
  }
  has_next=$(printf '%s' "$page" | jq -r '.data.repository.pullRequest.reviewThreads.pageInfo.hasNextPage') || {
    echo "pr-review-resolve: could not read review threads for $target" >&2
    exit 2
  }
  cursor=$(printf '%s' "$page" | jq -r '.data.repository.pullRequest.reviewThreads.pageInfo.endCursor // ""') || {
    echo "pr-review-resolve: could not read review threads for $target" >&2
    exit 2
  }
  [ "$has_next" = true ] || break
done

candidates=$(printf '%s' "$threads" | jq -r --arg verdict "$verdict" --argjson cited "$cited_paths" '
  def trusted:
    . == "ukiyo-runner-bot[bot]" or . == "ukiyo-runner-bot"
    or . == "github-actions[bot]" or . == "aeonframework";
  .[]
  | select(.isResolved == false)
  | .comments.nodes[0] as $root
  | select($root != null)
  | select($root.author.login | trusted)
  | select($root.body | test("^\\[(CRITICAL|ISSUE)\\]"))
  | select(
      $verdict == "approve-ready"
      or (.isOutdated == true and ((.path // "") as $path | ($cited | index($path) | not)))
    )
  | [.id, (.path // "")]
  | @tsv
') || {
  echo "pr-review-resolve: could not read review threads for $target" >&2
  exit 2
}

resolved=0
resolved_lines=()
while IFS=$'\t' read -r id path; do
  [ -n "$id" ] || continue
  # shellcheck disable=SC2016 # $id is a GraphQL variable, not a shell expansion
  if ! gh_api graphql \
    -f query='mutation($id:ID!){resolveReviewThread(input:{threadId:$id}){thread{isResolved}}}' \
    -f id="$id" >/dev/null; then
    echo "pr-review-resolve: could not resolve thread $id on $target" >&2
    exit 2
  fi
  resolved=$((resolved + 1))
  resolved_lines+=("resolved $id ${path:-unknown}")
done <<< "$candidates"

printf 'resolved %s\n' "$resolved"
if [ "$resolved" -gt 0 ]; then
  printf '%s\n' "${resolved_lines[@]}"
fi
