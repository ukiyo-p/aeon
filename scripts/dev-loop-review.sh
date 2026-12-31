#!/usr/bin/env bash
# Verify the review leg of dev-loop from GitHub state, not agent prose.
#
# A review is a normal COMMENT review carrying human-readable
# `- [CRITICAL]` / `- [ISSUE]` lines. The handover decision it produces lives on
# the PR as labels (scripts/handover.sh), so every participant can see and
# contest it and a later push invalidates it deterministically. Nothing here
# writes or reads a hidden annotation.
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
  if grep -qF '<!-- aeon-review:' "$body_file"; then
    echo "dev-loop review: hidden review receipts are retired; state the verdict with labels" >&2
    return 1
  fi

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

# The labels this account may assert. A decision recorded for another head is
# stale by construction, so a push needs no cleanup to take effect.
labels_for() { # target
  local target="$1"
  pr_labels_csv "$target" || return 2
}

# reviewed: has the current head already been decided, by anyone? Prints the
# count of reviews this account posted at that head, for the log line.
# exit 0 = decided (do not review again), 1 = not decided, 2 = could not tell.
reviewed() {
  local target="$1" sha="$2" repo number labels csv count actor
  validate_target "$target" || return 2
  validate_head_sha "$sha" || return 2
  repo=${target%#*}
  number=${target##*#}
  labels=$(head_label "$sha") || return 2
  csv=$(labels_for "$target") || return 2
  if ! label_present ",$(printf '%s' "$csv" | tr '[:upper:]' '[:lower:]')," "$labels"; then
    echo 0
    return 1
  fi
  actor=$(review_actor) || return 2
  count=$(fetch_reviews "$repo" "$number" 2>/dev/null |
    jq -r --arg actor "$actor" --arg sha "$sha" "$REVIEWS_AT_HEAD | length") || count=0
  echo "${count:-0}"
  return 0
}

# Submit findings and the handover labels together, bound to the reviewed head.
submit_review() {
  local target="$1" sha="$2" body="$3" comments="${4:-/dev/null}"
  local endpoint="repos/${target%#*}/pulls/${target##*#}" head decision verdict rc
  decision=$(parse_body "$target" "$sha" "$body") || return $?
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
  jq -n --arg sha "$sha" --rawfile body "$body" --slurpfile inline "$comments" '
    {commit_id: $sha, event: "COMMENT", body: $body, comments: ($inline[0] // [])}
  ' | gh api "$endpoint/reviews" --method POST --input - --jq .html_url || return 2

  verdict=$(printf '%s' "$decision" | jq -r '.verdict')
  case "$verdict" in
    approve-ready) apply_transition "$target" approved "$sha" >/dev/null ;;
    discussion-needed) apply_transition "$target" discussion "$sha" >/dev/null ;;
    blocked) apply_transition "$target" blocked "$sha" >/dev/null ;;
  esac || {
    echo "dev-loop review: review posted on $target but the handover labels were not applied" >&2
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
  jq -r --arg actor "$actor" --arg sha "$sha" "${REVIEWS_AT_HEAD}[0].body" "$reviews"
}

# verify asserts the visible state matches the findings: the decision label is
# present, it is bound to this head, and no stop label contradicts the verdict.
verify_handover() {
  local target="$1" sha="$2" body_file="$3"
  local decision verdict labels head want
  decision=$(parse_body "$target" "$sha" "$body_file") || return $?
  verdict=$(printf '%s' "$decision" | jq -r '.verdict')
  labels=$(labels_for "$target") || return 2
  labels=",$(printf '%s' "$labels" | tr '[:upper:]' '[:lower:]'),"
  head=$(head_label "$sha")

  case "$verdict" in
    approve-ready) want="$L_APPROVED" ;;
    discussion-needed) want="$L_NEEDS_DISCUSSION" ;;
    blocked) want="$L_NEEDS_REWORK" ;;
  esac
  label_present "$labels" "$head" || {
    echo "dev-loop review: no handover decision is bound to head ${sha:0:12} on $target" >&2
    return 1
  }
  label_present "$labels" "$want" || {
    echo "dev-loop review: verdict $verdict is not recorded on $target (missing $want)" >&2
    return 1
  }
  if [ "$verdict" = approve-ready ] &&
     { label_present "$labels" "$L_NEEDS_REWORK" || label_present "$labels" "$L_NEEDS_DISCUSSION"; }; then
    echo "dev-loop review: $target is approve-ready at head but still carries a stop label" >&2
    return 1
  fi
  printf '%s\n' "$decision"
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
