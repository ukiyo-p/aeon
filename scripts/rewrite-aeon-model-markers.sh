#!/usr/bin/env bash
# rewrite-aeon-model-markers.sh — post-run safety net for <!-- aeon-model:... -->.
#
# Skills stamp <!-- aeon-model:$AEON_MODEL --> while they run. When the config
# asked for a sentinel (`auto` / `default` on grok = omit --model), the agent
# may still write that literal into a PR body before the harness reports what
# actually ran. After effective-model.sh names the concrete id, this script
# rewrites any leftover sentinel markers on PRs this run opened.
#
# Usage:
#   rewrite-aeon-model-markers.sh <effective-model> [placeholder ...]
#     placeholders default to: auto default
#
# Discovery (union):
#   1. github.com/<owner>/<repo>/pull/<N> URLs in /tmp/skill-result.txt,
#      $DIELCLOUD_PENDING_DIR/.pending-$SKILL_NAME.md, and
#      output/.chains/$SKILL_NAME.md when those files exist.
#   2. Open PRs by this account on $GITHUB_REPOSITORY (and every owner/repo
#      discovered above) whose body still carries a placeholder marker.
#
# Always exits 0. Failures log ::warning:: and skip that PR — never fail the
# skill run. Cross-repo PRs (feature opening ukiyo from aeon) are supported
# when their URL appears in the skill output or pending/chain artifact.
set -uo pipefail

# Actor helpers inlined (same as scripts/lib/actor.sh) so this file stays
# runnable via `bash <(git show "$GITHUB_SHA:scripts/rewrite-aeon-model-markers.sh")`
# the way effective-model.sh is — no sibling imports.
valid_login() { [[ "${1:-}" =~ ^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\[bot\])?$ ]]; }
auth_status_login() {
  gh auth status 2>&1 | awk '
    /Logged in to .* account / {
      for (i = 1; i <= NF; i++) if ($i == "account") { login = $(i + 1); if (first == "") first = login }
    }
    /Active account: true/ { if (login != "") { print login; active = 1; exit } }
    END { if (active != 1 && first != "") print first }
  '
}

EFFECTIVE="${1:-}"
shift || true
if [ -z "$EFFECTIVE" ]; then
  echo "::warning::rewrite-aeon-model-markers: no effective model; skipping" >&2
  exit 0
fi
# Refuse to write a sentinel or junk into markers.
case "$EFFECTIVE" in
  auto|default|unknown|"")
    echo "::notice::rewrite-aeon-model-markers: effective model '$EFFECTIVE' is not a concrete id; skipping" >&2
    exit 0 ;;
esac
if ! [[ "$EFFECTIVE" =~ ^[A-Za-z0-9][A-Za-z0-9._:/@+-]{0,99}$ ]]; then
  echo "::warning::rewrite-aeon-model-markers: refusing invalid effective model '$EFFECTIVE'" >&2
  exit 0
fi

PLACEHOLDERS=("$@")
if [ "${#PLACEHOLDERS[@]}" -eq 0 ]; then
  PLACEHOLDERS=(auto default)
fi

# Build an alternation for grep/sed of placeholder ids.
ph_re=""
for p in "${PLACEHOLDERS[@]}"; do
  [ -n "$p" ] || continue
  case "$p" in
    auto|default) ;;
    *)
      # Only known sentinels — never rewrite a concrete id away.
      continue ;;
  esac
  if [ -z "$ph_re" ]; then ph_re="$p"; else ph_re="$ph_re|$p"; fi
done
if [ -z "$ph_re" ]; then
  echo "::notice::rewrite-aeon-model-markers: no sentinel placeholders; skipping" >&2
  exit 0
fi

actor=$(gh api user --jq .login 2>/dev/null) || actor=""
valid_login "$actor" || actor=$(auth_status_login || true)
valid_login "$actor" || actor="github-actions[bot]"

# Collect candidate owner/repo#N pairs.
declare -A SEEN=()
add_pr() {
  local repo="$1" num="$2" key
  [[ "$repo" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || return 0
  [[ "$num" =~ ^[1-9][0-9]*$ ]] || return 0
  key="$repo#$num"
  SEEN["$key"]=1
}

scan_text() {
  local file="$1" line repo num
  [ -f "$file" ] || return 0
  while IFS= read -r line; do
    # https://github.com/owner/repo/pull/N
    if [[ "$line" =~ github\.com/([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)/pull/([0-9]+) ]]; then
      add_pr "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}"
    fi
    # owner/repo#N
    if [[ "$line" =~ (^|[^A-Za-z0-9_.-])([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)#([1-9][0-9]*)([^0-9]|$) ]]; then
      add_pr "${BASH_REMATCH[2]}" "${BASH_REMATCH[3]}"
    fi
  done < "$file"
}

scan_text /tmp/skill-result.txt
if [ -n "${SKILL_NAME:-}" ]; then
  scan_text "output/.chains/${SKILL_NAME}.md"
  if [ -n "${DIELCLOUD_PENDING_DIR:-}" ]; then
    scan_text "${DIELCLOUD_PENDING_DIR}/.pending-${SKILL_NAME}.md"
  fi
fi

# Repos to list open PRs from: GITHUB_REPOSITORY + every repo already discovered.
declare -A REPOS=()
[ -n "${GITHUB_REPOSITORY:-}" ] && REPOS["$GITHUB_REPOSITORY"]=1
for key in "${!SEEN[@]}"; do
  REPOS["${key%%#*}"]=1
done

for repo in "${!REPOS[@]}"; do
  if ! prs=$(gh pr list -R "$repo" --state open --author "$actor" --limit 50 \
        --json number,body,url 2>/dev/null); then
    echo "::warning::rewrite-aeon-model-markers: could not list open PRs on $repo (as $actor)" >&2
    continue
  fi
  while IFS= read -r num; do
    [ -n "$num" ] || continue
    add_pr "$repo" "$num"
  done < <(printf '%s' "$prs" | jq -r --arg re "$ph_re" '
    .[] | select((.body // "") | test("<!--[[:space:]]*aeon-model:[[:space:]]*(" + $re + ")[[:space:]]*-->"))
    | .number')
done

if [ "${#SEEN[@]}" -eq 0 ]; then
  echo "::notice::rewrite-aeon-model-markers: no candidate PRs" >&2
  exit 0
fi

rewrite_one() {
  local repo="$1" num="$2" body new marker_re
  if ! body=$(gh api "repos/$repo/pulls/$num" --jq .body 2>/dev/null); then
    echo "::warning::rewrite-aeon-model-markers: could not read $repo#$num" >&2
    return 0
  fi
  # Only rewrite when a sentinel marker is still present.
  marker_re="<!--[[:space:]]*aeon-model:[[:space:]]*($ph_re)[[:space:]]*-->"
  if ! printf '%s' "$body" | grep -qE "$marker_re"; then
    return 0
  fi
  # Replace every sentinel aeon-model marker with the effective id. Preserve
  # surrounding whitespace shape of the HTML comment.
  new=$(printf '%s' "$body" | sed -E "s/<!--[[:space:]]*aeon-model:[[:space:]]*($ph_re)[[:space:]]*-->/<!-- aeon-model:$EFFECTIVE -->/g")
  if [ "$new" = "$body" ]; then
    return 0
  fi
  if gh api -X PATCH "repos/$repo/pulls/$num" -f body="$new" >/dev/null 2>&1; then
    echo "::notice::rewrite-aeon-model-markers: $repo#$num → aeon-model:$EFFECTIVE" >&2
  else
    echo "::warning::rewrite-aeon-model-markers: failed to patch $repo#$num" >&2
  fi
}

for key in "${!SEEN[@]}"; do
  rewrite_one "${key%%#*}" "${key##*#}"
done
exit 0
