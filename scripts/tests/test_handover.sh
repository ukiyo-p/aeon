#!/usr/bin/env bash
# The shared handover contract: nine rows, first match wins, identical tokens for
# pr-review / pr-rework / auto-merge / feature. Covers the properties the label
# scheme exists for - any participant's disagreement vetoes a decision a bot
# already recorded, a push invalidates the head it was made about, and a model
# label only skips when it really matches the reviewer.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
HANDOVER="$ROOT/scripts/handover.sh"
DOC="$ROOT/docs/handover-labels.md"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

SHA=0123456789abcdef0123456789abcdef01234567
HEAD12=0123456789ab
TARGET=acme/demo#42
HEAD="handover:head:$HEAD12"
OLD_HEAD='handover:head:ffffffffffff'
REVIEWER=deepseek/deepseek-v4.1-flash

fail() { echo "FAIL - $1" >&2; exit 1; }
pass() { echo "ok   - $1"; }

# decide <consumer> <labels-csv> [author] [draft] [reviewer] [explicit] [sha]
decide() {
  local consumer="$1" labels="$2" author="${3:-macmiranda}" draft="${4:-false}"
  local reviewer="${5:-}" explicit="${6:-false}" sha="${7:-$SHA}"
  bash "$HANDOVER" decide "$consumer" "$TARGET" "$sha" "$author" "$draft" "$labels" "$reviewer" "$explicit"
}

expect() { # label want_out want_rc consumer labels...
  local label="$1" want_out="$2" want_rc="$3"
  shift 3
  local out rc=0
  out=$(decide "$@") || rc=$?
  [ "$out" = "$want_out" ] && [ "$rc" -eq "$want_rc" ] ||
    fail "$label: out='$out' rc=$rc, want '$want_out' rc=$want_rc"
  pass "$label"
}

# --- the contract is written down --------------------------------------------
[ -f "$DOC" ] || fail 'docs/handover-labels.md is missing'
for token in handover:review-requested handover:approved handover:disagreement \
  handover:skip-draft handover:skip-external-bot handover:skip-same-model \
  handover:skip-duplicate-sha 'handover:head:<sha12>' 'handover:model:<slug>'; do
  grep -Fq "$token" "$DOC" || fail "docs/handover-labels.md does not define $token"
done
grep -Fq 'issues: write' "$DOC" || fail 'the label API permission is not documented'
grep -c '^| [0-9] |' "$DOC" | grep -q '^9$' || fail 'the decision table does not have nine rows'
pass 'the label vocabulary, the nine rows and the permission are documented'

# --- row 9: nothing decided yet ----------------------------------------------
expect 'an undecided head is reviewed' review:human 0 pr-review ''
expect 'an undecided head is not reworked' skip:no-current-decision 1 pr-rework ''
expect 'an undecided head is not merged' skip:no-current-decision 1 auto-merge ''
expect 'an undecided head is not handed to feature' skip:no-current-decision 1 feature ''

# --- row 7: approved at this head --------------------------------------------
expect 'approved at head is not reviewed twice' skip:duplicate-sha 1 pr-review "$HEAD,handover:approved"
expect 'approved at head is not reworked' skip:approve-ready 1 pr-rework "$HEAD,handover:approved"
expect 'approved at head is mergeable' eligible 0 auto-merge "$HEAD,handover:approved"
expect 'approved at head needs no feature handoff' skip:approved 1 feature "$HEAD,handover:approved"

# --- row 8: some other decision at this head ---------------------------------
expect 'a skip decision at head is not reviewed twice' skip:duplicate-sha 1 pr-review "$HEAD,handover:skip-duplicate-sha"
expect 'a skip decision at head is not reworked' skip:no-current-decision 1 pr-rework "$HEAD,handover:skip-duplicate-sha"
expect 'a skip decision at head is not merged' skip:no-current-decision 1 auto-merge "$HEAD,handover:skip-duplicate-sha"

# --- a head label for an older commit is stale (row 9 again) -----------------
expect 'a stale head label does not block review' review:human 0 pr-review "$OLD_HEAD,handover:approved"
expect 'a stale head label does not authorize a merge' skip:no-current-decision 1 auto-merge "$OLD_HEAD,handover:approved"
expect 'a stale head label does not make a PR reworkable' skip:no-current-decision 1 pr-rework "$OLD_HEAD,handover:approved"
expect 'a push reopens the feature handoff' skip:no-current-decision 1 feature "$OLD_HEAD,handover:approved"

# --- rows 2 and 3: the stop labels, which are not head-bound -----------------
expect 'needs-rework asks pr-review for the rework to be reviewed' review:labeled-rework 0 pr-review 'needs-rework'
expect 'needs-rework asks pr-rework to fix it' rework:labeled 0 pr-rework 'needs-rework'
expect 'needs-rework stops auto-merge' skip:needs-rework 1 auto-merge 'needs-rework'
expect 'needs-rework stops the feature handoff' skip:needs-rework 1 feature 'needs-rework'
expect 'needs-discussion stops pr-review' skip:discussion 1 pr-review 'needs-discussion'
expect 'needs-discussion stops pr-rework' skip:discussion 1 pr-rework 'needs-discussion'
expect 'needs-discussion stops auto-merge' skip:needs-discussion 1 auto-merge 'needs-discussion'
expect 'needs-discussion stops the feature handoff' skip:needs-discussion 1 feature 'needs-discussion'
expect 'needs-rework overrides an approval at the same head' review:labeled-rework 0 pr-review "$HEAD,handover:approved,needs-rework"
expect 'needs-rework overrides an approval for auto-merge' skip:needs-rework 1 auto-merge "$HEAD,handover:approved,needs-rework"
expect 'needs-rework matches case-insensitively' rework:labeled 0 pr-rework 'bug,Needs-Rework,enhancement'
expect 'needs-rework-x is not needs-rework' review:human 0 pr-review 'needs-rework-x'

# --- row 1: any participant vetoes everything above --------------------------
expect 'disagreement stops pr-review' skip:disagreement 1 pr-review 'handover:disagreement'
expect 'disagreement stops pr-rework' skip:disagreement 1 pr-rework 'handover:disagreement'
expect 'disagreement stops auto-merge' skip:disagreement 1 auto-merge 'handover:disagreement'
expect 'disagreement stops the feature handoff' skip:disagreement 1 feature 'handover:disagreement'
expect 'disagreement vetoes an approval bound to this head' skip:disagreement 1 auto-merge "handover:disagreement,$HEAD,handover:approved"
expect 'disagreement vetoes an approval for pr-rework too' skip:disagreement 1 pr-rework "handover:disagreement,$HEAD,handover:approved"
expect 'disagreement vetoes needs-rework' skip:disagreement 1 pr-rework 'handover:disagreement,needs-rework'
expect 'an explicit request lets pr-review through the veto' review:explicit-request 0 pr-review 'handover:disagreement' macmiranda false '' true
expect 'an explicit request does not let auto-merge through' skip:disagreement 1 auto-merge 'handover:disagreement' macmiranda false '' true

# --- row 4: drafts ----------------------------------------------------------------
expect 'a draft is not reviewed' skip:draft 1 pr-review '' macmiranda true
expect 'a draft is not reworked, needs-rework or not' skip:draft 1 pr-rework 'needs-rework' macmiranda true
expect 'a draft is not reviewed, needs-rework or not' skip:draft 1 pr-review 'needs-rework' macmiranda true
expect 'an external bot is not reworked, needs-rework or not' "skip:external-bot:dependabot[bot]" 1 pr-rework 'needs-rework' 'dependabot[bot]'
expect 'an explicit veto does not push a draft through' skip:draft 1 pr-review 'handover:disagreement' macmiranda true '' true
expect 'needs-rework still outranks an approval at the same head' rework:labeled 0 pr-rework "$HEAD,handover:approved,needs-rework"
expect 'a draft is not merged' skip:draft 1 auto-merge "$HEAD,handover:approved" macmiranda true
expect 'skip-draft stops a PR that is not flagged in the API' skip:draft 1 pr-review 'handover:skip-draft'

# --- row 5: external bots -----------------------------------------------------
expect 'dependabot is not reviewed' "skip:external-bot:dependabot[bot]" 1 pr-review '' 'dependabot[bot]'
expect 'renovate is not reworked' "skip:external-bot:renovate[bot]" 1 pr-rework 'needs-rework' 'renovate[bot]'
expect 'an app author that is not ours is skipped' "skip:external-bot:app/other" 1 pr-review '' 'app/other'
expect 'our own app identity is not an external bot' review:bot-unknown-model 0 pr-review '' 'app/ukiyo-runner-bot'
expect 'the skip label stops a renamed bot' "skip:external-bot:someone" 1 pr-review 'handover:skip-external-bot' 'someone'

# --- row 6: the model label ---------------------------------------------------
expect 'a bot PR with no model label is reviewable' review:bot-unknown-model 0 pr-review '' 'ukiyo-runner-bot[bot]' false "$REVIEWER"
expect 'a different model is reviewable' review:bot-different-model 0 pr-review 'handover:model:grok-4.7' 'ukiyo-runner-bot[bot]' false "$REVIEWER"
expect 'the same model skips' skip:bot-same-model 1 pr-review 'handover:model:deepseek-deepseek-v4.1-flash' 'ukiyo-runner-bot[bot]' false "$REVIEWER"
expect 'the same model skips auto-merge too' skip:bot-same-model 1 auto-merge "handover:model:deepseek-deepseek-v4.1-flash,$HEAD,handover:approved" 'ukiyo-runner-bot[bot]' false "$REVIEWER"
expect 'an empty reviewer model cannot match' review:bot-different-model 0 pr-review 'handover:model:grok-4.7' 'ukiyo-runner-bot[bot]' false ''
expect 'the skip label stands on its own' skip:bot-same-model 1 pr-review 'handover:skip-same-model' 'ukiyo-runner-bot[bot]' false "$REVIEWER"
expect 'a human author is never same-model skipped' review:human 0 pr-review 'handover:model:deepseek-deepseek-v4.1-flash' 'macmiranda' false "$REVIEWER"
rc=0
out=$(AEON_MODEL="$REVIEWER" decide pr-review 'handover:model:deepseek-deepseek-v4.1-flash' 'ukiyo-runner-bot[bot]' false '') || rc=$?
[ "$out" = 'skip:bot-same-model' ] && [ "$rc" -eq 1 ] ||
  fail "AEON_MODEL fallback: got '$out' rc=$rc"
pass 'AEON_MODEL is the fallback reviewer model'

# --- slug and head-label ------------------------------------------------------
out=$(bash "$HANDOVER" slug 'Qwen/Qwen3.8-flash') || fail 'slug failed'
[ "$out" = 'qwen-qwen3.8-flash' ] || fail "slug: got '$out'"
out=$(bash "$HANDOVER" slug 'grok 4.7!!') || fail 'slug failed on punctuation'
[ "$out" = 'grok-4.7' ] || fail "slug punctuation: got '$out'"
long=$(printf 'm%.0s' $(seq 1 60))
out=$(bash "$HANDOVER" slug "$long") || fail 'slug failed on a long id'
[ "${#out}" -le 35 ] || fail "slug is not capped: ${#out} characters"
[ "${#out}" -le 50 ] || fail 'a model label could exceed 50 characters'
pass 'a model id normalises to a label-safe slug'

out=$(bash "$HANDOVER" head-label "$SHA") || fail 'head-label failed'
[ "$out" = "$HEAD" ] || fail "head-label: got '$out'"
pass 'the head label is the first twelve characters of the sha'

# --- argument hygiene ---------------------------------------------------------
set +e
out=$(bash "$HANDOVER" decide nobody "$TARGET" "$SHA" macmiranda false '' 2>/dev/null); rc=$?
set -e
[ "$rc" -eq 2 ] || fail "an unknown consumer must exit 2, got $rc"
pass 'an unknown consumer fails closed'

set +e
out=$(decide auto-merge '' macmiranda notabool 2>/dev/null); rc=$?
set -e
[ "$rc" -eq 2 ] || fail "a non-boolean draft must exit 2, got $rc"
pass 'a malformed draft flag fails closed'

set +e
decide auto-merge '' macmiranda false '' false 'not-a-sha' >/dev/null 2>&1
rc=$?
set -e
[ "$rc" -eq 2 ] || fail "a malformed sha must exit 2, got $rc"
pass 'a malformed head sha fails closed'

# --- transitions against a stubbed GitHub ------------------------------------
mkdir -p "$TMP/bin"
cat > "$TMP/bin/gh" <<'STUB'
#!/usr/bin/env bash
# One PR whose labels live in $STATE (newline-separated names). Every mutation
# is applied to that file so a transition can be asserted on the resulting set.
[ -f "$STATE" ] || : > "$STATE"
if [ "$1" = api ] && [ "$2" = 'repos/acme/demo/issues/42/labels?per_page=100' ]; then
  out=$(while IFS= read -r l; do [ -n "$l" ] && printf '{"name":"%s"}\n' "$l"; done < "$STATE" | jq -s .)
  if [ "${3:-}" = --jq ]; then
    printf '%s' "$out" | jq -r "${4:-.}"
  else
    printf '%s\n' "$out"
  fi
  exit 0
fi
if [ "$1" = api ] && [ "$2" = -X ] && [ "$3" = POST ] && [ "$4" = 'repos/acme/demo/labels' ]; then
  exit 0
fi
if [ "$1" = api ] && [ "$2" = -X ] && [ "$3" = POST ] && [ "$4" = 'repos/acme/demo/issues/42/labels' ]; then
  while [ "$#" -gt 0 ]; do
    if [ "$1" = --input ]; then
      shift
      if [ "${1:-}" = - ]; then
        jq -r '.labels[]' >> "$STATE"
      else
        jq -r '.labels[]' < "${1:-/dev/null}" >> "$STATE"
      fi
    fi
    shift
  done
  sort -u -o "$STATE" "$STATE"
  exit 0
fi
if [ "$1" = api ] && [ "$2" = -X ] && [ "$3" = DELETE ]; then
  name=$(printf '%s' "${4#repos/acme/demo/issues/42/labels/}" | sed 's/%3A/:/g')
  grep -vxF "$name" "$STATE" > "$STATE.next" || true
  mv "$STATE.next" "$STATE"
  exit 0
fi
exit 1
STUB
chmod +x "$TMP/bin/gh"

apply() { # transition [sha]
  STATE="$TMP/labels" PATH="$TMP/bin:$PATH" bash "$HANDOVER" apply "$TARGET" "$@"
}
labels_now() { tr '\n' ',' < "$TMP/labels" | sed 's/,$//'; }
reset_state() { printf '%s\n' "$@" > "$TMP/labels"; : > "$TMP/calls"; }

reset_state 'handover:approved' "$HEAD" 'handover:review-requested' 'needs-rework'
apply review-requested >/dev/null || fail 'row-1 reset failed'
got=$(labels_now)
case ",$got," in
  *',handover:approved,'*) fail 'the row-1 reset left handover:approved behind' ;;
  *",*$HEAD,"*) fail 'the row-1 reset left the head label behind' ;;
  *',handover:review-requested,'*) ;;
  *) fail "the row-1 reset did not request a review: $got" ;;
esac
pass 'the row-1 reset clears the decision and asks for a review'

reset_state 'handover:disagreement' 'handover:approved' "$HEAD"
apply review-requested >/dev/null || fail 'row-1 reset with a veto failed'
grep -qxF 'handover:disagreement' "$TMP/labels" ||
  fail 'the row-1 reset removed a participant veto'
pass 'the row-1 reset never clears handover:disagreement'

has_now() { grep -qxF "$1" "$TMP/labels"; }

reset_state 'handover:review-requested' "$OLD_HEAD"
apply approved "$SHA" >/dev/null || fail 'recording an approval failed'
has_now 'handover:approved' || fail 'approved did not add handover:approved'
has_now "$HEAD" || fail 'approved did not bind the decision to the head'
if has_now 'handover:review-requested'; then fail 'approved left the review request in place'; fi
if has_now "$OLD_HEAD"; then fail 'approved left a stale head label behind'; fi
pass 'approve-ready records handover:approved bound to the head'

reset_state 'handover:approved' "$OLD_HEAD" 'handover:review-requested'
apply blocked "$SHA" >/dev/null || fail 'recording a block failed'
has_now 'needs-rework' || fail 'blocked did not add needs-rework'
has_now "$HEAD" || fail 'blocked did not bind the decision to the head'
if has_now 'handover:approved'; then fail 'a blocked review left handover:approved behind'; fi
pass 'a critical finding records needs-rework and drops the approval'

reset_state 'handover:approved' "$HEAD"
apply discussion "$SHA" >/dev/null || fail 'recording a discussion failed'
has_now 'needs-discussion' || fail 'discussion-needed did not add needs-discussion'
if has_now 'handover:approved'; then fail 'discussion-needed left handover:approved behind'; fi
pass 'a non-blocking finding records needs-discussion'

reset_state 'handover:approved' "$HEAD"
apply approved "$SHA" >/dev/null || fail 're-applying an approval failed'
apply approved "$SHA" >/dev/null || fail 're-applying an approval twice failed'
[ "$(grep -cxF "$HEAD" "$TMP/labels")" -eq 1 ] ||
  fail 're-applying a decision stacked duplicate head labels'
pass 'transitions are idempotent'

set +e
apply approved >/dev/null 2>&1
rc=$?
set -e
[ "$rc" -eq 2 ] || fail "a decision without a head sha must exit 2, got $rc"
pass 'a decision cannot be recorded without the head it was made about'

set +e
out=$(STATE="$TMP/labels" PATH="$TMP/bin:$PATH" bash "$HANDOVER" apply-model "$TARGET" '' 2>&1)
rc=$?
set -e
[ "$rc" -ne 0 ] || fail "apply-model accepted an empty model id: $out"
pass 'apply-model rejects an empty model id'

echo 'handover label tests passed'
