#!/usr/bin/env bash
# Mechanical issue ranking for the feature skill: only open GitHub issues are
# buildable, preferring `ai-build`, with a narrow unlabeled low-complexity
# fallback.
#
#   feature-pick-issue.sh rank
#     Read a JSON array of issues from stdin (gh issue list --json shape:
#     number,title,body,labels[{name}],url,state). Print ranked eligible
#     candidates as a JSON array. Each element gains:
#       tier        "ai-build" | "unlabeled-s"
#       complexity  "S" | "M" | "L" | "unknown"
#       blocked     boolean (body looks like it is still blocked)
#
#   feature-pick-issue.sh select <owner/repo> [exclude-number...]
#     Fetch open issues for the repo and print the best eligible candidate as
#     JSON. Skip any exclude-number (already covered by an open PR). Exit 1 when
#     nothing is eligible. Exit 2 when GitHub could not be read.
#
# Eligibility (shared by rank and select):
#   - open issue only (pull_request fields are refused)
#   - not blocked (body matches a "Blocked by #N" style claim)
#   - tier ai-build: has an `ai-build` label (any complexity)
#   - tier unlabeled-s: no labels at all AND complexity is S/small
# Prefer every ai-build candidate over every unlabeled-s candidate. Within a
# tier: lower complexity, then lower issue number.
set -euo pipefail

usage() {
  echo "usage: $0 rank | select <owner/repo> [exclude-number...]" >&2
  exit 2
}

valid_repo() { [[ "$1" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]]; }
valid_num() { [[ "$1" =~ ^[1-9][0-9]*$ ]]; }

# Rank stdin JSON. Shared by both commands so select cannot drift from rank.
rank_issues() {
  local exclude_json=${1:-[]}
  jq -c --argjson exclude "$exclude_json" '
    def label_names:
      [(.labels // [])[] | (if type == "object" then (.name // "") else . end)
        | ascii_downcase | select(length > 0)];
    def has_ai_build:
      (label_names | index("ai-build")) != null;
    def unlabeled:
      (label_names | length) == 0;
    def complexity:
      ((.body // "") + "\n" + (.title // "")) as $text
      | (if ($text | test("(?i)\\bcomplexity\\b[^\\n]{0,40}\\b(s|small)\\b")) then "S"
         elif ($text | test("(?i)\\bcomplexity\\b[^\\n]{0,40}\\b(m|medium)\\b")) then "M"
         elif ($text | test("(?i)\\bcomplexity\\b[^\\n]{0,40}\\b(l|large)\\b")) then "L"
         else "unknown" end);
    def looks_blocked:
      ((.body // "") | test("(?i)\\bblocked[ \\t]+by\\b[^\\n#]{0,40}#[0-9]+"));
    def complexity_rank:
      if . == "S" then 0 elif . == "M" then 1 elif . == "L" then 2 else 3 end;
    def open_issue:
      ((.state // "open") | ascii_downcase) == "open"
      and (.pull_request | not)
      and ((.number | type) == "number");
    [ .[]
      | select(open_issue)
      | select((.number | tostring) as $n | ($exclude | map(tostring) | index($n)) | not)
      | . as $issue
      | (complexity) as $c
      | (looks_blocked) as $blocked
      | select($blocked | not)
      | if has_ai_build then
          $issue + {tier: "ai-build", complexity: $c, blocked: false}
        elif unlabeled and ($c == "S") then
          $issue + {tier: "unlabeled-s", complexity: $c, blocked: false}
        else empty end
    ]
    | sort_by(
        (if .tier == "ai-build" then 0 else 1 end),
        (.complexity | complexity_rank),
        .number
      )
  '
}

cmd=${1:-}
case "$cmd" in
rank)
  [ $# -eq 1 ] || usage
  rank_issues '[]'
  ;;
select)
  [ $# -ge 2 ] || usage
  repo=$2
  valid_repo "$repo" || usage
  shift 2
  excludes=()
  for n in "$@"; do
    valid_num "$n" || usage
    excludes+=("$n")
  done
  if [ "${#excludes[@]}" -eq 0 ]; then
    exclude_json='[]'
  else
    exclude_json=$(printf '%s\n' "${excludes[@]}" | jq -Rsc 'split("\n") | map(select(length>0) | tonumber)')
  fi
  if ! issues=$(gh issue list -R "$repo" --state open --limit 100 \
    --json number,title,body,labels,url,state 2>/dev/null); then
    echo "could not list open issues on $repo" >&2
    exit 2
  fi
  ranked=$(printf '%s' "$issues" | rank_issues "$exclude_json") || exit 2
  if ! pick=$(printf '%s' "$ranked" | jq -cer 'first // empty'); then
    exit 1
  fi
  printf '%s\n' "$pick"
  ;;
*) usage ;;
esac
