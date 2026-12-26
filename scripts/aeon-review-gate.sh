#!/usr/bin/env bash
# Deterministic aeon-review receipt gates for pr-rework and auto-merge.
#
# Receipts live on PR reviews as:
#   <!-- aeon-review:{"schema":1,"target":"...","sha":"...","verdict":"..."} -->
# Only receipts whose sha matches the PR's current head count. Older SHAs are
# stale. When several receipts share that head, the latest submitted_at wins,
# so a later approve-ready supersedes an earlier blocked / discussion-needed.
#
# Agent identities this instance authors and reviews as:
#   ukiyo-runner-bot[bot]   REST / App bot login
#   app/ukiyo-runner-bot    gh pr list / GraphQL author.login
#   github-actions[bot]     Actions GITHUB_TOKEN
# External bots (dependabot[bot], renovate[bot], aikido-autofix[bot], ...) stay
# out of pr-rework. Human authors remain reworkable.
#
# The needs-rework label is an operator override: it asks for rework whatever
# the latest receipt says, including approve-ready and no current receipt. It
# does not override the draft or external-bot skips.
set -euo pipefail

REWORK_LABEL='needs-rework'

usage() {
  echo "usage: $0 receipt|auto-merge <owner/repo#pr> <40-char-head-sha> <reviews.json>" >&2
  echo "       $0 rework <owner/repo#pr> <40-char-head-sha> <author-login> <true|false> <reviews.json> [labels-csv]" >&2
  echo "       $0 rework-author <author-login>" >&2
  echo "       $0 auto-merge-pr|rework-pr <owner/repo#pr>" >&2
  exit 64
}

validate_target() {
  local target="${1:-}"
  [[ "$target" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+#[1-9][0-9]*$ ]] || {
    echo "aeon-review gate: target must be owner/repo#pr" >&2
    return 2
  }
}

validate_sha() {
  local sha="${1:-}"
  [[ "$sha" =~ ^[0-9a-f]{40}$ ]] || {
    echo "aeon-review gate: expected sha must be 40 lowercase hex characters" >&2
    return 2
  }
}

# Agent bot logins this instance uses. Humans are not listed here; they are
# reworkable because they are not external bots.
is_agent_identity() {
  case "${1:-}" in
    'ukiyo-runner-bot[bot]'|'app/ukiyo-runner-bot'|'github-actions[bot]')
      return 0
      ;;
  esac
  return 1
}

# External bots are skipped by pr-rework. Agent identities and humans are not.
is_external_bot() {
  local author="${1:-}"
  is_agent_identity "$author" && return 1
  [[ "$author" == *'[bot]'* || "$author" == app/* ]]
}

# Latest trusted receipt at $sha, or empty object. reviews.json is a JSON array.
# Receipts from anyone other than ukiyo-runner-bot[bot], github-actions[bot],
# or aeonframework are ignored so a drive-by comment cannot invent a verdict.
latest_receipt() {
  local target="$1" sha="$2" reviews_file="$3"
  [ -f "$reviews_file" ] || {
    echo "aeon-review gate: reviews file is missing: $reviews_file" >&2
    return 2
  }
  jq -c --arg target "$target" --arg sha "$sha" '
    def trusted:
      . == "ukiyo-runner-bot[bot]" or . == "github-actions[bot]" or . == "aeonframework";
    def receipt_line:
      (.body // "")
      | split("\n")
      | map(select(test("^<!-- aeon-review:\\{.*\\} -->$")))
      | last;
    def parsed:
      receipt_line as $line
      | if $line == null then empty
        else ($line | sub("^<!-- aeon-review:"; "") | sub(" -->$"; "") | fromjson?)
        end;
    [
      to_entries[]
      | .key as $idx
      | .value as $rev
      | select(($rev.user.login // "") | trusted)
      | ($rev | parsed) as $rcpt
      | select($rcpt != null)
      | select($rcpt.schema == 1)
      | select($rcpt.target == $target)
      | select($rcpt.sha == $sha)
      | select(($rev.commit_id // $sha) == $sha)
      | select($rcpt.verdict == "approve-ready"
            or $rcpt.verdict == "blocked"
            or $rcpt.verdict == "discussion-needed")
      | {
          verdict: $rcpt.verdict,
          sha: $rcpt.sha,
          submitted_at: ($rev.submitted_at // ""),
          idx: $idx
        }
    ]
    | sort_by(.submitted_at, .idx)
    | last // {}
  ' "$reviews_file"
}

# Prints MERGE or SKIP:aeon-review:<verdict>. Exit 0 = this gate passes, 1 = skip.
auto_merge_decision() {
  local target="$1" sha="$2" reviews_file="$3" latest verdict
  validate_target "$target" || return $?
  validate_sha "$sha" || return $?
  latest=$(latest_receipt "$target" "$sha" "$reviews_file") || return $?
  verdict=$(printf '%s' "$latest" | jq -r '.verdict // empty')
  case "$verdict" in
    blocked|discussion-needed)
      printf 'SKIP:aeon-review:%s\n' "$verdict"
      return 1
      ;;
    *)
      printf 'MERGE\n'
      return 0
      ;;
  esac
}

# Prints rework:<author-class> or skip:external-bot:<login>.
rework_author_decision() {
  local author="${1:-}"
  if is_external_bot "$author"; then
    printf 'skip:external-bot:%s\n' "$author"
    return 1
  fi
  if is_agent_identity "$author"; then
    printf 'rework:agent-bot\n'
  else
    printf 'rework:human\n'
  fi
  return 0
}

# Prints rework:unresolved, rework:labeled or skip:<reason>. Exit 0 = rework,
# 1 = skip, 2 = error. labels_csv is a comma-separated list of the PR's labels;
# needs-rework overrides an approve-ready or missing receipt.
rework_decision() {
  local target="$1" sha="$2" author="$3" draft="$4" reviews_file="$5" labels_csv="${6:-}"
  local author_out author_rc=0 latest verdict labels
  validate_target "$target" || return $?
  validate_sha "$sha" || return $?
  case "$draft" in
    true|false) ;;
    *)
      echo "aeon-review gate: draft must be true or false" >&2
      return 2
      ;;
  esac

  if [ "$draft" = true ]; then
    printf 'skip:draft\n'
    return 1
  fi

  author_out=$(rework_author_decision "$author") || author_rc=$?
  if [ "$author_rc" -eq 1 ]; then
    printf '%s\n' "$author_out"
    return 1
  fi

  latest=$(latest_receipt "$target" "$sha" "$reviews_file") || return $?
  verdict=$(printf '%s' "$latest" | jq -r '.verdict // empty')
  case "$verdict" in
    blocked|discussion-needed)
      printf 'rework:unresolved\n'
      return 0
      ;;
  esac

  labels=",$(printf '%s' "$labels_csv" | tr '[:upper:]' '[:lower:]'),"
  case "$labels" in
    *,"$REWORK_LABEL",*)
      printf 'rework:labeled\n'
      return 0
      ;;
  esac

  case "$verdict" in
    approve-ready)
      printf 'skip:approve-ready\n'
      return 1
      ;;
    *)
      printf 'skip:no-current-receipt\n'
      return 1
      ;;
  esac
}

fetch_reviews() {
  gh api --paginate "repos/$1/pulls/$2/reviews" | jq -s 'add // []'
}

# Live GitHub lookups. Exit 2 when the PR or its reviews cannot be read.
load_pr() {
  local target="$1" repo number
  validate_target "$target" || return $?
  repo=${target%#*}
  number=${target##*#}
  PR_JSON=$(gh api "repos/$repo/pulls/$number") || {
    echo "aeon-review gate: could not read $target" >&2
    return 2
  }
  HEAD_SHA=$(printf '%s' "$PR_JSON" | jq -r '.head.sha // empty')
  AUTHOR=$(printf '%s' "$PR_JSON" | jq -r '.user.login // empty')
  DRAFT=$(printf '%s' "$PR_JSON" | jq -r '.draft // false')
  LABELS=$(printf '%s' "$PR_JSON" | jq -r '[.labels[]?.name] | join(",")')
  validate_sha "$HEAD_SHA" || return 2
  REVIEWS_FILE=$(mktemp)
  if ! fetch_reviews "$repo" "$number" > "$REVIEWS_FILE"; then
    echo "aeon-review gate: could not read reviews on $target" >&2
    rm -f "$REVIEWS_FILE"
    return 2
  fi
}

cleanup_live() {
  if [ -n "${REVIEWS_FILE:-}" ]; then
    rm -f "$REVIEWS_FILE"
  fi
  return 0
}

case "${1:-}" in
  receipt)
    [ "$#" -eq 4 ] || usage
    validate_target "$2" || exit $?
    validate_sha "$3" || exit $?
    latest_receipt "$2" "$3" "$4"
    ;;
  auto-merge)
    [ "$#" -eq 4 ] || usage
    auto_merge_decision "$2" "$3" "$4"
    ;;
  rework)
    [ "$#" -eq 6 ] || [ "$#" -eq 7 ] || usage
    rework_decision "$2" "$3" "$4" "$5" "$6" "${7:-}"
    ;;
  rework-author)
    [ "$#" -eq 2 ] || usage
    rework_author_decision "$2"
    ;;
  auto-merge-pr)
    [ "$#" -eq 2 ] || usage
    trap cleanup_live EXIT
    load_pr "$2" || exit $?
    auto_merge_decision "$2" "$HEAD_SHA" "$REVIEWS_FILE"
    ;;
  rework-pr)
    [ "$#" -eq 2 ] || usage
    trap cleanup_live EXIT
    load_pr "$2" || exit $?
    rework_decision "$2" "$HEAD_SHA" "$AUTHOR" "$DRAFT" "$REVIEWS_FILE" "$LABELS"
    ;;
  *) usage ;;
esac
