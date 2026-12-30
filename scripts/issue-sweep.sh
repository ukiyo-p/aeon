#!/usr/bin/env bash
# Turn concrete MEMORY.md priorities and repo-actions items into GitHub issues.
#
#   issue-sweep.sh plan <root> <owner/repo>
#     Print a JSON array of items that are not already an open or closed issue
#     on that repo. Exit 1 when nothing is new. Exit 2 when the input is bad
#     or GitHub could not be read in full.
#
#   issue-sweep.sh file <root> <owner/repo> <plan-json>
#     File each planned item. Labels (ai-build and effort:*) must already
#     exist. Prints one "created <url>" line per issue. Exit 2 when a create
#     fails; items already printed were created and must not be retried.
#
# An item is concrete only when its text names a change: a path, a script, a
# symbol, or a fix/add/implement verb. A status line is not an item. A line
# that says an operator must decide is not an item. Matching is by meaning of
# the normalized title words, against open and closed issues, so a second run
# files nothing.
set -euo pipefail

usage() {
  echo "usage: $0 plan <root> <owner/repo> | file <root> <owner/repo> <plan-json>" >&2
  exit 2
}

valid_repo() { [[ "$1" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]]; }

cmd=${1:-}
case "$cmd" in
plan)
  [ $# -eq 3 ] || usage
  root=$2 repo=$3
  [ -d "$root" ] || usage
  valid_repo "$repo" || usage
  ;;
file)
  [ $# -eq 4 ] || usage
  root=$2 repo=$3 plan=$4
  [ -d "$root" ] || usage
  valid_repo "$repo" || usage
  [ -f "$plan" ] || usage
  ;;
*) usage ;;
esac

# Any GH_FORCE_TTY value, including 0, or CLICOLOR_FORCE can color gh output
# and break parsers that expect plain text or JSON.
gh_plain() {
  env -u GH_FORCE_TTY -u CLICOLOR_FORCE NO_COLOR=1 gh "$@"
}

# Percent-encode a label so "effort:S" is a legal Labels API path.
label_code() {
  encoded=$(printf '%s' "$1" | jq -sRr @uri)
  code=$(gh_plain api -i "repos/$repo/labels/$encoded" 2>/dev/null \
    | awk 'NR==1{sub(/\r$/, ""); print $2; exit}' || true)
  case "$code" in
  200) return 0 ;;
  *) echo "label $1 is missing on $repo" >&2; return 2 ;;
  esac
}

if [ "$cmd" = file ]; then
  label_code "ai-build" || exit 2
  efforts=$(jq -r '.[].effort' "$plan")
  for effort in $efforts; do
    case "$effort" in
    S|M|L|XL|XXL) ;;
    *) echo "plan has an effort outside S|M|L|XL|XXL" >&2; exit 2 ;;
    esac
    label_code "effort:$effort" || exit 2
  done
  count=$(jq -r 'length' "$plan")
  i=0
  while [ "$i" -lt "$count" ]; do
    title=$(jq -r --argjson i "$i" '.[$i].title' "$plan")
    body=$(jq -r --argjson i "$i" '.[$i].body' "$plan")
    effort=$(jq -r --argjson i "$i" '.[$i].effort' "$plan")
    if ! url=$(gh_plain issue create -R "$repo" \
      --title "$title" \
      --body "$body" \
      --label ai-build \
      --label "effort:$effort"); then
      echo "could not create issue $((i + 1)) on $repo" >&2
      exit 2
    fi
    echo "created $url"
    i=$((i + 1))
  done
  exit 0
fi

if ! issues=$(gh_plain issue list -R "$repo" --state all --limit 200 \
  --json number,title,state 2>/dev/null); then
  echo "could not list issues on $repo" >&2
  exit 2
fi
if ! printf '%s' "$issues" | jq -e 'if type == "array" then length < 200 else false end' >/dev/null; then
  echo "could not read the issues on $repo in full" >&2
  exit 2
fi

articles=$root/output/articles
memory=$root/memory/MEMORY.md
[ -d "$articles" ] || articles=""
[ -f "$memory" ] || memory=""

plan_json=$(
  ROOT="$root" ARTICLES="$articles" MEMORY="$memory" ISSUES="$issues" REPO="$repo" \
    node <<'NODE'
const fs = require("fs");

const repo = process.env.REPO;
const issues = JSON.parse(process.env.ISSUES);
const stop = new Set(
  "a an the and or to of for in on with from by that this is are be as at it its into over when while than then also just only".split(" ")
);

function norm(s) {
  return String(s || "")
    .toLowerCase()
    .replace(/`/g, "")
    .replace(/[^a-z0-9]+/g, " ")
    .trim();
}

function words(s) {
  const out = [];
  for (const w of norm(s).split(" ")) {
    if (w.length < 3 || stop.has(w)) continue;
    if (!out.includes(w)) out.push(w);
  }
  return out;
}

function covers(title) {
  const mine = words(title);
  if (mine.length < 2) return false;
  for (const issue of issues) {
    const theirs = new Set(words(issue.title));
    let hit = 0;
    for (const w of mine) if (theirs.has(w)) hit++;
    // Two shared words is enough. A repeated run must not file a near-copy,
    // and an uncertain overlap is left out rather than filed twice.
    if (hit >= 2) return true;
  }
  return false;
}

function effortOf(text) {
  const m = String(text).match(/\b(XXL|XL|S|M|L)\b/);
  if (!m) return "S";
  if (m[1] === "S" || m[1] === "M") return m[1];
  return "M";
}

function concrete(text) {
  const t = String(text);
  if (/\b(operator|human) (must |should )?(decide|choose|approve)\b/i.test(t)) return false;
  if (/\b(status|note|observation) only\b/i.test(t)) return false;
  if (/(\/|\.md\b|\.sh\b|\.py\b|\.ts\b|\.yml\b|`[^`]{2,}`)/.test(t)) return true;
  return /\b(fix|add|implement|create|file|restore|export|validate|clamp|parse|dedupe|label)\b/i.test(t);
}

function clean(text) {
  return String(text).replace(/\s+/g, " ").trim();
}

const ISSUE_URL = String.raw`https?://(?:www\.)?github\.com/([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)/(?:issues|pull)/(\d+)(?![\w/#?])`;
const REF = String.raw`(?:[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)?#\d+`;
const REF_LIST = String.raw`${REF}(?:(?:\s*,\s*(?:and\s+)?|\s+and\s+|\s*[&/]\s*|\s+)${REF})*`;

function shortRef(target, n) {
  return !target || target.toLowerCase() === repo.toLowerCase() ? "#" + n : target + "#" + n;
}

function refsIn(text) {
  const re = /(?:^|[^\w/.&#-])(?:([A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+))?#(\d+)\b/g;
  return [...text.replace(/(#\d+)\//g, "$1 ").matchAll(re)].map((m) => shortRef(m[1], m[2]));
}

// GitHub links #N by itself, so a URL for the same issue is dropped.
function shortRefs(text) {
  return text
    .replace(new RegExp(String.raw`\[([^\]]*)\]\(${ISSUE_URL}\)`, "g"), (_, label, r, n) => {
      const ref = shortRef(r, n);
      return !label || new RegExp(`^${REF}$`).test(label) ? ref : `${label} (${ref})`;
    })
    .replace(new RegExp(String.raw`<(${ISSUE_URL})>`, "g"), "$1")
    .replace(new RegExp(ISSUE_URL, "g"), (_, r, n) => shortRef(r, n))
    .replace(new RegExp(String.raw`(${REF})\s*(?:[-–—:]\s*)?(?:\((${REF})\)|(${REF}))`, "g"), (all, first, wrapped, next) =>
      refsIn(first)[0] === refsIn(wrapped || next)[0] ? first : all);
}

// "blocked by #N" names a blocker; every other ref in the item is related.
// A bare #N in MEMORY.md may belong to any repo, so it is not listed there.
function splitRefs(source, text) {
  const blockers = new Set();
  const re = new RegExp(String.raw`(?<!\bnot\s)\b(?:blocked\s+by|depends\s+on|dependent\s+on)[:\s]+(${REF_LIST})`, "gi");
  for (const m of text.matchAll(re)) for (const ref of refsIn(m[1])) blockers.add(ref);
  const shared = source.startsWith("memory/");
  const related = new Set(refsIn(text).filter((ref) => !blockers.has(ref) && !(shared && ref.startsWith("#"))));
  return { blockers: [...blockers], related: [...related] };
}

function refSection(refs) {
  return refs.length ? refs.map((ref) => "- " + ref) : ["None."];
}

const items = [];

function add(source, text) {
  const title = clean(text);
  if (title.length < 12 || title.length > 240) return;
  if (!concrete(title)) return;
  if (covers(title)) return;
  if (items.some((it) => words(it.title).join(" ") === words(title).join(" "))) return;
  const effort = effortOf(title);
  const change = shortRefs(title);
  const { blockers, related } = splitRefs(source, change);
  const body = [
    "Source: " + source,
    "",
    "Priority: P2",
    "Effort: " + effort,
    "",
    "## What to change",
    "",
    change,
    "",
    "## Acceptance criteria",
    "",
    "- [ ] The change named above is implemented and covered by the repo's existing tests.",
    "- [ ] A repeated sweep does not file a second issue for the same change.",
    "",
    "## Dependencies",
    "",
    ...refSection(blockers),
    "",
    "## Related",
    "",
    ...refSection(related),
    "",
    "Filed by scripts/issue-sweep.sh from " + source + " for " + repo + ".",
  ].join("\n");
  items.push({ title: title.slice(0, 120), effort, source, body });
}

const articles = process.env.ARTICLES;
if (articles) {
  const names = fs.readdirSync(articles)
    .filter((n) => /^repo-actions-.*\.md$/.test(n))
    .sort();
  if (names.length) {
    const file = names[names.length - 1];
    const text = fs.readFileSync(articles + "/" + file, "utf8");
    let section = "";
    for (const line of text.split(/\r?\n/)) {
      const heading = /^(#{1,3}) +(.+)$/.exec(line);
      if (heading) {
        section = heading[2].trim();
        continue;
      }
      const bullet = /^[-*] +(.+)$/.exec(line);
      if (!bullet) continue;
      const scoped = section.toLowerCase().includes(repo.toLowerCase())
        || bullet[1].toLowerCase().includes(repo.toLowerCase());
      if (!scoped) continue;
      add("output/articles/" + file, bullet[1]);
    }
  }
}

const memory = process.env.MEMORY;
if (memory && fs.existsSync(memory)) {
  const text = fs.readFileSync(memory, "utf8");
  const start = text.search(/^## Next Priorities\s*$/m);
  if (start >= 0) {
    const rest = text.slice(start).split(/^## /m)[1] || "";
    for (const line of rest.split(/\r?\n/)) {
      const bullet = /^[-*] +(.+)$/.exec(line);
      if (!bullet) continue;
      if (!bullet[1].toLowerCase().includes(repo.toLowerCase())
        && !bullet[1].includes(repo.split("/")[1])) continue;
      add("memory/MEMORY.md#Next Priorities", bullet[1]);
    }
  }
}

process.stdout.write(JSON.stringify(items));
NODE
) || {
  echo "could not plan items for $repo" >&2
  exit 2
}

printf '%s\n' "$plan_json"
[ "$plan_json" != "[]" ] || exit 1
