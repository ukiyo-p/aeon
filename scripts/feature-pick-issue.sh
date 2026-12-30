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
# An issue is left out while it carries the blocked label or while any
# blocker under its "## Dependencies" heading (or in an older
# "Dependencies:" field) is still open. Refs elsewhere in the body, such as
# "## Related", never block. Within a tier, higher priority comes first,
# then lower effort, then the older issue.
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

  def ref_re: "(?:[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)?#[0-9]+";

  # GitHub issue and PR URLs become owner/repo#N, so one form is left to read.
  def plain_refs:
    gsub("\\[[^\\]\\n]*\\]\\(<?https?://(?:www\\.)?github\\.com/(?<r>[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)/(?:issues|pull)/(?<n>[0-9]+)[^)\\s]*>?\\)"; "\(.r)#\(.n)")
    | gsub("(?:https?://)?(?:www\\.)?github\\.com/(?<r>[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)/(?:issues|pull)/(?<n>[0-9]+)(?:[#?/][^\\s)>]*[^\\s)>.,;])?"; "\(.r)#\(.n)");

  def refs:
    [ match("(?<r>[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)?#(?<n>[0-9]+)"; "g")
      | {repo: (.captures[0].string // $repo), number: (.captures[1].string | tonumber)} ];

  def heading_level: (capture("^ {0,3}(?<h>#{1,6})[ \\t]").h | length) // 0;
  def is_item: test("^[ \\t]*(?:[-*+]|[0-9]+[.)])[ \\t]");
  def is_blank: test("^[ \\t]*$");

  # A line without its heading, list, checkbox, or emphasis markers.
  def bare:
    sub("^[ \\t]*(?:#{1,6}[ \\t]+|(?:[-*+]|[0-9]+[.)])[ \\t]+)?(?:\\[[ xX]\\][ \\t]+)?"; "")
    | gsub("\\*\\*|__|`"; "")
    | sub("^[_*]+"; "") | sub("[_* \\t]+$"; "")
    | gsub("[_*]+:|:[_*]+"; ":");

  def is_deps_heading: bare | test("(?i)^dependenc(?:y|ies)[ \\t]*:?$");
  def legacy_deps:
    if (bare | test("(?i)^dependenc(?:y|ies)[ \\t]*:")) then bare | sub("^[^:]*:[ \\t]*"; "")
    elif test("^[ \\t]*(?:\\*\\*|__)(?i:dependenc(?:y|ies))(?:\\*\\*|__)[ \\t]*$") then ""
    else null end;

  # Each Dependencies section as a list of lines. A heading runs to the next
  # heading of the same or a higher level; a legacy "Dependencies:" field
  # covers its own line, or the list below it when that line is empty.
  def deps_sections:
    reduce (split("\n")[]) as $l ({fence: false, level: 0, list: false, out: []};
      ($l | heading_level) as $lv
      | if ($l | test("^[ \\t]*(?:```|~~~)")) then .fence |= not
        elif .fence then .
        elif $lv > 0 and .level > 0 and $lv > .level then .out[-1] += [$l]
        elif $lv > 0 then
          .list = false
          | if ($l | is_deps_heading) then .level = $lv | .out += [[]] else .level = 0 end
        elif .level > 0 then
          if ($l | test("^ {0,3}(?:-{3,}|\\*{3,}|_{3,})[ \\t]*$")) then .level = 0 else .out[-1] += [$l] end
        elif ($l | legacy_deps) != null then
          ($l | legacy_deps) as $rest | .out += [[$rest]] | .list = ($rest | is_blank)
        elif .list and ($l | is_item or is_blank) then .out[-1] += [$l]
        else .list = false end)
    | .out;

  def says_none:
    test("(?i)^(?:there (?:are|is) )?(?:none|n/?a|nothing|_?no response|no(?: (?:hard|open|known|other|remaining|outstanding|direct|external|blocking))* (?:blockers?|dependenc(?:y|ies)|prerequisites?|pre-?reqs?))\\b");

  def says_unrelated:
    test("(?i)^(?:related|relates|see also|unblocks?|unlocks?|blocks|enables|supports|feeds|builds? on|built on|coordinates? with|informs|assumptions?|notes?|optional|soft|downstream|dependents|consumed by|used by|informational|context)\\b");

  def says_blocked:
    test("(?i)^(?:(?:this|it)(?: (?:issue|task|work))? (?:is |still )*)?(?:hard )?(?:blocked (?:by|on)|depends? on|dependent on|blockers?|blocking|prerequisites?|pre-?reqs?|requires|dependenc(?:y|ies))\\b");

  def denies_blocking:
    test("(?i)\\b(?:(?:not|never|no longer|isn.t|aren.t) (?:a |an )?(?:hard )?(?:block(?:ed|ing|ers?)?|dependent|dependenc(?:y|ies)|prerequisites?)|(?:does not|do not|doesn.t|don.t|won.t|will not) (?:hard )?(?:block|depend|wait)|non[- ]?block(?:ing|ers?)|soft dependenc(?:y|ies)|(?:not|isn.t) a hard)\\b");

  def sentences: [splits("(?<=[.!?])[ \\t]+") | select(is_blank | not)];

  def before_aside:
    sub("(?i)(?:\\b(?:related(?: (?:issues?|work|to))?|relates to|see also|unblocks?|unlocks?|blocks|but not|except|excluding)\\b[ \\t]*:?[ \\t]*(?:[A-Za-z ]{0,20})?(?=[A-Za-z0-9_./-]*#[0-9])|\\brelated[ \\t]*:).*$"; "");

  def blocking_text:
    sentences
    | to_entries[]
    | select(.key == 0 or (.value | says_blocked or test("^" + ref_re)))
    | .value
    | select(denies_blocking | not)
    | before_aside;

  # Lines count until one says there are none or opens a non-blocking list.
  def section_blockers:
    reduce (.[] | select(is_blank | not)) as $l ({on: true, out: []};
      ($l | bare) as $b
      | ($b | (sentences[0] // "")) as $first
      | if ($first | says_none or says_unrelated) then .on = false
        elif ($first | denies_blocking) then (if ($l | is_item) then . else .on = false end)
        elif ($first | says_blocked) or ($l | heading_level) > 0 then .on = true | .out += [$b | blocking_text]
        elif .on then .out += [$b | blocking_text]
        else . end)
    | .out[];

  def blockers:
    [ text | plain_refs | deps_sections[] | section_blockers | refs[] ];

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
