#!/usr/bin/env bash
# Verify the review leg of dev-loop from GitHub state, not agent prose.
#
# Findings are inline comments starting `[CRITICAL]` or `[ISSUE]`; one with no
# diff line to sit on is a `- [TAG] ...` line in the body instead. The review is
# posted with the native state that matches them: APPROVE, REQUEST_CHANGES or
# COMMENT. GitHub refuses the first two on the account's own PR; the review is
# then posted as COMMENT, and a blocked one also gets `need:rework`. The
# review's commit_id records the head; a pr-review:model label records the model.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib/actor.sh
source "$HERE/lib/actor.sh"
# shellcheck source=scripts/handover.sh
source "$HERE/handover.sh"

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

validate_head_sha() {
  local sha="${1:-}"
  [[ "$sha" =~ ^[0-9a-f]{40}$ ]] || {
    echo "dev-loop review: expected sha must be 40 lowercase hex characters" >&2
    return 2
  }
}

# The verdict is a function of the findings, so a run cannot post findings and
# claim a different verdict. A `**Verdict**:` line is still allowed - it is what
# a human reads first - but it has to agree with the counts.
parse_body() {
  local target="$1" sha="$2" body_file="$3"
  validate_target "$target" || return $?
  validate_head_sha "$sha" || return $?
  [ -f "$body_file" ] || {
    echo "dev-loop review: review body file is missing: $body_file" >&2
    return 1
  }

  local critical issue claimed derived
  critical=$(grep -Ec '^- \[CRITICAL\] ' "$body_file" || true)
  issue=$(grep -Ec '^- \[ISSUE\] ' "$body_file" || true)
  if [ "$critical" -gt 0 ]; then
    derived='blocked'
  elif [ "$issue" -gt 0 ]; then
    derived='discussion-needed'
  else
    derived='approve-ready'
  fi

  # The verdict line is prose a human reads first, so compare only the verdict
  # token: "approve-ready - no blockers." claims approve-ready.
  claimed=$(grep -m1 -E '^\*\*Verdict\*\*:' "$body_file" |
    sed -E 's/^\*\*Verdict\*\*:[[:space:]]*//; s/[[:space:]].*$//; s/^[*`]+//; s/[*`.,:]+$//' |
    tr '[:upper:]' '[:lower:]' || true)
  if [ -n "$claimed" ] && [ "$claimed" != "$derived" ]; then
    echo "dev-loop review: verdict line '$claimed' contradicts $critical critical / $issue issue findings" >&2
    return 1
  fi

  jq -cn --arg target "$target" --arg sha "$sha" --arg verdict "$derived" \
    --argjson critical "$critical" --argjson issues "$issue" \
    '{target:$target,sha:$sha,verdict:$verdict,critical:$critical,issues:$issues,actionable:($critical > 0 or $issues > 0)}'
}

# The verdict counts the findings in the body and in the comments to be posted.
parse_review() { # target sha body-file comments-file
  local all rc=0
  [ -f "$3" ] || { parse_body "$1" "$2" "$3"; return; }
  all=$(mktemp)
  { cat "$3"; echo; jq '. // []' "$4" | inline_findings; } > "$all" || {
    echo "dev-loop review: could not read the inline comments: $4" >&2
    rm -f "$all"
    return 1
  }
  parse_body "$1" "$2" "$all" || rc=$?
  rm -f "$all"
  return "$rc"
}

# valid_login and auth_status_login are in scripts/lib/actor.sh.

# The login that posts this run's reviews. A PAT (GH_GLOBAL) can read /user.
# The Actions GITHUB_TOKEN cannot (HTTP 403) and reviews as github-actions[bot],
# the same fallback scripts/state_store.sh trusts. A GitHub App installation
# token cannot read /user either, but it does not review as github-actions[bot]:
# it reviews as "<app-slug>[bot]". Guessing there counts nobody's reviews, so
# `reviewed` answers 0 for a commit this account already reviewed - pr-review
# re-reviews it - and `verify` cannot find the review it was asked to read, so
# the dev-loop gate rejects a review it just submitted. `gh auth status` answers
# the same question without /user and names an App bot correctly; a plain
# Actions token still resolves to github-actions[bot] through it. Any other
# failure is not guessed at: the caller cannot tell whose reviews to count.
review_actor() {
  local login err
  if [ -n "${AEON_REVIEWER_TOKEN:-}" ]; then
    login="${AEON_REVIEWER_SLUG:-}[bot]"
    valid_login "$login" || {
      echo "dev-loop review: reviewer token without a usable AEON_REVIEWER_SLUG" >&2
      return 1
    }
    echo "dev-loop review: counting reviews as $login" >&2
    printf '%s\n' "$login"
    return 0
  fi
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
  echo "dev-loop review: counting reviews as $login" >&2
  printf '%s\n' "$login"
}

# Every review on the PR, all pages merged into one array. The gate and
# `reviewed` both read through here, so neither stops at the first 30.
fetch_reviews() {
  gh api --paginate "repos/$1/pulls/$2/reviews" | jq -s 'add // []'
}

# shellcheck disable=SC2016 # $actor and $sha are jq variables, bound with --arg
REVIEWS_AT_HEAD='[.[] | select(.user.login == $actor and .commit_id == $sha)]'

# reviewed: has the current head already been decided, by anyone? Prints the
# count of reviews this account posted at that head, for the log line.
# exit 0 = decided (do not review again), 1 = not decided, 2 = could not tell.
reviewed() {
  local target="$1" sha="$2" repo number all done_already count actor
  validate_target "$target" || return 2
  validate_head_sha "$sha" || return 2
  repo=${target%#*}
  number=${target##*#}
  all=$(fetch_reviews "$repo" "$number") || return 2
  done_already=$(head_reviewed "$target" "$sha" "$all") || return 2
  if [ "$done_already" != true ]; then
    echo 0
    return 1
  fi
  actor=$(review_actor) || return 2
  count=$(printf '%s' "$all" |
    jq -r --arg actor "$actor" --arg sha "$sha" "$REVIEWS_AT_HEAD | length") || count=0
  echo "${count:-0}"
  return 0
}

# With AEON_REVIEWER_TOKEN the review is posted by the review-only app.
post_review() { # endpoint sha body-file comments-file event
  GH_TOKEN="${AEON_REVIEWER_TOKEN:-${GH_TOKEN:-}}" post_review_as_current "$@"
}

post_review_as_current() {
  jq -n --arg sha "$2" --arg event "$5" --rawfile body "$3" --slurpfile inline "$4" '
    {commit_id: $sha, event: $event, body: $body, comments: ($inline[0] // [])}
  ' | gh api "$1/reviews" --method POST --input - --jq .html_url
}

# Submit the findings as a native review, then record what ran.
submit_review() {
  local target="$1" sha="$2" body="$3" comments="${4:-/dev/null}"
  local endpoint="repos/${target%#*}/pulls/${target##*#}" head decision verdict event out rc
  [ -f "$body" ] || {
    echo "dev-loop review: review body file is missing: $body" >&2
    return 1
  }
  decision=$(parse_review "$target" "$sha" "$body" "$comments") || return $?
  head=$(gh api "$endpoint" --jq .head.sha) || {
    echo "dev-loop review: could not read head of $target" >&2
    return 2
  }
  if [ "$head" != "$sha" ]; then
    echo "dev-loop review: head changed, skipping $target" >&2
    return 3
  fi
  if reviewed "$target" "$sha" >/dev/null; then
    echo "dev-loop review: already decided at $target $sha" >&2
    return 3
  else
    rc=$?
    [ "$rc" -eq 1 ] || return "$rc"
  fi
  verdict=$(printf '%s' "$decision" | jq -r '.verdict')
  case "$verdict" in
    approve-ready) event=APPROVE ;;
    blocked) event=REQUEST_CHANGES ;;
    *) event=COMMENT ;;
  esac
  out=$(mktemp)
  # The reviewer app may not be installed on this repository. Only that refusal
  # falls back to the run's own account.
  if [ -n "${AEON_REVIEWER_TOKEN:-}" ]; then
    if post_review "$endpoint" "$sha" "$body" "$comments" "$event" >"$out" 2>&1; then
      finish_review "$target" "$sha" "$verdict" "$out"
      return
    fi
    if ! grep -qE 'HTTP 40[34]' "$out"; then
      cat "$out" >&2
      rm -f "$out"
      return 2
    fi
    echo "dev-loop review: the reviewer app cannot post on $target; using the run's account" >&2
    unset AEON_REVIEWER_TOKEN
  fi
  if ! post_review "$endpoint" "$sha" "$body" "$comments" "$event" >"$out" 2>&1; then
    # Only the self-review / Actions-token refusal is downgraded; any other
    # failure stays a failure.
    if [ "$event" = COMMENT ] ||
       ! grep -qiE 'your own pull request|not permitted to approve' "$out"; then
      cat "$out" >&2
      rm -f "$out"
      return 2
    fi
    echo "dev-loop review: GitHub refused $event on $target; posting as COMMENT" >&2
    post_review "$endpoint" "$sha" "$body" "$comments" COMMENT >"$out" || { rm -f "$out"; return 2; }
    if [ "$verdict" = blocked ]; then
      split_target "$target"
      add_labels "$REPO" "$NUMBER" "$L_NEEDS_REWORK" || {
        echo "dev-loop review: could not add $L_NEEDS_REWORK to $target" >&2
        rm -f "$out"
        return 2
      }
    fi
  fi
  finish_review "$target" "$sha" "$verdict" "$out"
}

# Print the posted review's URL and record the model that wrote it.
finish_review() { # target sha verdict output-file
  local target="$1" sha="$2" verdict="$3" out="$4"
  cat "$out"
  rm -f "$out"
  record "$target" pr-review "${AEON_MODEL:-}" >/dev/null || {
    echo "dev-loop review: review posted on $target but the labels were not applied" >&2
    return 2
  }
  printf 'dev-loop review: %s recorded on %s at %s\n' "$verdict" "$target" "${sha:0:12}" >&2
}

# The review this account posted at this exact head, plus the label state that
# must agree with it.
fetch_verified_body() {
  local target="$1" sha="$2" repo number actor current_sha reviews count
  validate_target "$target" || return $?
  validate_head_sha "$sha" || return $?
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
  count=$(jq -r --arg actor "$actor" --arg sha "$sha" "$REVIEWS_AT_HEAD | length" "$reviews")
  [ "$count" -eq 1 ] || {
    echo "dev-loop review: expected exactly one review from $actor at $sha, found $count" >&2
    return 1
  }
  local id text
  id=$(jq -r --arg actor "$actor" --arg sha "$sha" "${REVIEWS_AT_HEAD}[0].id // empty" "$reviews")
  text=$(jq -r --arg actor "$actor" --arg sha "$sha" "${REVIEWS_AT_HEAD}[0].body // \"\"" "$reviews")
  review_text "$repo" "$number" "$id" "$text"
}

# verify asserts the visible state matches the findings: a blocking verdict is
# actually blocking. That the head was reviewed is shown by the review itself.
verify_handover() {
  local target="$1" sha="$2" body_file="$3"
  local decision verdict labels state
  decision=$(parse_body "$target" "$sha" "$body_file") || return $?
  verdict=$(printf '%s' "$decision" | jq -r '.verdict')
  labels=$(pr_labels_csv "$target") || return 2
  labels=",$(printf '%s' "$labels" | tr '[:upper:]' '[:lower:]'),"
  state=$(review_state "$target" "$sha") || return 2
  if [ "$verdict" = blocked ] && [ "$state" != changes-requested ] &&
     ! wants_rework "$labels"; then
    echo "dev-loop review: blocked verdict is not blocking on $target" >&2
    return 1
  fi
  if [ "$verdict" = approve-ready ] && [ "$state" = changes-requested ]; then
    echo "dev-loop review: $target is approve-ready but changes are requested at this head" >&2
    return 1
  fi
  printf '%s\n' "$decision"
}

case "${1:-}" in
  parse)
    [ "$#" -eq 4 ] || [ "$#" -eq 5 ] || usage
    parse_review "$2" "$3" "$4" "${5:-/dev/null}"
    ;;
  submit)
    [ "$#" -eq 4 ] || [ "$#" -eq 5 ] || usage
    submit_review "${@:2}"
    ;;
  reviewed)
    [ "$#" -eq 3 ] || usage
    reviewed "$2" "$3"
    ;;
  verify|body)
    [ "$#" -eq 3 ] || usage
    target="$2"
    sha="$3"
    bodies=$(mktemp)
    fetch_verified_body "$target" "$sha" > "$bodies"
    if [ "$1" = body ]; then
      cat "$bodies"
    else
      verify_handover "$target" "$sha" "$bodies"
    fi
    ;;
  *) usage ;;
esac
