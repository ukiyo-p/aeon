#!/usr/bin/env bash
# rewrite-aeon-model-markers.sh <requested-model> <effective-model>
#
# A run on `auto` or `default` stamps that placeholder into the
# <!-- aeon-model:... --> receipt of every PR it opens. After the run, replace
# it with the model that actually ran.
#
# Only PRs this account created since the workflow run started are touched.
# Candidate repos: $GITHUB_REPOSITORY, memory/watched-repos.md, and any repo
# referenced as a PR in the skill's result, queued notifications or today's log.
#
# Self-contained so the workflow can run the pristine GITHUB_SHA copy.
# Always exits 0; problems are logged.
set -uo pipefail

log() { echo "::$1::aeon-model markers: $2"; }

REQUESTED="${1:-}"
EFFECTIVE="${2:-}"
case "$REQUESTED" in
  auto|default) ;;
  *) exit 0 ;;
esac
case "$EFFECTIVE" in
  ""|auto|default|unknown|*-default)
    log notice "no concrete effective model ('$EFFECTIVE'); leaving '$REQUESTED' markers"
    exit 0 ;;
esac
if ! [[ "$EFFECTIVE" =~ ^[A-Za-z0-9][A-Za-z0-9._:/@+-]{0,99}$ ]]; then
  log warning "refusing invalid effective model"
  exit 0
fi

SKILL="${SKILL_NAME:-}"
[[ "$SKILL" =~ ^[A-Za-z0-9_.-]+$ ]] || exit 0
skill_md="skills/$SKILL/SKILL.md"
if [ -n "${GITHUB_SHA:-}" ]; then
  skill_text=$(git show "$GITHUB_SHA:$skill_md" 2>/dev/null) || skill_text=""
else
  skill_text=$(cat "$skill_md" 2>/dev/null) || skill_text=""
fi
# shellcheck disable=SC2016  # the literal receipt template in SKILL.md
grep -qF '<!-- aeon-model:$AEON_MODEL -->' <<<"$skill_text" || exit 0

valid_repo() { [[ "$1" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]]; }
valid_login() { [[ "${1:-}" =~ ^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\[bot\])?$ ]]; }

actor=$(gh api user --jq .login 2>/dev/null) || actor=""
if ! valid_login "$actor"; then
  actor=$(gh auth status 2>&1 | awk '
    /Logged in to .* account / {
      for (i = 1; i <= NF; i++) if ($i == "account") { login = $(i + 1); if (first == "") first = login }
    }
    /Active account: true/ { if (login != "") { print login; active = 1; exit } }
    END { if (active != 1 && first != "") print first }')
fi
valid_login "$actor" || actor="github-actions[bot]"

since="${AEON_MARKER_SINCE:-}"
if [ -z "$since" ] && [ -n "${GITHUB_REPOSITORY:-}" ] && [ -n "${GITHUB_RUN_ID:-}" ]; then
  since=$(GH_TOKEN="${RUN_READ_TOKEN:-${GH_TOKEN:-}}" gh api "repos/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID" \
    --jq '.run_started_at // .created_at' 2>/dev/null) || since=""
fi
if ! [[ "$since" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z$ ]]; then
  log warning "could not determine when this run started; leaving '$REQUESTED' markers"
  exit 0
fi

PENDING="${DIELCLOUD_PENDING_DIR:-${AEON_PENDING_DIR:-${RUNNER_TEMP:-/tmp}/diel-cloud-pending}}"
RESULT="${AEON_MARKER_RESULT:-/tmp/skill-result.txt}"

candidate_repos() {
  printf '%s\n' "${GITHUB_REPOSITORY:-}"
  if [ -f memory/watched-repos.md ]; then
    awk '/^## /{exit} {sub(/^[ \t]*[-*]?[ \t]*/, ""); sub(/[ \t\r]+$/, ""); print}' memory/watched-repos.md
  fi
  {
    cat "$RESULT" 2>/dev/null
    cat "$PENDING/.pending-$SKILL.md" 2>/dev/null
    for q in "$PENDING"/notify-queue/*.json; do
      [ -f "$q" ] && jq -r '.body, .link' "$q" 2>/dev/null
    done
    cat "memory/logs/$(date -u +%Y-%m-%d).md" 2>/dev/null
  } | grep -oE 'github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/pull/[0-9]+|[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+#[0-9]+' \
    | sed -E 's,^github\.com/,,; s,(/pull/|#)[0-9]+$,,'
}

REPOS=$(candidate_repos | sort -u)
WORK=$(mktemp -d) || { log warning "no scratch dir"; exit 0; }
trap 'rm -rf "$WORK"' EXIT

rewritten=0
while IFS= read -r repo; do
  valid_repo "$repo" || continue
  if ! prs=$(gh api "repos/$repo/pulls?state=all&sort=created&direction=desc&per_page=50" 2>/dev/null); then
    log warning "could not list PRs on $repo"
    continue
  fi
  jq -c --arg actor "$actor" --arg since "$since" --arg from "$REQUESTED" --arg to "$EFFECTIVE" '
    def markers: [match("<!--\\s*aeon-model:([^>]*)-->"; "g")];
    (if type == "array" then . else [] end)[]
    | select(.user.login == $actor and (.created_at // "") >= $since)
    | (.body // "") as $body
    | ($body | markers | last) as $m
    | select($m != null and ($m.captures[0].string | gsub("^\\s+|\\s+$"; "")) == $from)
    | {number, body: ($body[:$m.offset] + "<!-- aeon-model:\($to) -->" + $body[$m.offset + $m.length:])}' \
    <<<"$prs" > "$WORK/todo" 2>/dev/null || { log warning "could not parse PRs on $repo"; continue; }

  while IFS= read -r pr; do
    num=$(jq -r .number <<<"$pr")
    jq -c '{body}' <<<"$pr" > "$WORK/patch"
    if gh api -X PATCH "repos/$repo/pulls/$num" --input "$WORK/patch" >/dev/null 2>&1; then
      log notice "$repo#$num now records $EFFECTIVE"
      rewritten=$((rewritten + 1))
    else
      log warning "could not update $repo#$num"
    fi
  done < "$WORK/todo"
done <<<"$REPOS"

log notice "rewrote $rewritten PR marker(s) from $REQUESTED to $EFFECTIVE"
exit 0
