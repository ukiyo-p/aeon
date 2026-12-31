#!/usr/bin/env bash
# The shared handover contract (#139): native review state gates, one label pair
# per skill namespace, and skip rules computed from state.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
HANDOVER="$ROOT/scripts/handover.sh"
DOC="$ROOT/docs/handover-labels.md"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

SHA=0123456789abcdef0123456789abcdef01234567
NEXT=ffffffffffffffffffffffffffffffffffffffff
TARGET=acme/demo#42
SEEN='pr-review:commit:0123456789ab'
OLD='pr-review:commit:ffffffffffff'
BOT='ukiyo-runner-bot[bot]'
REVIEWER=deepseek/deepseek-v4.1-flash
SLUG=deepseek-deepseek-v4.1-flash

fail() { echo "FAIL - $1" >&2; exit 1; }
pass() { echo "ok   - $1"; }

# expect <label> <out> <rc> <consumer> <labels> [review] [unresolved] [author] [draft] [reviewer] [explicit]
expect() {
  local label="$1" want="$2" want_rc="$3" out rc=0
  out=$(bash "$HANDOVER" decide "$4" "$TARGET" "$SHA" "${8:-macmiranda}" "${9:-false}" "$5" \
    "${6:-none}" "${7:-0}" "${10:-}" "${11:-false}") || rc=$?
  [ "$out" = "$want" ] && [ "$rc" -eq "$want_rc" ] ||
    fail "$label: out='$out' rc=$rc, want '$want' rc=$want_rc"
  pass "$label"
}

[ -f "$DOC" ] || fail 'docs/handover-labels.md is missing'
for token in 'pr-review:commit:<sha12>' 'pr-rework:commit:<sha12>' 'feature:commit:<sha12>' \
  ':model:<slug>' 'issues: write' CHANGES_REQUESTED; do
  grep -Fq "$token" "$DOC" || fail "docs/handover-labels.md does not mention $token"
done
pass 'the contract is documented'

# --- nothing decided ----------------------------------------------------------
expect 'an undecided head is reviewed' review:human 0 pr-review ''
for c in pr-rework auto-merge feature; do
  expect "an undecided head is not handed to $c" skip:no-current-decision 1 "$c" ''
done
expect 'an approval without a pr-review label is not merged' skip:no-current-decision 1 auto-merge '' approved
expect 'a label for an older head is stale' skip:no-current-decision 1 auto-merge "$OLD" approved
expect 'a push reopens review' review:human 0 pr-review "$OLD"

# --- reviewed at this head ----------------------------------------------------
expect 'a reviewed head is not reviewed twice' skip:duplicate-sha 1 pr-review "$SEEN"
expect 'approved and reviewed is mergeable' eligible 0 auto-merge "$SEEN" approved
expect 'approved and reviewed is eligible for feature' eligible 0 feature "$SEEN" approved
expect 'approved is not reworked' skip:approve-ready 1 pr-rework "$SEEN" approved
expect 'reviewed without approval is not merged' skip:not-approved 1 auto-merge "$SEEN"

# --- row 1: native disagreement -----------------------------------------------
for c in auto-merge feature; do
  expect "requested changes block $c" skip:blocked 1 "$c" "$SEEN" changes-requested
  expect "an unresolved thread blocks $c despite approval" skip:blocked 1 "$c" "$SEEN" approved 1
done
expect 'requested changes ask for rework' rework:blocked 0 pr-rework '' changes-requested
expect 'an unresolved thread asks for rework' rework:blocked 0 pr-rework '' none 2
expect 'pr-review still re-reviews a blocked new head' review:human 0 pr-review "$OLD" none 1
expect 'an explicit request reviews a blocked reviewed head' review:explicit-request 0 \
  pr-review "$SEEN" changes-requested 0 macmiranda false '' true
expect 'rework waits for review after its own push' skip:awaiting-review 1 \
  pr-rework 'pr-rework:commit:0123456789ab' none 1
expect 'a new change request reopens a reworked head' rework:blocked 0 \
  pr-rework 'pr-rework:commit:0123456789ab' changes-requested
expect 'a draft is not reworked even when blocked' skip:draft 1 pr-rework '' changes-requested 0 macmiranda true

# --- rows 2 and 3: participant labels -----------------------------------------
expect 'needs-rework asks pr-rework' rework:labeled 0 pr-rework 'bug,Needs-Rework'
expect 'needs-rework stops auto-merge' skip:needs-rework 1 auto-merge "$SEEN,needs-rework" approved
expect 'needs-rework stops feature' skip:needs-rework 1 feature 'needs-rework'
expect 'needs-discussion stops pr-rework' skip:discussion 1 pr-rework 'needs-discussion'
expect 'needs-discussion stops auto-merge' skip:needs-discussion 1 auto-merge "$SEEN,needs-discussion" approved
expect 'needs-rework-x is not needs-rework' skip:no-current-decision 1 pr-rework 'needs-rework-x'

expect 'need:rework asks pr-rework' rework:labeled 0 pr-rework 'need:rework'
expect 'need:discussion stops auto-merge' skip:needs-discussion 1 auto-merge "$SEEN,need:discussion" approved

# --- rows 4 and 5 -------------------------------------------------------------
expect 'a draft is not reviewed' skip:draft 1 pr-review '' none 0 macmiranda true
expect 'a draft is not merged' skip:draft 1 auto-merge "$SEEN" approved 0 macmiranda true
expect 'an external bot is not reworked' 'skip:external-bot:renovate[bot]' 1 \
  pr-rework needs-rework none 0 'renovate[bot]'

# --- same-model rule ----------------------------------------------------------
expect 'the model that wrote it does not review it' skip:bot-same-model 1 \
  pr-review "feature:model:$SLUG" none 0 "$BOT" false "$REVIEWER"
expect 'the model that reworked it does not review it' skip:bot-same-model 1 \
  pr-review "feature:model:grok-4.7,pr-rework:model:$SLUG" none 0 "$BOT" false "$REVIEWER"
expect 'the last reviewer model can review a new push' review:bot-unknown-model 0 \
  pr-review "$OLD,pr-review:model:$SLUG" none 0 "$BOT" false "$REVIEWER"
expect 'a different model reviews' review:bot-different-model 0 \
  pr-review 'feature:model:grok-4.7' none 0 "$BOT" false "$REVIEWER"
expect 'a human PR is never same-model skipped' review:human 0 \
  pr-review "feature:model:$SLUG" none 0 macmiranda false "$REVIEWER"
expect 'the same-model rule does not stop a merge' eligible 0 \
  auto-merge "$SEEN,feature:model:$SLUG" approved 0 "$BOT" false "$REVIEWER"

# --- label names --------------------------------------------------------------
[ "$(bash "$HANDOVER" model-label feature 'Qwen/Qwen3.8-flash')" = 'feature:model:qwen-qwen3.8-flash' ] ||
  fail 'model label normalisation'
long=$(printf 'm%.0s' $(seq 1 60))
a=$(bash "$HANDOVER" model-label pr-rework "${long}a")
b=$(bash "$HANDOVER" model-label pr-rework "${long}b")
[ "${#a}" -le 50 ] && [ "$a" != "$b" ] || fail "long model ids: $a / $b"
[ "$(bash "$HANDOVER" commit-label pr-review "$SHA")" = "$SEEN" ] || fail 'commit label'
pass 'label names are bounded and distinct'

# --- argument hygiene ---------------------------------------------------------
for bad in "nobody $TARGET $SHA a false x none 0" "auto-merge $TARGET nosha a false x none 0" \
  "auto-merge $TARGET $SHA a maybe x none 0" "auto-merge $TARGET $SHA a false x maybe 0" \
  "auto-merge $TARGET $SHA a false x none many"; do
  rc=0
  # shellcheck disable=SC2086
  bash "$HANDOVER" decide $bad >/dev/null 2>&1 || rc=$?
  [ "$rc" -eq 2 ] || fail "malformed input must exit 2, got $rc: $bad"
done
pass 'malformed input fails closed'

# --- GitHub side --------------------------------------------------------------
mkdir -p "$TMP/bin"
cat > "$TMP/bin/gh" <<'STUB'
#!/usr/bin/env bash
case "$*" in
  'api repos/acme/demo/issues/42/labels?per_page=100 --jq .[].name') cat "$STATE" ;;
  'api -X POST repos/acme/demo/labels '*) ;;
  'api -X POST repos/acme/demo/issues/42/labels --input -')
    jq -r '.labels[]' >> "$STATE"; sort -u -o "$STATE" "$STATE" ;;
  'api -X DELETE repos/acme/demo/issues/42/labels/'*)
    name=$(printf '%s' "${4##*/labels/}" | sed 's/%3A/:/g')
    grep -vxF "$name" "$STATE" > "$STATE.next" || true
    mv "$STATE.next" "$STATE" ;;
  'api --paginate repos/acme/demo/pulls/42/reviews') printf '%s\n' "$REVIEWS" ;;
  'api graphql '*)
    case "$*" in
      *'c=NEXT'*) echo '{"data":{"repository":{"pullRequest":{"reviewThreads":{"pageInfo":{"hasNextPage":false,"endCursor":null},"nodes":[{"isResolved":false}]}}}}}' ;;
      *) echo '{"data":{"repository":{"pullRequest":{"reviewThreads":{"pageInfo":{"hasNextPage":true,"endCursor":"NEXT"},"nodes":[{"isResolved":true},{"isResolved":false}]}}}}}' ;;
    esac ;;
  *) exit 1 ;;
esac
STUB
chmod +x "$TMP/bin/gh"
gh_run() { STATE="$TMP/labels" PATH="$TMP/bin:$PATH" bash "$HANDOVER" "$@"; }
now() { sort "$TMP/labels" | paste -sd, -; }

printf '%s\n' bug "$OLD" pr-review:model:old feature:commit:aaaaaaaaaaaa > "$TMP/labels"
gh_run record "$TARGET" pr-review "$SHA" grok-4.7 >/dev/null
gh_run record "$TARGET" pr-review "$SHA" grok-4.7 >/dev/null
[ "$(now)" = "bug,feature:commit:aaaaaaaaaaaa,$SEEN,pr-review:model:grok-4.7" ] || fail "record: $(now)"
pass 'record keeps exactly one pair per namespace'

gh_run record "$TARGET" pr-review "$NEXT" >/dev/null
[ "$(now)" = "bug,feature:commit:aaaaaaaaaaaa,$OLD" ] || fail "record without a model: $(now)"
pass 'an unknown model leaves no stale model label'

printf '%s\n' need:rework Needs-Rework need:discussion > "$TMP/labels"
gh_run answered "$TARGET"
[ "$(now)" = need:discussion ] || fail "answered: $(now)"
pass 'answered clears only the rework labels'

review() { # login association state submitted [sha]
  jq -cn --arg l "$1" --arg a "$2" --arg s "$3" --arg t "$4" --arg c "${5:-$SHA}" \
    '{user:{login:$l},author_association:$a,state:$s,submitted_at:$t,commit_id:$c}'
}
state_is() { # label want review...
  local label="$1" want="$2" json out
  shift 2
  json=$(printf '%s\n' "$@" | jq -s .)
  out=$(REVIEWS="$json" gh_run state "$TARGET" "$SHA")
  out=${out%%$'\n'*}
  [ "$out" = "$want" ] || fail "$label: $out"
  pass "$label"
}
state_is 'a member approval counts' approved "$(review a MEMBER APPROVED 1)"
state_is 'a stranger cannot approve' none "$(review a NONE APPROVED 1)"
state_is 'a stranger can still block' changes-requested \
  "$(review a MEMBER APPROVED 1)" "$(review b NONE CHANGES_REQUESTED 2)"
state_is 'the same reviewer approving lifts the block' approved \
  "$(review a MEMBER CHANGES_REQUESTED 1)" "$(review a MEMBER APPROVED 2)"
state_is 'a comment does not lift a block' changes-requested \
  "$(review a MEMBER CHANGES_REQUESTED 1)" "$(review a MEMBER COMMENTED 2)"
state_is 'a push invalidates an approval' none "$(review a MEMBER APPROVED 1 "$NEXT")"
[ "$(REVIEWS='[]' gh_run state "$TARGET" "$SHA" | tail -1)" = 2 ] || fail 'unresolved threads across pages'
pass 'unresolved threads are counted across pages'

# --- interim: old receipts and markers ----------------------------------------
receipt() { # login verdict [sha]
  review "$1" NONE COMMENTED 1 | jq -c --arg b "**Verdict**: $2
<!-- aeon-review:{\"schema\":1,\"target\":\"$TARGET\",\"sha\":\"${3:-$SHA}\",\"verdict\":\"$2\"} -->" '.body=$b'
}
state_is 'an old approve-ready receipt counts' approved "$(receipt "$BOT" approve-ready)"
state_is 'an old blocked receipt blocks' changes-requested "$(receipt "$BOT" blocked)"
state_is 'a stranger receipt is ignored' none "$(receipt mallory approve-ready)"
state_is 'a receipt for another head is ignored' none "$(receipt "$BOT" approve-ready "$NEXT")"

own() { review "$BOT" NONE COMMENTED 1 | jq -c --arg b "**Verdict**: $1" '.body=$b'; }
own_is() { # label want author verdict
  out=$(REVIEWS="[$(own "$4")]" gh_run state "$TARGET" "$SHA" "$3")
  [ "${out%%$'\n'*}" = "$2" ] || fail "$1: $out"
  pass "$1"
}
own_is 'a clean review on its own PR counts' approved "$BOT" approve-ready
own_is 'a discussion review on its own PR does not' none "$BOT" discussion-needed
own_is 'a clean comment on another PR does not' none macmiranda approve-ready

echo 'handover tests passed'
