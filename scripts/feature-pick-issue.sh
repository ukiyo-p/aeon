#!/usr/bin/env bash
# Candidate issues for the feature skill.
#
#   feature-pick-issue.sh candidates <owner/repo>
#     Print a JSON array of the repo's candidate open issues, best first, and
#     exit 0. Exit 1 (printing []) when there is no candidate. Exit 2 when the
#     input is invalid or GitHub could not be read in full.
#
# Each candidate is {number, title, url, body, tier, complexity, priority}:
#   ai-build           labelled ai-build, any effort
#   low-s              effort S or M and no labels besides size:/effort:
#   unlabeled-unrated  no labels and no declared effort; the skill must
#                      judge it low effort before building it
# Effort comes from size:<S|M|L|XL|XXL> and effort:<S|M|L|XL|XXL>
# labels, or from the issue body when neither is present. When several
# values are declared, the highest wins.
# An issue is left out while any hard blocker named under ## Dependencies
# (or a legacy Dependencies: line) is still open, or while it carries the
# blocked label. Refs under ## Related, "Related, not blocking:", Unblocks:,
# or elsewhere in the body do not count. Within a tier, higher priority
# comes first, then lower effort, then the older issue.
set -euo pipefail

LIMIT=1000

usage() {
  echo "usage: $0 candidates <owner/repo>" >&2
  exit 2
}

[ $# -eq 2 ] && [ "$1" = candidates ] || usage
repo=$2
[[ "$repo" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || usage

# Any GH_FORCE_TTY value, including 0, or CLICOLOR_FORCE can color --json and break jq.
if ! issues=$(env -u GH_FORCE_TTY -u CLICOLOR_FORCE NO_COLOR=1 \
  gh issue list -R "$repo" --state open --limit "$LIMIT" \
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

  def scale: ["S", "M", "L", "XL", "XXL"];

  # Values of a "Name: value" field or of a "## Name" heading.
  def field($name):
    [ match("(?im)(?:^|[^A-Za-z])" + $name + "\\**[ \\t]*:\\**[ \\t]*\\**(?<v>[A-Za-z0-9]+)"; "g"),
      match("(?im)^#+[ \\t]*" + $name + "[ \\t]*\\n(?:[ \\t]*\\n)*[ \\t]*(?:[-*][ \\t]+)?\\**(?<v>[A-Za-z0-9]+)"; "g")
      | .captures[0].string | ascii_downcase ];

  def is_size_label: test("^(size|effort):(s|m|l|xl|xxl)$");

  def label_complexity:
    [ label_names[] | select(is_size_label) | split(":")[1] | ascii_upcase ];

  def body_complexity:
    [ text | (field("effort") + field("complexity"))[]
      | if test("^(s|xs|small|low)$") then "S"
        elif test("^(m|medium)$") then "M"
        elif test("^(l|large|high)$") then "L"
        elif test("^(xl|xxl)$") then ascii_upcase
        else empty end ];

  def complexity:
    label_complexity as $labelled
    | (if ($labelled | length) > 0 then $labelled else body_complexity end) as $vals
    | [ scale[] | select(. as $v | $vals | index($v)) ] | last // "unknown";

  def priority:
    [ text | field("priority")[] | select(test("^p[0-3]$")) | ascii_upcase ] | min // "unknown";

  # The rest of the sentence that starts here.
  def sentence: capture("^(?<s>(?:[^.\\n]|\\.(?!\\s|$))*)").s;

  def refs:
    [ match("(?<r>[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)?#(?<n>[0-9]+)"; "g")
      | {repo: (.captures[0].string // $repo), number: (.captures[1].string | tonumber)} ],
    [ match("github\\.com/(?<r>[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)/(?:issues|pull)/(?<n>[0-9]+)"; "g")
      | {repo: .captures[0].string, number: (.captures[1].string | tonumber)} ];

  # Only ## Dependencies (until the next ## heading) and a legacy
  # Dependencies: line feed blockers. Soft tails inside that section
  # ("Related, not blocking:", "## Related", "Unblocks:") are cut first so
  # related bullets never count. "None" / "No hard blockers" means empty.
  def deps_sections:
    [ match("(?im)^#+[ \\t]*dependencies[ \\t]*\\n(?<sec>(?:(?!\\n#+[ \\t])[\\s\\S])*)"; "g")
      | .captures[0].string ]
    +
    [ match("(?im)^[ \\t]*(?:[-*][ \\t]+)?\\**dependencies\\**[ \\t]*:\\**[ \\t]*(?<rest>[^\\n]*)"; "g")
      | .captures[0].string ];

  def trim_related:
    sub("(?is)(?:^|\\n)[ \\t]*(?:#+[ \\t]*)?Related(?:[ \\t]*,?[ \\t]*not[ \\t]+blocking)?[ \\t]*:.*"; "")
    | sub("(?is)(?:^|\\n)[ \\t]*(?:#+[ \\t]*)?Unblocks[ \\t]*:.*"; "");

  def is_none_deps:
    test("(?i)^\\s*(?:[-*]\\s+)?(?:\\*\\*)?(?:no(?:ne|\\s+hard\\s+blockers?)|n/?a|nothing)(?:\\*\\*)?\\b");

  def blockers:
    text as $body
    | [ ($body | deps_sections[])
        | trim_related
        | select(length > 0)
        | select(is_none_deps | not)
        | select(test("(?i)^\\s*(?:builds on|related)\\b") | not) ]
    | [ .[] as $sec |
        ($sec | [match("(?i)(?<!not )\\b(?:blocked[ \\t]+by|depends[ \\t]+on|dependent[ \\t]+on)\\b"; "g")][]
          | $sec[(.offset + .length):] | sentence),
        ($sec | split("\n")[]
          | select(test("^[ \\t]*[-*][ \\t]+(?:\\*\\*)?(?:[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)?#[0-9]+|^[ \\t]*[-*][ \\t]+https://github\\.com/"))
          | select(test("(?i)not[ \\t]+blocking|does[ \\t]+not[ \\t]+wait") | not)) ]
    | [ .[] | refs[] ];

  def blocked($open):
    (label_names | index("blocked")) != null
    or any(blockers[]; (.repo | ascii_downcase) != ($repo | ascii_downcase) or ($open[.number | tostring] // false));

  def tier($c):
    label_names as $labels
    | if ($labels | index("ai-build")) != null then "ai-build"
      elif any($labels[]; is_size_label | not) then empty
      elif (text | test("Machine-managed")) then empty
      elif $c == "S" or $c == "M" then "low-s"
      elif $c == "unknown" then "unlabeled-unrated"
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
      (.complexity | order(scale)),
      .number)
') || {
  echo "could not rank the open issues on $repo" >&2
  exit 2
}

printf '%s\n' "$candidates"
[ "$candidates" != "[]" ] || exit 1
