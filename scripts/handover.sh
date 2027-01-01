#!/usr/bin/env bash
# PR handover contract (issue #139).
#
# pr-review, pr-rework, auto-merge and the feature handoff decide what to do with
# a pull request from ONE precedence table. Approval and disagreement are native
# GitHub state: an APPROVED or CHANGES_REQUESTED review at the current head, and
# unresolved review threads, and the head pr-review has reviewed is the
# commit_id of its review. Labels only record the model each skill last ran with:
#   <ns>:model:<slug>
# where <ns> is pr-review, pr-rework or feature. No label names a commit, so the
# repo's label list does not grow with every push. Skip conditions are rules
# computed from state. need:rework and need:discussion are participant-set stops.
#
# Interim, read only: the old <!-- aeon-review: --> receipts in review bodies and
# <!-- aeon-model: --> markers in PR bodies still count. Nothing writes them.
#
# Exit codes are identical for every deciding subcommand: 0 = act, 1 = skip,
# 2 = bad arguments or GitHub could not be read. A caller that cannot read the
# state must not act on the PR.
set -euo pipefail

L_NEEDS_REWORK='need:rework'
L_NEEDS_DISCUSSION='need:discussion'
# Pre-rename names, still honoured.
L_OLD_REWORK='needs-rework'
L_OLD_DISCUSSION='needs-discussion'
LABEL_COLOR='0969da'

usage() {
  echo "usage: $0 decide <consumer> <owner/repo#pr> <reviewed> <author-login> <draft> <labels-csv> <approved|changes-requested|none> <unresolved-threads> [reviewer-model] [explicit]" >&2
  echo "       $0 pr <owner/repo#pr> <consumer> [reviewer-model] [explicit]" >&2
  echo "       $0 record <owner/repo#pr> <pr-review|pr-rework|feature> [model-id]" >&2
  echo "       $0 answered <owner/repo#pr>" >&2
  echo "       $0 labels <owner/repo#pr> | state <owner/repo#pr> <40-char-head-sha> [pr-author]" >&2
  echo "       $0 model-label <namespace> <model-id> | is-external-bot <login>" >&2
  echo "consumers: pr-review, pr-rework, auto-merge, feature" >&2
  exit 64
}

validate_target() {
  local target="${1:-}"
  [[ "$target" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+#[1-9][0-9]*$ ]] || {
    echo "handover: target must be owner/repo#pr" >&2
    return 2
  }
}

validate_sha() {
  local sha="${1:-}"
  [[ "$sha" =~ ^[0-9a-f]{40}$ ]] || {
    echo "handover: expected sha must be 40 lowercase hex characters" >&2
    return 2
  }
}

validate_consumer() {
  case "${1:-}" in
    pr-review|pr-rework|auto-merge|feature) return 0 ;;
  esac
  echo "handover: consumer must be pr-review, pr-rework, auto-merge or feature" >&2
  return 2
}

validate_namespace() {
  case "${1:-}" in
    pr-review|pr-rework|feature) return 0 ;;
  esac
  echo "handover: namespace must be pr-review, pr-rework or feature" >&2
  return 2
}

# Logins this instance authors and reviews as. They are never external bots.
is_agent_identity() {
  case "${1:-}" in
    'ukiyo-runner-bot[bot]'|'app/ukiyo-runner-bot'|'github-actions[bot]') return 0 ;;
  esac
  return 1
}

# External bots (dependabot, renovate, ...) are skipped by every consumer.
# Agent identities and humans are not.
is_external_bot() {
  local author="${1:-}"
  is_agent_identity "$author" && return 1
  [[ "$author" == *'[bot]'* || "$author" == app/* ]]
}

# Bot authors are the only ones the same-model row can skip. aeonframework is a
# plain account this instance pushes as, so it counts as a bot author here.
is_bot_author() {
  local author="${1:-}"
  [[ "$author" == *'[bot]'* || "$author" == app/* || "$author" == aeonframework ]]
}

# A model id like "qwen/qwen3.8-flash" is not a legal label name. Lowercase it
# and map everything outside [a-z0-9._-] to a single dash.
slug() {
  local value="${1:-}"
  value=$(printf '%s' "$value" | tr '[:upper:]' '[:lower:]')
  printf '%s' "$value" | sed -E 's/[^a-z0-9._-]+/-/g; s/^-+//; s/-+$//'
}

# <ns>:model:<slug>, inside GitHub's 50-character limit. A slug that does not fit
# is truncated and given a short hash, so two long ids cannot share a label.
model_label() { # namespace model-id
  local prefix="$1:model:" value room hash
  value=$(slug "${2:-}")
  [ -n "$value" ] || return 1
  room=$((50 - ${#prefix}))
  if [ "${#value}" -gt "$room" ]; then
    hash=$(printf '%s' "$value" | sha256sum | cut -c1-6)
    value="${value:0:$((room - 7))}-$hash"
  fi
  printf '%s%s\n' "$prefix" "$value"
}

# labels are matched case-insensitively: GitHub preserves the case a label was
# created with, and two skills must not disagree because one typed "Needs-Rework".
label_present() { # padded-csv label
  case "$1" in
    *,"$2",*) return 0 ;;
  esac
  return 1
}

wants_rework() { # padded-csv
  label_present "$1" "$L_NEEDS_REWORK" || label_present "$1" "$L_OLD_REWORK"
}

wants_discussion() { # padded-csv
  label_present "$1" "$L_NEEDS_DISCUSSION" || label_present "$1" "$L_OLD_DISCUSSION"
}

has_namespace_label() { # padded-csv namespace kind
  case "$1" in
    *,"$2:$3:"*) return 0 ;;
  esac
  return 1
}

# The same-model rule. A bot PR is not reviewed by the model that wrote it:
# feature:model and pr-rework:model name the authors. pr-review:model records the
# last reviewer and deliberately does not count, or a push could never be
# re-reviewed. Prints the reason the PR stays reviewable, or skip:bot-same-model.
model_decision() { # author labels-csv reviewer-model
  local author="$1" lc reviewer="${3:-${AEON_MODEL:-}}" ns label recorded=false
  if ! is_bot_author "$author"; then
    printf 'review:human\n'
    return 0
  fi
  lc=",$(printf '%s' "${2:-}" | tr '[:upper:]' '[:lower:]'),"
  for ns in feature pr-rework; do
    has_namespace_label "$lc" "$ns" model || continue
    recorded=true
    label=$(model_label "$ns" "$reviewer") || continue
    if label_present "$lc" "$label"; then
      printf 'skip:bot-same-model\n'
      return 1
    fi
  done
  if [ "$recorded" = true ]; then
    printf 'review:bot-different-model\n'
  else
    printf 'review:bot-unknown-model\n'
  fi
}

# The precedence table, first match wins.
decide() {
  local consumer="$1" target="$2" reviewed="$3" author="$4" draft="$5" labels="$6"
  local review="$7" unresolved="$8" reviewer="${9:-}" explicit="${10:-false}"
  validate_consumer "$consumer" || return 2
  validate_target "$target" || return 2
  case "$reviewed" in true|false) ;; *) echo "handover: reviewed must be true or false" >&2; return 2 ;; esac
  case "$draft" in true|false) ;; *) echo "handover: draft must be true or false" >&2; return 2 ;; esac
  case "$explicit" in true|false) ;; *) echo "handover: explicit must be true or false" >&2; return 2 ;; esac
  case "$review" in approved|changes-requested|none) ;; *) echo "handover: unknown review state: $review" >&2; return 2 ;; esac
  [[ "$unresolved" =~ ^[0-9]+$ ]] || { echo "handover: unresolved thread count must be a number" >&2; return 2; }

  local lc pending='' model
  lc=",$(printf '%s' "$labels" | tr '[:upper:]' '[:lower:]'),"

  # Rows 1-3 can ask pr-rework (or an explicitly requested pr-review) to ACT. An
  # ask never overrides a structural gate, so it is held until rows 4 and 5.
  # A stop token returns immediately. pr-review is the producer: unless asked
  # explicitly it falls through rows 1-3, or a blocked PR could never be
  # re-reviewed after a fix.

  # Row 1 - native disagreement.
  if [ "$review" = changes-requested ] || [ "$unresolved" -gt 0 ]; then
    case "$consumer" in
      pr-review) [ "$explicit" = true ] && pending='review:explicit-request' ;;
      pr-rework)
        # Open threads on a head nobody has reviewed yet are usually the ones a
        # push just answered, so wait. A change request or label still counts.
        if [ "$review" != changes-requested ] && [ "$reviewed" = false ] && ! wants_rework "$lc"; then
          printf 'skip:awaiting-review\n'
          return 1
        fi
        pending='rework:blocked'
        ;;
      *) printf 'skip:blocked\n'; return 1 ;;
    esac
  fi

  # Row 2 - rework requested by label.
  if [ -z "$pending" ] && wants_rework "$lc"; then
    case "$consumer" in
      pr-review) ;;
      pr-rework) pending='rework:labeled' ;;
      *) printf 'skip:needs-rework\n'; return 1 ;;
    esac
  fi

  # Row 3 - something a human is expected to discuss.
  # It also beats rows 1 and 2 for pr-rework: no code is written until the
  # discussion is over.
  if wants_discussion "$lc"; then
    case "$consumer" in
      pr-review) ;;
      pr-rework) printf 'skip:discussion\n'; return 1 ;;
      *) printf 'skip:needs-discussion\n'; return 1 ;;
    esac
  fi

  # Row 4 - drafts are never handed over.
  if [ "$draft" = true ]; then
    printf 'skip:draft\n'
    return 1
  fi

  # Row 5 - external bots route to their own maintainers.
  if is_external_bot "$author"; then
    printf 'skip:external-bot:%s\n' "$author"
    return 1
  fi

  if [ -n "$pending" ]; then
    printf '%s\n' "$pending"
    return 0
  fi

  # Rows 6 to 8 for pr-review.
  if [ "$consumer" = pr-review ]; then
    model=$(model_decision "$author" "$labels" "$reviewer") || { printf '%s\n' "$model"; return 1; }
    if [ "$reviewed" = true ]; then
      printf 'skip:duplicate-sha\n'
      return 1
    fi
    printf '%s\n' "$model"
    return 0
  fi

  # Row 7 - reviewed at this head.
  if [ "$reviewed" = true ]; then
    if [ "$consumer" = pr-rework ]; then
      if [ "$review" = approved ]; then
        printf 'skip:approve-ready\n'
      else
        printf 'skip:no-current-decision\n'
      fi
      return 1
    fi
    if [ "$review" = approved ]; then
      printf 'eligible\n'
      return 0
    fi
    printf 'skip:not-approved\n'
    return 1
  fi

  # Row 8 - nothing decided at this head.
  printf 'skip:no-current-decision\n'
  return 1
}

# --- GitHub side -------------------------------------------------------------

gh_api() {
  env -u GH_FORCE_TTY -u CLICOLOR_FORCE NO_COLOR=1 gh api "$@"
}

split_target() { # target -> REPO NUMBER
  REPO=${1%#*}
  NUMBER=${1##*#}
}

encode_label() {
  printf '%s' "$1" | sed 's/:/%3A/g'
}

# Dynamic labels do not exist in the repo until something creates them. An
# existing name comes back 422, which is not an error for us.
ensure_label() { # repo name
  gh_api -X POST "repos/$1/labels" -f name="$2" -f color="$LABEL_COLOR" >/dev/null 2>&1 ||
    gh_api "repos/$1/labels/$(encode_label "$2")" >/dev/null 2>&1
}

current_labels() { # repo number -> one name per line
  gh_api "repos/$1/issues/$2/labels?per_page=100" --jq '.[].name' 2>/dev/null
}

add_labels() { # repo number name...
  local repo="$1" number="$2"
  shift 2
  [ "$#" -gt 0 ] || return 0
  local label
  for label in "$@"; do
    ensure_label "$repo" "$label" || return 1
  done
  printf '%s\n' "$@" | jq -R . | jq -cs '{labels: .}' |
    gh_api -X POST "repos/$repo/issues/$number/labels" --input - >/dev/null
}

remove_label() { # repo number name
  gh_api -X DELETE "repos/$1/issues/$2/labels/$(encode_label "$3")" >/dev/null 2>&1
}

# Replace one namespace's model label. Other namespaces are left alone. An
# omitted model id is read from AEON_MODEL, so a skill never has to put a shell
# expansion on its command line. An unknown model removes the old label rather
# than leaving a wrong one.
record() { # target namespace [model-id]
  local target="$1" ns="$2" model="${3:-}"
  local mlabel existing line
  validate_target "$target" || return 2
  validate_namespace "$ns" || return 2
  split_target "$target"
  mlabel=$(model_label "$ns" "$model" || true)
  existing=$(current_labels "$REPO" "$NUMBER") || {
    echo "handover: could not read labels on $target" >&2
    return 2
  }
  while IFS= read -r line; do
    case "$line" in
      "$ns:model:"*)
        [ "$line" = "$mlabel" ] || remove_label "$REPO" "$NUMBER" "$line" || {
          echo "handover: could not remove $line from $target" >&2
          return 2
        }
        ;;
    esac
  done <<< "$existing"
  [ -n "$mlabel" ] || return 0
  add_labels "$REPO" "$NUMBER" "$mlabel" || {
    echo "handover: could not record $ns on $target" >&2
    return 2
  }
  printf 'recorded %s\n' "$mlabel"
}

# pr-rework pushed a fix, so the operator's needs-rework request is answered.
answered() { # target
  validate_target "$1" || return 2
  split_target "$1"
  local existing line
  existing=$(current_labels "$REPO" "$NUMBER") || return 2
  while IFS= read -r line; do
    case "$(printf '%s' "$line" | tr '[:upper:]' '[:lower:]')" in
      "$L_NEEDS_REWORK"|"$L_OLD_REWORK") remove_label "$REPO" "$NUMBER" "$line" || return 2 ;;
    esac
  done <<< "$existing"
}

# Every review on the PR, all pages merged into one array.
fetch_pr_reviews() { # target
  split_target "$1"
  gh_api --paginate "repos/$REPO/pulls/$NUMBER/reviews" | jq -s 'add // []'
}

# Interim: the verdict of the latest old-style receipt an agent identity left for
# this target at this head, or nothing.
legacy_receipt() { # target sha reviews-json
  printf '%s' "$3" | jq -r --arg target "$1" --arg sha "$2" '
    [ .[]
      | select(.user.login | IN("ukiyo-runner-bot[bot]", "github-actions[bot]", "aeonframework"))
      | . as $review
      | (.body // "") | split("\n")[] | rtrimstr("\r")
      | select(test("^<!-- aeon-review:\\{.*\\} -->$"))
      | sub("^<!-- aeon-review:"; "") | sub(" -->$"; "") | fromjson?
      | select(.target == $target and .sha == $sha)
      | {at: $review.submitted_at, verdict} ]
    | sort_by(.at) | last | .verdict // empty
  '
}

# Has this head been reviewed by pr-review? Its review carries a Verdict line
# and comes from an agent identity or, when it runs on a personal token, an
# account with write access. An old receipt counts too.
head_reviewed() { # target sha reviews-json
  local receipt
  receipt=$(legacy_receipt "$1" "$2" "$3") || return 2
  [ -n "$receipt" ] && { echo true; return 0; }
  printf '%s' "$3" | jq -r --arg sha "$2" '
    any(.[];
      .commit_id == $sha and .state != "DISMISSED"
      and ((.author_association | IN("OWNER", "MEMBER", "COLLABORATOR"))
        or (.user.login | IN("ukiyo-runner-bot[bot]", "github-actions[bot]", "aeonframework")))
      and ((.body // "") | test("(^|\n)\\*\\*Verdict\\*\\*:")))
  '
}

# approved | changes-requested | none, at exactly this head. Each reviewer's
# latest non-comment review counts. Anyone can block; only someone with write
# access or an agent identity can approve, so a passing stranger on a public
# repo cannot make a PR mergeable.
#
# GitHub will not let an agent approve its own PR. The ruleset does not require
# that approval of it, so an agent's approve-ready review on its own PR counts.
review_state() { # target sha [pr-author]
  local reviews receipt
  reviews=$(fetch_pr_reviews "$1") || return 2
  receipt=$(legacy_receipt "$1" "$2" "$reviews") || return 2
  printf '%s' "$reviews" | jq -r --arg sha "$2" --arg author "${3:-}" --arg receipt "$receipt" '
    def agent: .user.login | IN("ukiyo-runner-bot[bot]", "github-actions[bot]", "aeonframework");
    def may_approve: (.author_association | IN("OWNER", "MEMBER", "COLLABORATOR")) or agent;
    [ .[] | select(.commit_id == $sha) ] as $head
    | [ $head[] | select(.state | IN("APPROVED", "CHANGES_REQUESTED", "DISMISSED")) ]
    | group_by(.user.login)
    | map(sort_by(.submitted_at) | last) as $latest
    | ([ $head[]
         | select(agent and .user.login == $author and .state == "COMMENTED")
         | select((.body // "") | test("(^|\n)\\*\\*Verdict\\*\\*:")) ]
       | sort_by(.submitted_at) | last
       # Only the first verdict line counts: a later one can be quoted text.
       | [ (.body // "") | match("(^|\n)\\*\\*Verdict\\*\\*:[ \t]*([^\r\n]*)").captures[1].string ][0]
       | . != null and test("^approve-ready($|[^A-Za-z-])")) as $own_clean
    | if any($latest[]; .state == "CHANGES_REQUESTED")
         or ($receipt | IN("blocked", "discussion-needed")) then "changes-requested"
      elif any($latest[]; .state == "APPROVED" and may_approve)
         or $receipt == "approve-ready" or $own_clean then "approved"
      else "none" end
  '
}

unresolved_threads() { # target
  local owner name cursor='' page count total=0 query
  split_target "$1"
  owner=${REPO%/*}
  name=${REPO#*/}
  # shellcheck disable=SC2016 # GraphQL variables are not shell expansions
  query='query($o:String!,$r:String!,$n:Int!,$c:String){repository(owner:$o,name:$r){pullRequest(number:$n){reviewThreads(first:100,after:$c){pageInfo{hasNextPage endCursor} nodes{isResolved}}}}}'
  while :; do
    page=$(gh_api graphql -f query="$query" -f o="$owner" -f r="$name" -F n="$NUMBER" \
      ${cursor:+-f c="$cursor"}) || return 2
    count=$(printf '%s' "$page" | jq -e '.data.repository.pullRequest.reviewThreads.nodes | map(select(.isResolved == false)) | length') || return 2
    total=$((total + count))
    [ "$(printf '%s' "$page" | jq -r '.data.repository.pullRequest.reviewThreads.pageInfo.hasNextPage')" = true ] || break
    cursor=$(printf '%s' "$page" | jq -r '.data.repository.pullRequest.reviewThreads.pageInfo.endCursor')
  done
  printf '%s\n' "$total"
}

pr_labels_csv() { # target
  validate_target "$1" || return 2
  split_target "$1"
  local names
  # A pipeline would hide a failed lookup behind paste's exit status, and an
  # empty label set then reads as "nothing decided" instead of "unreadable".
  names=$(current_labels "$REPO" "$NUMBER") || {
    echo "handover: could not read labels on $1" >&2
    return 2
  }
  printf '%s' "$names" | paste -sd, -
}

# Live decision: read head, author, draft and labels from GitHub, then the table.
pr_decide() { # target consumer [reviewer-model] [explicit]
  local target="$1" consumer="$2" reviewer="${3:-}" explicit="${4:-false}"
  local pr
  validate_target "$target" || return 2
  validate_consumer "$consumer" || return 2
  split_target "$target"
  pr=$(gh_api "repos/$REPO/pulls/$NUMBER") || {
    echo "handover: could not read $target" >&2
    return 2
  }
  local sha author draft labels
  sha=$(printf '%s' "$pr" | jq -r '.head.sha // empty')
  author=$(printf '%s' "$pr" | jq -r '.user.login // empty')
  draft=$(printf '%s' "$pr" | jq -r '.draft // false')
  labels=$(printf '%s' "$pr" | jq -r '[.labels[]?.name] | join(",")')
  validate_sha "$sha" || return 2
  local review unresolved reviews reviewed lc marker
  review=$(review_state "$target" "$sha" "$author") || {
    echo "handover: could not read reviews on $target" >&2
    return 2
  }
  unresolved=$(unresolved_threads "$target") || {
    echo "handover: could not read review threads on $target" >&2
    return 2
  }
  reviews=$(fetch_pr_reviews "$target") || return 2
  reviewed=$(head_reviewed "$target" "$sha" "$reviews") || return 2
  # Interim: an old body marker names the authoring model when no label does.
  lc=",$(printf '%s' "$labels" | tr '[:upper:]' '[:lower:]'),"
  if ! has_namespace_label "$lc" feature model && ! has_namespace_label "$lc" pr-rework model; then
    marker=$(printf '%s' "$pr" | jq -r '
      [(.body // "") | match("<!--\\s*aeon-model:([^>]*?)\\s*-->"; "g") | .captures[0].string | ltrimstr(" ")]
      | last // empty') || return 2
    if [ -n "$marker" ] && marker=$(model_label feature "$marker"); then
      labels="$labels,$marker"
    fi
  fi
  decide "$consumer" "$target" "$reviewed" "$author" "$draft" "$labels" "$review" "$unresolved" "$reviewer" "$explicit"
}

main() {
  case "${1:-}" in
    decide)
      [ "$#" -ge 9 ] && [ "$#" -le 11 ] || usage
      decide "${@:2}"
      ;;
    pr)
      [ "$#" -ge 3 ] && [ "$#" -le 5 ] || usage
      pr_decide "$2" "$3" "${4:-}" "${5:-false}"
      ;;
    record)
      [ "$#" -ge 3 ] && [ "$#" -le 4 ] || usage
      if [ "$#" -eq 3 ]; then
        # Unset is a lost environment, not an unknown model: keep the label.
        [ -n "${AEON_MODEL+set}" ] || { echo "handover: AEON_MODEL is not set" >&2; return 2; }
        record "$2" "$3" "$AEON_MODEL"
      else
        record "$2" "$3" "$4"
      fi
      ;;
    answered)
      [ "$#" -eq 2 ] || usage
      answered "$2"
      ;;
    labels)
      [ "$#" -eq 2 ] || usage
      pr_labels_csv "$2"
      ;;
    state)
      [ "$#" -ge 3 ] && [ "$#" -le 4 ] || usage
      validate_target "$2" && validate_sha "$3" || return 2
      review_state "$2" "$3" "${4:-}" && unresolved_threads "$2"
      ;;
    model-label)
      [ "$#" -eq 3 ] || usage
      validate_namespace "$2" || return 2
      model_label "$2" "$3"
      ;;
    is-external-bot)
      [ "$#" -eq 2 ] || usage
      if is_external_bot "$2"; then
        printf 'external-bot:%s\n' "$2"
        exit 0
      fi
      printf 'not-external-bot:%s\n' "$2"
      ;;
    *) usage ;;
  esac
}

# Sourced by scripts/aeon-review-gate.sh and scripts/pr-review-skip.sh for the
# shared predicates; only a direct call runs the subcommand dispatch.
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
