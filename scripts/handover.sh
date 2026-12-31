#!/usr/bin/env bash
# Visible-label PR handover contract.
#
# Every PR-related skill (pr-review, pr-rework, auto-merge, feature handoff)
# decides what to do with a pull request from ONE nine-row precedence table,
# and that table reads GitHub labels on the PR instead of hidden HTML comments
# in review bodies. A label is visible to every participant in the sidebar, the
# timeline and the API, so a human or another bot can set a stop that no later
# automated run can talk its way past, and one participant's disagreement is
# enough to freeze the handover.
#
# Two labels bind a decision to the code it was made about:
#   handover:head:<sha12>   the decision was reached at this exact head commit
#   handover:model:<slug>   the model that produced this PR, for the same-model skip
# A push applies the row-1 reset, which drops the head label, so every earlier
# verdict stops counting without anyone having to remember to clear it.
#
# Exit codes are identical for every deciding subcommand: 0 = act, 1 = skip,
# 2 = bad arguments or GitHub could not be read. A caller that cannot read the
# state must not act on the PR.
set -euo pipefail

L_REVIEW_REQUESTED='handover:review-requested'
L_APPROVED='handover:approved'
L_DISAGREEMENT='handover:disagreement'
L_SKIP_DRAFT='handover:skip-draft'
L_SKIP_EXTERNAL='handover:skip-external-bot'
L_SKIP_SAME_MODEL='handover:skip-same-model'
L_SKIP_DUP_SHA='handover:skip-duplicate-sha'
L_NEEDS_REWORK='needs-rework'
L_NEEDS_DISCUSSION='needs-discussion'
HEAD_PREFIX='handover:head:'
MODEL_PREFIX='handover:model:'
LABEL_COLOR='0969da'

usage() {
  echo "usage: $0 decide <pr-review|pr-rework|auto-merge|feature> <owner/repo#pr> <40-char-head-sha> <author-login> <true|false> <labels-csv> [reviewer-model] [true|false]" >&2
  echo "       $0 pr <owner/repo#pr> <consumer> [reviewer-model] [true|false]" >&2
  echo "       $0 apply <owner/repo#pr> <review-requested|approved|discussion|blocked|disagreement|skip-draft|skip-external-bot|skip-same-model|skip-duplicate-sha> [40-char-head-sha]" >&2
  echo "       $0 apply-model <owner/repo#pr> <model-id>" >&2
  echo "       $0 labels <owner/repo#pr>" >&2
  echo "       $0 slug <model-id> | head-label <40-char-head-sha> | is-external-bot <login>" >&2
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

# A model id like "qwen/qwen3.8-flash" is not a legal label name. Lowercase it,
# map everything outside [a-z0-9._-] to a single dash, and cap the slug so the
# full label stays inside GitHub's 50-character limit.
slug() {
  local value="${1:-}"
  value=$(printf '%s' "$value" | tr '[:upper:]' '[:lower:]')
  value=$(printf '%s' "$value" | sed -E 's/[^a-z0-9._-]+/-/g; s/^-+//; s/-+$//')
  printf '%s\n' "${value:0:35}"
}

head_label() {
  local sha="${1:-}"
  [[ "$sha" =~ ^[0-9a-f]{40}$ ]] || {
    echo "handover: head label needs a 40-character sha" >&2
    return 2
  }
  printf '%s%s\n' "$HEAD_PREFIX" "${sha:0:12}"
}

# labels are matched case-insensitively: GitHub preserves the case a label was
# created with, and two skills must not disagree because one typed "Needs-Rework".
label_present() { # padded-csv label
  case "$1" in
    *,"$2",*) return 0 ;;
  esac
  return 1
}

# The model slug recorded on the PR, empty when no handover:model: label is set.
recorded_model_slug() { # csv
  local csv=",$1," item
  while [ -n "$csv" ]; do
    item=${csv#,}
    item=${item%%,*}
    csv=${csv#*,}
    case "$item" in
      "$MODEL_PREFIX"*)
        printf '%s' "${item#"$MODEL_PREFIX"}"
        return 0
        ;;
    esac
  done
  return 1
}

# The nine rows, first match wins. Prints <consumer>:<token> plus the bare token
# so a caller can grep either; the bare token is what the four skills share.
decide() {
  local consumer="$1" target="$2" sha="$3" author="$4" draft="$5" labels="$6"
  local reviewer="${7:-}" explicit="${8:-false}"
  validate_consumer "$consumer" || return 2
  validate_target "$target" || return 2
  validate_sha "$sha" || return 2
  case "$draft" in
    true|false) ;;
    *)
      echo "handover: draft must be true or false" >&2
      return 2
      ;;
  esac
  case "$explicit" in
    true|false) ;;
    *)
      echo "handover: explicit must be true or false" >&2
      return 2
      ;;
  esac

  local lc
  lc=",$(printf '%s' "$labels" | tr '[:upper:]' '[:lower:]'),"
  local head recorded reviewer_slug pending='' review_reason=human

  # Row 1 - an explicit veto from any participant stops every consumer. Only a
  # human request in this run's arguments lets pr-review look anyway.
  if label_present "$lc" "$L_DISAGREEMENT"; then
    if [ "$consumer" = pr-review ] && [ "$explicit" = true ]; then
      pending='review:explicit-request'
    else
      printf 'skip:disagreement\n'
      return 1
    fi
  fi

  # Row 2 - rework requested, by a review verdict or by the operator.
  # Rows 1 to 3 can ask a consumer to ACT, and an ask never overrides a
  # structural gate: a draft is not reworked and an external bot's PR is not
  # touched, needs-rework label or not. So an act token is held until rows 4
  # and 5 have had their say; a stop token returns immediately.
  if [ -z "$pending" ] && label_present "$lc" "$L_NEEDS_REWORK"; then
    case "$consumer" in
      pr-review) pending='review:labeled-rework' ;;
      pr-rework) pending='rework:labeled' ;;
      *) printf 'skip:needs-rework\n'; return 1 ;;
    esac
  fi

  # Row 3 - a non-blocking finding a human is expected to discuss.
  if [ -z "$pending" ] && label_present "$lc" "$L_NEEDS_DISCUSSION"; then
    if [ "$consumer" = pr-review ] && [ "$explicit" = true ]; then
      pending='review:explicit-request'
    else
      case "$consumer" in
        pr-review|pr-rework) printf 'skip:discussion\n' ;;
        *) printf 'skip:needs-discussion\n' ;;
      esac
      return 1
    fi
  fi

  # Row 4 - drafts are never handed over.
  if [ "$draft" = true ] || label_present "$lc" "$L_SKIP_DRAFT"; then
    printf 'skip:draft\n'
    return 1
  fi

  # Row 5 - external bots route to their own maintainers.
  if is_external_bot "$author" || label_present "$lc" "$L_SKIP_EXTERNAL"; then
    printf 'skip:external-bot:%s\n' "$author"
    return 1
  fi

  if [ -n "$pending" ]; then
    printf '%s\n' "$pending"
    return 0
  fi

  # Row 6 - a bot PR is skipped only when its recorded model equals this run's
  # reviewer model. An unrecorded model cannot match, so it stays reviewable.
  # The reason a review survives to row 9 is reported with it, so a log line can
  # tell a human PR apart from a bot PR whose model this run did not write.
  if is_bot_author "$author"; then
    recorded=$(recorded_model_slug "${lc#,}" || true)
    reviewer_slug=$(slug "${reviewer:-${AEON_MODEL:-}}")
    if label_present "$lc" "$L_SKIP_SAME_MODEL" ||
       { [ -n "$recorded" ] && [ -n "$reviewer_slug" ] && [ "$recorded" = "$reviewer_slug" ]; }; then
      printf 'skip:bot-same-model\n'
      return 1
    fi
    if [ -n "$recorded" ]; then
      review_reason=bot-different-model
    else
      review_reason=bot-unknown-model
    fi
  fi

  # Rows 7 and 8 - a decision bound to the current head. Any head label for a
  # different commit is stale and falls through to row 9.
  head=$(head_label "$sha")
  if label_present "$lc" "$head"; then
    if label_present "$lc" "$L_APPROVED"; then
      case "$consumer" in
        pr-review) printf 'skip:duplicate-sha\n'; return 1 ;;
        pr-rework) printf 'skip:approve-ready\n'; return 1 ;;
        auto-merge) printf 'eligible\n'; return 0 ;;
        *) printf 'skip:approved\n'; return 1 ;;
      esac
    fi
    case "$consumer" in
      pr-review) printf 'skip:duplicate-sha\n' ;;
      *) printf 'skip:no-current-decision\n' ;;
    esac
    return 1
  fi

  # Row 9 - no decision at this head. Only pr-review acts: it is the producer.
  if [ "$consumer" = pr-review ]; then
    printf 'review:%s\n' "$review_reason"
    return 0
  fi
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

# Dynamic labels (handover:head:<sha>, handover:model:<slug>) do not exist in
# the repo until something creates them, and the issue-label endpoint does not
# create them on the fly. Creating is idempotent enough: an existing name comes
# back 422, which is not an error for us.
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
  local names=() label
  for label in "$@"; do
    ensure_label "$repo" "$label" || return 1
    names+=("$label")
  done
  jq -cn --argjson names "$(printf '%s\n' "${names[@]}" | jq -R . | jq -s .)" '{labels: $names}' |
    gh_api -X POST "repos/$repo/issues/$number/labels" --input - >/dev/null
}

remove_label() { # repo number name
  gh_api -X DELETE "repos/$1/issues/$2/labels/$(encode_label "$3")" >/dev/null 2>&1 || return 1
}

# Recording a decision at one commit retires the labels that bound a decision to
# another, so the PR always shows exactly one current decision.
drop_other_head_labels() { # repo number existing-names keep-label
  local repo="$1" number="$2" existing="$3" keep="$4" other
  while IFS= read -r other; do
    case "$other" in
      "$HEAD_PREFIX"*)
        [ "$other" = "$keep" ] || remove_label "$repo" "$number" "$other" || true
        ;;
    esac
  done <<< "$existing"
}

# Transitions are idempotent: re-applying a verdict after a retry must not
# stack duplicate head labels or leave the previous stop label behind.
apply_transition() { # target transition [sha]
  local target="$1" transition="$2" sha="${3:-}"
  local head=''
  validate_target "$target" || return 2
  split_target "$target"
  case "$transition" in
    review-requested|approved|discussion|blocked|disagreement|skip-draft|skip-external-bot|skip-same-model|skip-duplicate-sha) ;;
    *)
      echo "handover: unknown transition: $transition" >&2
      return 2
      ;;
  esac
  if [ -n "$sha" ]; then
    validate_sha "$sha" || return 2
    head=$(head_label "$sha")
  fi
  case "$transition" in
    approved|discussion|blocked|skip-draft|skip-external-bot|skip-same-model|skip-duplicate-sha)
      [ -n "$head" ] || {
        echo "handover: $transition needs the 40-character head sha it was decided at" >&2
        return 2
      }
      ;;
  esac

  local labels=() existing line
  existing=$(current_labels "$REPO" "$NUMBER") || {
    echo "handover: could not read labels on $target" >&2
    return 2
  }

  case "$transition" in
    review-requested)
      # Row 1 reset. disagreement is never removed automatically: it is a
      # participant's veto, and only the participant who can lift it clears it.
      while IFS= read -r line; do
        [ -n "$line" ] || continue
        case "$line" in
          "$L_APPROVED"|"$L_NEEDS_REWORK"|"$L_NEEDS_DISCUSSION"|"$HEAD_PREFIX"*|"$L_SKIP_DUP_SHA")
            remove_label "$REPO" "$NUMBER" "$line" || true
            ;;
        esac
      done <<< "$existing"
      labels+=("$L_REVIEW_REQUESTED")
      ;;
    approved)
      labels+=("$L_APPROVED" "$head")
      drop_other_head_labels "$REPO" "$NUMBER" "$existing" "$head"
      remove_label "$REPO" "$NUMBER" "$L_REVIEW_REQUESTED" || true
      remove_label "$REPO" "$NUMBER" "$L_NEEDS_REWORK" || true
      remove_label "$REPO" "$NUMBER" "$L_NEEDS_DISCUSSION" || true
      ;;
    discussion)
      labels+=("$L_NEEDS_DISCUSSION" "$head")
      drop_other_head_labels "$REPO" "$NUMBER" "$existing" "$head"
      remove_label "$REPO" "$NUMBER" "$L_APPROVED" || true
      remove_label "$REPO" "$NUMBER" "$L_REVIEW_REQUESTED" || true
      ;;
    blocked)
      labels+=("$L_NEEDS_REWORK" "$head")
      drop_other_head_labels "$REPO" "$NUMBER" "$existing" "$head"
      remove_label "$REPO" "$NUMBER" "$L_APPROVED" || true
      remove_label "$REPO" "$NUMBER" "$L_REVIEW_REQUESTED" || true
      ;;
    disagreement)
      labels+=("$L_DISAGREEMENT")
      ;;
    skip-draft)
      labels+=("$L_SKIP_DRAFT" "$head")
      drop_other_head_labels "$REPO" "$NUMBER" "$existing" "$head"
      ;;
    skip-external-bot)
      labels+=("$L_SKIP_EXTERNAL" "$head")
      drop_other_head_labels "$REPO" "$NUMBER" "$existing" "$head"
      ;;
    skip-same-model)
      labels+=("$L_SKIP_SAME_MODEL" "$head")
      drop_other_head_labels "$REPO" "$NUMBER" "$existing" "$head"
      ;;
    skip-duplicate-sha)
      labels+=("$L_SKIP_DUP_SHA" "$head")
      drop_other_head_labels "$REPO" "$NUMBER" "$existing" "$head"
      ;;
  esac

  if [ "${#labels[@]}" -gt 0 ]; then
    add_labels "$REPO" "$NUMBER" "${labels[@]}" || {
      echo "handover: could not apply $transition to $target" >&2
      return 2
    }
  fi
  printf 'applied %s %s\n' "$transition" "${head:-$target}"
}

# One model label per PR: replace any earlier recording, including the `auto`
# placeholder a run stamps before it knows the model that actually ran.
apply_model() { # target model-id
  local target="$1" model="${2:-}"
  local name new existing line
  validate_target "$target" || return 2
  [ -n "$model" ] || {
    echo "handover: apply-model needs a model id" >&2
    return 2
  }
  new="$MODEL_PREFIX$(slug "$model")"
  [ "${#new}" -le 50 ] || {
    echo "handover: model label is longer than 50 characters" >&2
    return 2
  }
  split_target "$target"
  existing=$(current_labels "$REPO" "$NUMBER") || {
    echo "handover: could not read labels on $target" >&2
    return 2
  }
  while IFS= read -r line; do
    case "$line" in
      "$MODEL_PREFIX"*)
        [ "$line" = "$new" ] || remove_label "$REPO" "$NUMBER" "$line" || true
        ;;
    esac
  done <<< "$existing"
  name=${new#"$MODEL_PREFIX"}
  [ -n "$name" ] || {
    echo "handover: model id has no label-safe characters" >&2
    return 2
  }
  add_labels "$REPO" "$NUMBER" "$new" || {
    echo "handover: could not record the model on $target" >&2
    return 2
  }
  printf 'applied %s\n' "$new"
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
  decide "$consumer" "$target" "$sha" "$author" "$draft" "$labels" "$reviewer" "$explicit"
}

main() {
  case "${1:-}" in
    decide)
      [ "$#" -ge 7 ] && [ "$#" -le 9 ] || usage
      decide "$2" "$3" "$4" "$5" "$6" "$7" "${8:-}" "${9:-false}"
      ;;
    pr)
      [ "$#" -ge 3 ] && [ "$#" -le 5 ] || usage
      pr_decide "$2" "$3" "${4:-}" "${5:-false}"
      ;;
    apply)
      [ "$#" -eq 3 ] || [ "$#" -eq 4 ] || usage
      apply_transition "$2" "$3" "${4:-}"
      ;;
    apply-model)
      [ "$#" -eq 3 ] || usage
      apply_model "$2" "$3"
      ;;
    labels)
      [ "$#" -eq 2 ] || usage
      pr_labels_csv "$2"
      ;;
    slug)
      [ "$#" -eq 2 ] || usage
      slug "$2"
      ;;
    head-label)
      [ "$#" -eq 2 ] || usage
      head_label "$2"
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
