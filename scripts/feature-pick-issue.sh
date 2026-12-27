#!/usr/bin/env bash
# Candidate issues for the feature skill.
#
#   feature-pick-issue.sh candidates <owner/repo>
#     Print a JSON array of the repo's candidate open issues, best first, and
#     exit 0. Exit 1 (printing []) when there is no candidate. Exit 2 when the
#     input is invalid or GitHub could not be read in full.
#
# Each candidate is {number, title, url, body, tier, complexity, priority}:
#   ai-build           labelled ai-build, any complexity
#   low-s              no non-meta labels, complexity S from size:/complexity:
#                      labels or from the issue body
#   unlabeled-unrated  no labels and no declared complexity; the skill must
#                      judge it low complexity before building it
# Complexity is read from labels `size:<S|M|L|XL|XXL>` and
# `complexity:<S|M|L|XL|XXL>` first (highest wins), then from the body.
# An issue is left out while any issue it names as a blocker is still open.
# Within a tier, higher priority comes first, then lower complexity, then the
# older issue.
set -euo pipefail

LIMIT=1000

usage() {
  echo "usage: $0 candidates <owner/repo>" >&2
  exit 2
}

[ $# -eq 2 ] && [ "$1" = candidates ] || usage
repo=$2
[[ "$repo" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || usage

if ! issues=$(gh issue list -R "$repo" --state open --limit "$LIMIT" \
  --json number,title,body,labels,url,state 2>/dev/null); then
  echo "could not list open issues on $repo" >&2
  exit 2
fi

# A truncated list could hide an open blocker or an ai-build issue.
if ! count=$(printf '%s' "$issues" | jq -e 'if type == "array" then length else error("not a list") end' 2>/dev/null); then
  echo "could not read the open issues on $repo" >&2
  exit 2
fi
if [ "$count" -ge "$LIMIT" ]; then
  echo "$repo has $LIMIT or more open issues; refusing a partial list" >&2
  exit 2
fi

candidates=$(printf '%s' "$issues" | jq -c --arg repo "$repo" '
  def label_names: [(.labels // [])[] | (.name // "") | ascii_downcase];
  def text: (.body // "") | gsub("\r"; "");

  def norm_complexity:
    if test("^(s|xs|small|low)$") then "S"
    elif test("^(m|medium)$") then "M"
    elif test("^(l|large|high)$") then "L"
    elif test("^(xl|extra[- ]?large)$") then "XL"
    elif test("^(xxl|extra[- ]?extra[- ]?large)$") then "XXL"
    else empty end;

  # Values of a "Name: value" field or of a "## Name" heading.
  def field($name):
    [ match("(?im)(?:^|[^A-Za-z])" + $name + "\\**[ \\t]*:\\**[ \\t]*\\**(?<v>[A-Za-z0-9-]+)"; "g"),
      match("(?im)^#+[ \\t]*" + $name + "[ \\t]*\\n(?:[ \\t]*\\n)*[ \\t]*(?:[-*][ \\t]+)?\\**(?<v>[A-Za-z0-9-]+)"; "g")
      | .captures[0].string | ascii_downcase ];

  def label_complexity:
    [ label_names[]
      | capture("^(?:size|complexity):(?<v>.+)$")
      | .v
      | norm_complexity ];

  def body_complexity:
    [ text | field("complexity")[] | norm_complexity ];

  # Prefer the highest declared complexity when several appear.
  def complexity:
    (label_complexity + body_complexity) as $vals
    | if ($vals | index("XXL")) then "XXL"
      elif ($vals | index("XL")) then "XL"
      elif ($vals | index("L")) then "L"
      elif ($vals | index("M")) then "M"
      elif ($vals | index("S")) then "S"
      else "unknown" end;

  def priority:
    [ text | field("priority")[] | select(test("^p[0-3]$")) | ascii_upcase ] | min // "unknown";

  # The rest of the sentence that starts here.
  def sentence: capture("^(?<s>(?:[^.\\n]|\\.(?!\\s|$))*)").s;

  def refs:
    [ match("(?<r>[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)?#(?<n>[0-9]+)"; "g")
      | {repo: (.captures[0].string // $repo), number: (.captures[1].string | tonumber)} ],
    [ match("github\\.com/(?<r>[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)/(?:issues|pull)/(?<n>[0-9]+)"; "g")
      | {repo: .captures[0].string, number: (.captures[1].string | tonumber)} ];

  def blockers:
    text as $body
    | [ ($body | [match("(?i)(?<!not )\\b(?:blocked[ \\t]+by|depends[ \\t]+on|dependent[ \\t]+on)\\b"; "g")][]
          | $body[(.offset + .length):] | sentence),
        ($body | [match("(?im)^[ \\t]*(?:[-*][ \\t]+)?\\**dependencies\\**[ \\t]*:\\**[ \\t]*"; "g")][]
          | $body[(.offset + .length):] | sentence
          | select(test("(?i)^\\s*(none|n/a|no |builds on|related)|blocked[ \\t]+by|depends[ \\t]+on") | not)),
        ($body | [match("(?im)^#+[ \\t]*dependencies[ \\t]*\\n(?<sec>(?:(?!\\n#+[ \\t])[\\s\\S])*)"; "g")][]
          | .captures[0].string | split("\n")[]
          | select(test("^[ \\t]*[-*][ \\t]+(#[0-9]+|https://github\\.com/)")))
      ]
    | [ .[] | refs[] ];

  def blocked($open):
    (label_names | index("blocked")) != null
    or any(blockers[]; (.repo | ascii_downcase) != ($repo | ascii_downcase) or ($open[.number | tostring] // false));

  # Labels that are only size:/complexity: metadata (plus ai-build counted separately).
  def other_labels:
    [ label_names[]
      | select(. != "ai-build" and (test("^(size|complexity):") | not)) ];

  def tier($c):
    label_names as $labels
    | if ($labels | index("ai-build")) != null then "ai-build"
      elif (other_labels | length) > 0 then empty
      elif (text | test("Machine-managed")) then empty
      elif $c == "S" then "low-s"
      elif $c == "unknown" and ($labels | length) == 0 then "unlabeled-unrated"
      else empty end;

  def order($list): . as $v | ($list | index($v)) // ($list | length);

  [ .[] | select(((.state // "") | ascii_downcase) == "open" and (.pull_request | not)) ] as $issues
  | ($issues | map({key: (.number | tostring), value: true}) | from_entries) as $open
  | [ $issues[]
      | select(blocked($open) | not)
      | complexity as $c
      | {number, title, url, body, tier: tier($c), complexity: $c, priority: priority} ]
  | sort_by(
      (.tier | order(["ai-build", "low-s", "unlabeled-unrated"])),
      (.priority | order(["P0", "P1", "P2", "P3"])),
      (.complexity | order(["S", "M", "L", "XL", "XXL"])),
      .number)
') || {
  echo "could not rank the open issues on $repo" >&2
  exit 2
}

printf '%s\n' "$candidates"
[ "$candidates" != "[]" ] || exit 1
