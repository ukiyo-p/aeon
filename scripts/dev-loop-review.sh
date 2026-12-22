#!/usr/bin/env bash
# Verify the review leg of dev-loop from GitHub state, not agent prose.
set -euo pipefail

usage() {
  echo "usage: $0 parse|submit <owner/repo#pr> <40-char-head-sha> <review-body-file> [comments.json] | verify|body|reviewed <owner/repo#pr> <40-char-head-sha>" >&2
  exit 64
}

validate_target() {
  local target="${1:-}"
  [[ "$target" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+#[1-9][0-9]*$ ]] || {
    echo "dev-loop review: target must be owner/repo#pr" >&2
    return 2
  }
}

parse_body() {
  local target="$1" sha="$2" body_file="$3"
  validate_target "$target" || return $?
  [[ "$sha" =~ ^[0-9a-f]{40}$ ]] || {
    echo "dev-loop review: expected sha must be 40 lowercase hex characters" >&2
    return 2
  }
  [ -f "$body_file" ] || {
    echo "dev-loop review: review body file is missing: $body_file" >&2
    return 1
  }

  local marker_count receipts receipt_count receipt critical_count issue_count verdict
  marker_count=$(grep -oF '<!-- aeon-review:' "$body_file" | wc -l | tr -d ' ' || true)
  [ "$marker_count" -eq 1 ] || {
    echo "dev-loop review: expected exactly one review marker, found $marker_count" >&2
    return 1
  }
  receipts=$(grep -E '^<!-- aeon-review:\{.*\} -->$' "$body_file" || true)
  receipt_count=$(printf '%s\n' "$receipts" | sed '/^$/d' | wc -l | tr -d ' ')
  [ "$receipt_count" -eq 1 ] || {
    echo "dev-loop review: expected exactly one review receipt, found $receipt_count" >&2
    return 1
  }

  receipt=${receipts#<!-- aeon-review:}
  receipt=${receipt% -->}
  if ! printf '%s' "$receipt" | jq -e \
    --arg target "$target" --arg sha "$sha" '
      type == "object" and
      keys == ["critical", "issues", "schema", "sha", "target", "verdict"] and
      .schema == 1 and .target == $target and .sha == $sha and
      (.verdict == "approve-ready" or .verdict == "discussion-needed" or .verdict == "blocked") and
      (.critical | type == "number" and floor == . and . >= 0) and
      (.issues | type == "number" and floor == . and . >= 0) and
      (if .verdict == "approve-ready" then .critical == 0 and .issues == 0
       elif .verdict == "discussion-needed" then .critical == 0 and .issues > 0
       else .critical > 0 end)
    ' >/dev/null 2>&1; then
    echo "dev-loop review: malformed or inconsistent review receipt" >&2
    return 1
  fi

  critical_count=$(grep -Ec '^- \[CRITICAL\] ' "$body_file" || true)
  issue_count=$(grep -Ec '^- \[ISSUE\] ' "$body_file" || true)
  if [ "$critical_count" -ne "$(printf '%s' "$receipt" | jq -r '.critical')" ] ||
     [ "$issue_count" -ne "$(printf '%s' "$receipt" | jq -r '.issues')" ]; then
    echo "dev-loop review: receipt counts do not match posted findings" >&2
    return 1
  fi

  verdict=$(printf '%s' "$receipt" | jq -r '.verdict')
  jq -cn --arg target "$target" --arg sha "$sha" --arg verdict "$verdict" \
    --argjson critical "$critical_count" --argjson issues "$issue_count" \
    '{schema:1,target:$target,sha:$sha,verdict:$verdict,critical:$critical,issues:$issues,actionable:($critical > 0 or $issues > 0)}'
}

# The receipt filter the dev-loop gate counts, shared with `reviewed` so the
# gate and pr-review's own dedup can never disagree about what counts.
# shellcheck disable=SC2016 # $actor and $sha are jq variables, bound with --arg
RECEIPTS='[.[] | select(.user.login == $actor and .commit_id == $sha) | .body // empty | select(contains("<!-- aeon-review:"))]'

# A login is alphanumeric with hyphens, and a bot's ends in "[bot]". Anything
# else must not reach the receipt filter: a filter keyed on a login that is not
# a login matches no review, and "no receipt found" is the answer that posts a
# second review over one this account already submitted.
valid_login() { [[ "$1" =~ ^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\[bot\])?$ ]]; }

# The account gh is logged in as, without reading /user. gh reports this on
# stderr; the active account wins when more than one is configured.
auth_status_login() {
  gh auth status 2>&1 | awk '
    /Logged in to .* account / {
      for (i = 1; i <= NF; i++) if ($i == "account") { login = $(i + 1); if (first == "") first = login }
    }
    /Active account: true/ { if (login != "") { print login; active = 1; exit } }
    END { if (active != 1 && first != "") print first }
  '
}

# The login that posts this run's reviews. A PAT (GH_GLOBAL) can read /user.
# The Actions GITHUB_TOKEN cannot (HTTP 403) and reviews as github-actions[bot],
# the same fallback scripts/state_store.sh trusts. A GitHub App installation
# token cannot read /user either, but it does not review as github-actions[bot]:
# it reviews as "<app-slug>[bot]". Guessing there counts nobody's receipts, so
# `reviewed` answers 0 for a commit this account already receipted — pr-review
# re-reviews it — and `verify` cannot find the receipt it was asked to read, so
# the dev-loop gate rejects a review it just submitted. `gh auth status` answers
# the same question without /user and names an App bot correctly; a plain
# Actions token still resolves to github-actions[bot] through it. Any other
# failure is not guessed at: the caller cannot tell whose reviews to count.
review_actor() {
  local login err
  err=$(mktemp)
  if login=$(gh api user --jq .login 2>"$err") && valid_login "$login"; then
    rm -f "$err"
  elif grep -q 'HTTP 403' "$err"; then
    rm -f "$err"
    login=$(auth_status_login || true)
    valid_login "$login" || login='github-actions[bot]'
  else
    rm -f "$err"
    echo "dev-loop review: could not determine review actor" >&2
    return 1
  fi
  echo "dev-loop review: counting receipts as $login" >&2
  printf '%s\n' "$login"
}

# Every review on the PR, all pages merged into one array. The gate and
# `reviewed` both read through here, so neither stops at the first 30.
fetch_reviews() {
  gh api --paginate "repos/$1/pulls/$2/reviews" | jq -s 'add // []'
}

# reviewed: does GitHub already hold a receipt-bearing review from this account
# at this exact commit? Prints the count. exit 0 = yes (do not review again),
# 1 = no, 2 = could not tell (treat as reviewed and skip this run).
receipt_count() {
  local target="$1" sha="$2" repo number actor count
  validate_target "$target" || return 2
  [[ "$sha" =~ ^[0-9a-f]{40}$ ]] || {
    echo "dev-loop review: expected sha must be 40 lowercase hex characters" >&2
    return 2
  }
  repo=${target%#*}
  number=${target##*#}
  actor=$(review_actor) || return 2
  count=$(fetch_reviews "$repo" "$number" 2>/dev/null |
    jq -r --arg actor "$actor" --arg sha "$sha" "$RECEIPTS | length") || {
    echo "dev-loop review: could not read reviews on $target" >&2
    return 2
  }
  echo "$count"
  [ "$count" -ge 1 ]
}

# Submit findings and the marker together, bound to the reviewed revision.
submit_review() {
  local target="$1" sha="$2" body="$3" comments="${4:-/dev/null}"
  local endpoint="repos/${target%#*}/pulls/${target##*#}" head rc
  parse_body "$target" "$sha" "$body" >/dev/null
  head=$(gh api "$endpoint" --jq .head.sha)
  if [ "$head" != "$sha" ]; then
    echo "dev-loop review: head changed, skipping $target" >&2
    return 3
  fi
  if receipt_count "$target" "$sha" >/dev/null; then
    echo "dev-loop review: already reviewed $target at $sha" >&2
    return 3
  else
    rc=$?
    [ "$rc" -eq 1 ] || return "$rc"
  fi
  jq -n --arg sha "$sha" --rawfile body "$body" --slurpfile inline "$comments" '
    {commit_id: $sha, event: "COMMENT", body: $body, comments: ($inline[0] // [])}
  ' | gh api "$endpoint/reviews" --method POST --input - --jq .html_url
}

fetch_verified_body() {
  local target="$1" sha="$2" repo number actor current_sha reviews count
  validate_target "$target" || return $?
  [[ "$sha" =~ ^[0-9a-f]{40}$ ]] || {
    echo "dev-loop review: expected sha must be 40 lowercase hex characters" >&2
    return 2
  }
  repo=${target%#*}
  number=${target##*#}
  actor=$(review_actor) || return 1
  current_sha=$(gh api "repos/$repo/pulls/$number" --jq .head.sha)
  [ "$current_sha" = "$sha" ] || {
    echo "dev-loop review: PR head changed after review dispatch (expected $sha, found ${current_sha:-missing})" >&2
    return 1
  }
  reviews=$(mktemp)
  fetch_reviews "$repo" "$number" > "$reviews"
  count=$(jq -r --arg actor "$actor" --arg sha "$sha" "$RECEIPTS | length" "$reviews")
  [ "$count" -eq 1 ] || {
    echo "dev-loop review: expected exactly one receipt-bearing GitHub review, found $count" >&2
    return 1
  }
  jq -r --arg actor "$actor" --arg sha "$sha" "${RECEIPTS}[0]" "$reviews"
}

case "${1:-}" in
  parse)
    [ "$#" -eq 4 ] || usage
    parse_body "$2" "$3" "$4"
    ;;
  submit)
    [ "$#" -eq 4 ] || [ "$#" -eq 5 ] || usage
    submit_review "${@:2}"
    ;;
  reviewed)
    [ "$#" -eq 3 ] || usage
    receipt_count "$2" "$3"
    ;;
  verify|body)
    [ "$#" -eq 3 ] || usage
    target="$2"
    sha="$3"
    bodies=$(mktemp)
    fetch_verified_body "$target" "$sha" > "$bodies"
    parse_body "$target" "$sha" "$bodies" >/dev/null
    if [ "$1" = body ]; then
      cat "$bodies"
    else
      parse_body "$target" "$sha" "$bodies"
    fi
    ;;
  *) usage ;;
esac
