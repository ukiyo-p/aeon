#!/usr/bin/env bash
# Tests for scripts/state_store.sh.
# Run: bash scripts/tests/test_state_store.sh
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 1

fail=0; pass(){ echo "ok   - $1"; }; bad(){ echo "FAIL - $1"; fail=1; }
S="scripts/state_store.sh"

# --- offline: the _ensure search-then-create race, and that it converges ----
# No gh auth or network needed -- `gh` is a fake issue tracker backed by a real
# file (so mutations are actually visible across the separate `bash "$S"` child
# processes each `ensure` call spawns -- an env-var-only fake would NOT be
# shared between them). Store lines are tab-delimited ("num\ttitle\tstate"):
# a real issue title can contain a colon (health_issue.sh's is literally
# "health: <skill>"), so a colon delimiter would misparse it.
# `gh issue list`/`create`/`close` are the only 3 shapes _ensure/_find_all use.
# STALE_UNTIL models GitHub's own documented search-index lag (or two truly
# concurrent callers): the first N `gh issue list` calls return empty
# regardless of what the file actually holds -- the real-world condition that
# opens the search-then-create gap.
GH_FAKE_LIB="$(mktemp)"
cat > "$GH_FAKE_LIB" <<'FAKEGH'
gh() {
  local args=("$@") i jqexpr="" state="" title=""
  for ((i = 0; i < ${#args[@]}; i++)); do
    case "${args[$i]}" in
      --jq)    jqexpr="${args[$((i + 1))]}" ;;
      --state) state="${args[$((i + 1))]}" ;;
      --title) title="${args[$((i + 1))]}" ;;
    esac
  done
  case "${args[0]:-} ${args[1]:-}" in
    "api user")
      # `gh api user --jq .login`: GITHUB_TOKEN can't read /user, so GH_USER
      # unset models that (non-zero exit, no login).
      [ -n "${GH_USER:-}" ] || return 1
      echo "$GH_USER"
      ;;
    "auth status")
      # The real CLI prints this report on stderr (actor_login merges it with
      # 2>&1). AUTH_STATUS unset models a token that cannot answer at all; set
      # it to a non-report string to model an unparseable one.
      [ -n "${AUTH_STATUS:-}" ] || return 1
      printf '%s\n' "$AUTH_STATUS" >&2
      ;;
    "api repos/"*"/comments")
      # The URL is the whole assertion: a fold that ignores GH_REPO asks the
      # checkout ({owner}/{repo}) and reads a different ledger.
      printf '%s\n' "${args[*]}" > "${API_URL_FILE:?}"
      cat "${COMMENTS_FILE:?}"
      ;;
    "issue list")
      if [ -n "${LIST_FAIL:-}" ]; then echo "HTTP 502: Bad Gateway" >&2; return 1; fi
      local calls=0
      [ -f "$STORE.calls" ] && calls=$(cat "$STORE.calls")
      calls=$((calls + 1)); echo "$calls" > "$STORE.calls"
      if [ "$calls" -le "${STALE_UNTIL:-0}" ]; then
        printf '[]' | jq -r "$jqexpr"; return 0
      fi
      { echo '['
        local first=1 num t st
        while IFS=$'\t' read -r num t st; do
          [ -z "${num:-}" ] && continue
          [ "$state" = "open" ] && [ "$st" != "open" ] && continue
          [ "$first" = 1 ] || echo ','; first=0
          printf '{"number":%s,"title":%s}' "$num" "$(printf '%s' "$t" | jq -R .)"
        done < "$STORE"
        echo ']'
      } | jq -r "$jqexpr"
      ;;
    "issue create")
      local n=1
      [ -s "$STORE" ] && n=$(( $(cut -f1 "$STORE" | sort -n | tail -1) + 1 ))
      printf '%s\t%s\topen\n' "$n" "$title" >> "$STORE"
      echo "https://github.com/fake/fake/issues/$n"
      ;;
    "issue close")
      local n="${args[2]}" tmp="$STORE.tmp"
      awk -F'\t' -v n="$n" 'BEGIN{OFS="\t"} $1==n{$3="closed"} {print}' "$STORE" > "$tmp" && mv "$tmp" "$STORE"
      return 0
      ;;
    *) return 0 ;;
  esac
}
export -f gh
FAKEGH

# Reproduce the bug against the ACTUAL pre-fix code (fetched from git, not
# hand-copied) so the "before" side of this proof is the real historical bug,
# not a guess at what it looked like.
ORIG_S="$(mktemp)"
# Resolve the pre-fix source from whatever base ref this checkout actually has:
# a local clone has upstream/origin/main, but a shallow CI checkout (fetch-depth
# 1) may have none. When it's reachable the before-side runs as a real proof;
# when it isn't the before-side skips (the fixed-side assertion below is
# self-contained and always gates the regression).
: > "$ORIG_S"
for _ref in upstream/main origin/main main; do
  if git show "$_ref:scripts/state_store.sh" > "$ORIG_S" 2>/dev/null && [ -s "$ORIG_S" ]; then
    break
  fi
  : > "$ORIG_S"
done

run_two_ensures() {
  local script="$1" stale_until="$2"
  local store; store="$(mktemp -u)"; : > "$store"
  ( export GH_REPO="fake/fake" STORE="$store" STALE_UNTIL="$stale_until"
    source "$GH_FAKE_LIB"
    A=$(bash "$script" ensure "race-test-title")
    B=$(bash "$script" ensure "race-test-title")
    echo "$A $B"
  )
  rm -f "$store" "$store.calls"
}

run_default_ensure() {
  local script="$1" store; store="$(mktemp -u)"; : > "$store"
  ( unset GH_REPO
    export STORE="$store" STALE_UNTIL=0
    source "$GH_FAKE_LIB"
    bash "$script" ensure "default-repo-test"
  )
  rm -f "$store" "$store.calls"
}

DEFAULT_N=$(run_default_ensure "$S")
if [ -n "$DEFAULT_N" ]; then
  pass "ensure works with GH_REPO unset (current-repo default)"
else
  bad "ensure failed with GH_REPO unset (current-repo default)"
fi

# Both callers' first list lands in the stale window (both see "not found"),
# exactly modeling two racing processes that both check before either creates.
# Only a source that actually DIFFERS from the live (fixed) script can prove the
# "before" fork. On a pull_request the resolved base ref is the real pre-fix
# code; on a push-to-main run origin/main already points at the merged fix (so
# the candidate == the fixed script), and a shallow checkout has no candidate at
# all -- both skip rather than assert a fork the fixed code no longer produces.
if [ -s "$ORIG_S" ] && ! cmp -s "$ORIG_S" "$S"; then
  RESULT=$(run_two_ensures "$ORIG_S" 2)
  A_N=$(echo "$RESULT" | cut -d' ' -f1); B_N=$(echo "$RESULT" | cut -d' ' -f2)
  if [ -n "$A_N" ] && [ -n "$B_N" ] && [ "$A_N" != "$B_N" ]; then
    pass "reproduced on the actual pre-fix code: two racing ensures fork the ledger (#$A_N vs #$B_N)"
  else
    echo "SKIP - resolved base source already converges the race (got #$A_N / #$B_N)"
  fi
else
  echo "SKIP - no distinct pre-fix source (shallow CI, or a push-on-main run whose base ref already has the fix); fixed-side assertion below still gates"
fi

# Identical race, through the FIXED _ensure (which re-lists after its own
# create): both callers must converge on the same issue, not fork.
RESULT2=$(run_two_ensures "$S" 2)
A2=$(echo "$RESULT2" | cut -d' ' -f1); B2=$(echo "$RESULT2" | cut -d' ' -f2)
if [ -n "$A2" ] && [ "$A2" = "$B2" ]; then
  pass "fixed _ensure converges the identical race on one issue (#$A2), not a fork"
else
  bad "fixed _ensure did not converge (got #$A2 / #$B2)"
fi

# --- offline: a failed issue search is fatal, never a fresh ledger (B18) ------
STORE_F="$(mktemp -u)"; : > "$STORE_F"
if ( export GH_REPO="fake/fake" STORE="$STORE_F" LIST_FAIL=1
     source "$GH_FAKE_LIB"
     bash "$S" ensure "aeon:cron-state" ) >/dev/null 2>&1; then
  bad "ensure succeeded although the issue search failed"
elif [ -s "$STORE_F" ]; then
  bad "ensure created a new ledger issue after a failed search"
else
  pass "failed issue search -> ensure exits non-zero and creates nothing"
fi
rm -f "$STORE_F" "$STORE_F.calls"

# --- offline: materialize + read against a fake ledger -----------------------
# One existing ledger issue (#1); COMMENTS_FILE is the comments API payload.
WORK="$(mktemp -d)"
printf '1\taeon:cron-state\tclosed\n' > "$WORK/store"
materialize() {  # materialize <comments-json> <out-file> [gh-user] [auth-status]
  printf '%s' "$1" > "$WORK/comments.json"
  ( export GH_REPO="fake/fake" STORE="$WORK/store" COMMENTS_FILE="$WORK/comments.json" \
           API_URL_FILE="$WORK/api-url" GH_USER="${3:-}" AUTH_STATUS="${4:-}"
    source "$GH_FAKE_LIB"
    bash "$S" materialize "aeon:cron-state" "$2" ) 2>/dev/null
}

# An empty fold must not wipe a populated cron-state file.
echo '{"digest":{"last_dispatch":"2026-09-30T08:00:00Z"}}' > "$WORK/state.json"
cp "$WORK/state.json" "$WORK/state.orig"
if materialize '[]' "$WORK/state.json"; then
  bad "materialize overwrote a non-empty state file with an empty fold"
elif cmp -s "$WORK/state.json" "$WORK/state.orig"; then
  pass "empty fold leaves a non-empty state file untouched (non-zero exit)"
else
  bad "materialize changed the state file despite failing"
fi

# A brand-new install (no state yet) still materializes {}.
rm -f "$WORK/fresh.json"
if materialize '[]' "$WORK/fresh.json" && [ "$(jq -c . "$WORK/fresh.json")" = "{}" ]; then
  pass "empty fold with no prior state materializes {}"
else
  bad "empty fold with no prior state did not materialize {}"
fi

# Only trusted authors are folded (A6): the token's own login, github-actions[bot],
# and OWNER/MEMBER/COLLABORATOR. A drive-by commenter's events are ignored.
ev() { jq -cn --arg s "$1" --arg st "$2" --arg ts "$3" '{skill:$s,status:$st,ts:$ts}'; }
cm() { jq -cn --arg l "$1" --arg a "$2" --arg b "$3" '{user:{login:$l},author_association:$a,body:$b}'; }
COMMENTS=$(jq -cs . <<EOF
$(cm "github-actions[bot]" NONE "$(ev a success 2026-09-30T08:00:00Z)")
$(cm "aeonbot" NONE "$(ev b success 2026-09-30T08:00:00Z)")
$(cm "owner-user" OWNER "$(ev c success 2026-09-30T08:00:00Z)")
$(cm "drive-by" NONE "$(ev a dispatched 2026-09-30T09:00:00Z)")
$(cm "drive-by" CONTRIBUTOR "$(ev d failed 2026-09-30T09:00:00Z)")
EOF
)
rm -f "$WORK/trust.json"
if materialize "$COMMENTS" "$WORK/trust.json" "aeonbot" \
  && [ "$(jq -c 'keys' "$WORK/trust.json")" = '["a","b","c"]' ] \
  && [ "$(jq -r '.a.last_status' "$WORK/trust.json")" = "success" ]; then
  pass "read folds only trusted comment authors (drive-by events ignored)"
else
  bad "author filter: got $(jq -c 'with_entries(.value |= .last_status)' "$WORK/trust.json" 2>/dev/null)"
fi
# The fold must read the repo GH_REPO names. The stub records the URL, so a
# call that still expands {owner}/{repo} from the checkout is visible here
# even though that path also returns the fixture.
if grep -q 'repos/fake/fake/issues/1/comments' "$WORK/api-url"; then
  pass "read folds the ledger on GH_REPO, not the checkout"
else
  bad "GH_REPO ignored: $(cat "$WORK/api-url" 2>/dev/null)"
fi

# With GITHUB_TOKEN (/user unreadable) the bot + collaborators still count.
rm -f "$WORK/trust.json"
if materialize "$COMMENTS" "$WORK/trust.json" "" \
  && [ "$(jq -c 'keys' "$WORK/trust.json")" = '["a","c"]' ]; then
  pass "read without a resolvable /user login still trusts github-actions[bot] + OWNER"
else
  bad "author filter (no /user): got $(jq -c 'keys' "$WORK/trust.json" 2>/dev/null)"
fi

# --- offline: the actor an App installation token appends as ------------------
# /user 403s for an installation token, and its own ledger comments carry
# author_association NONE — the same association a drive-by commenter gets.
# Measured live against a real ledger (ukiyo-p/aeon#31, created and closed by
# the live block below): `gh api user` -> HTTP 403, `gh auth status` ->
# ukiyo-runner-bot[bot], and all three appends came back author_association
# NONE, so the pre-fix filter trusted none of them and the fold returned {}.
APP_STATUS='github.com
  ✓ Logged in to github.com account ukiyo-runner-bot[bot] (GH_TOKEN)
  - Active account: true
  - Git operations protocol: https'
ACTIONS_STATUS='github.com
  ✓ Logged in to github.com account github-actions[bot] (GH_TOKEN)
  - Active account: true'
TWO_STATUS='github.com
  ✓ Logged in to github.com account stale-bot[bot] (GH_TOKEN)
  - Active account: false
  ✓ Logged in to github.com account ukiyo-runner-bot[bot] (GH_TOKEN)
  - Active account: true'
APP_COMMENTS=$(jq -cs . <<EOF
$(cm "ukiyo-runner-bot[bot]" NONE "$(ev alpha success 2026-09-30T08:00:00Z)")
$(cm "ukiyo-runner-bot[bot]" NONE "$(ev alpha failed 2026-09-30T09:00:00Z)")
$(cm "ukiyo-runner-bot[bot]" NONE "$(ev beta success 2026-09-30T08:30:00Z)")
$(cm "drive-by" NONE "$(ev alpha dispatched 2026-09-30T10:00:00Z)")
EOF
)

# An App token's own appends fold, and a drive-by's still do not: resolving the
# actor widens the filter to exactly this token, not to everyone. The drive-by's
# later `dispatched` event would own alpha's last_status/last_dispatch if it were
# trusted, so those two are what prove the filter did not widen.
rm -f "$WORK/app.json"
if materialize "$APP_COMMENTS" "$WORK/app.json" "" "$APP_STATUS" \
  && [ "$(jq -c 'keys' "$WORK/app.json")" = '["alpha","beta"]' ] \
  && [ "$(jq -r '.alpha.total_runs' "$WORK/app.json")" = "2" ] \
  && [ "$(jq -r '.alpha.last_status' "$WORK/app.json")" = "failed" ] \
  && [ "$(jq -r '.alpha.last_dispatch' "$WORK/app.json")" = "null" ]; then
  pass "App installation token folds its own appends (/user 403 -> auth status)"
else
  bad "App-token fold: got $(jq -c . "$WORK/app.json" 2>/dev/null)"
fi

# A plain Actions token resolves to github-actions[bot] *through* auth status,
# not merely via the fallback — the answer it always got, now by a real read.
rm -f "$WORK/actions.json"
if materialize "$COMMENTS" "$WORK/actions.json" "" "$ACTIONS_STATUS" \
  && [ "$(jq -c 'keys' "$WORK/actions.json")" = '["a","c"]' ]; then
  pass "plain Actions token resolves to github-actions[bot] through auth status"
else
  bad "Actions-token fold: got $(jq -c 'keys' "$WORK/actions.json" 2>/dev/null)"
fi

# /user stays authoritative when it can answer: auth status must not override a
# PAT's real login. APP_STATUS names a different account here on purpose.
rm -f "$WORK/pat.json"
if materialize "$COMMENTS" "$WORK/pat.json" "aeonbot" "$APP_STATUS" \
  && [ "$(jq -c 'keys' "$WORK/pat.json")" = '["a","b","c"]' ]; then
  pass "a readable /user still wins over auth status"
else
  bad "/user precedence: got $(jq -c 'keys' "$WORK/pat.json" 2>/dev/null)"
fi

# The active account wins when more than one is configured.
rm -f "$WORK/active.json"
if materialize "$APP_COMMENTS" "$WORK/active.json" "" "$TWO_STATUS" \
  && [ "$(jq -c 'keys' "$WORK/active.json")" = '["alpha","beta"]' ]; then
  pass "the active account wins over a first-listed inactive one"
else
  bad "active-account fold: got $(jq -c 'keys' "$WORK/active.json" 2>/dev/null)"
fi

# An auth status that is not a report must fall back, never become the actor: a
# filter keyed on a value that is not a login matches no comment, which folds to
# {} — the same silence this whole block exists to remove.
rm -f "$WORK/garbage.json"
if materialize "$COMMENTS" "$WORK/garbage.json" "" '{"message":"Resource not accessible by integration"}' \
  && [ "$(jq -c 'keys' "$WORK/garbage.json")" = '["a","c"]' ]; then
  pass "an unparseable auth status falls back to github-actions[bot], not to garbage"
else
  bad "unparseable auth status: got $(jq -c 'keys' "$WORK/garbage.json" 2>/dev/null)"
fi

# --- offline: before/after through `materialize`, the production path ---------
# aeon.yml and scheduler.yml call `materialize` against a committed
# memory/cron-state.json, not `read`. A {} fold there does not wipe the file —
# the guard above refuses — so the real symptom is that every reader silently
# stays on the committed file while the ledger grows unread. The before/after
# therefore has to run against a *populated* state file to show it.
materialize_state() {  # materialize_state <script> <comments> <out> <gh-user> <auth-status>
  printf '%s' "$2" > "$WORK/comments.json"
  ( export GH_REPO="fake/fake" STORE="$WORK/store" COMMENTS_FILE="$WORK/comments.json" \
           API_URL_FILE="$WORK/api-url" GH_USER="$4" AUTH_STATUS="$5"
    source "$GH_FAKE_LIB"
    bash "$1" materialize "aeon:cron-state" "$3" ) >/dev/null 2>&1
}
seed_state() { echo '{"heartbeat":{"last_status":"success","total_runs":1}}' > "$1"; }

# The pre-fix script needs a state_reduce.py beside it to run at all ($HERE), so
# it gets its own directory rather than the bare mktemp file ORIG_S uses.
ORIG_DIR="$(mktemp -d)"
for _ref in upstream/main origin/main main; do
  if git show "$_ref:scripts/state_store.sh" > "$ORIG_DIR/state_store.sh" 2>/dev/null \
    && [ -s "$ORIG_DIR/state_store.sh" ]; then
    cp scripts/state_reduce.py "$ORIG_DIR/state_reduce.py"
    break
  fi
  : > "$ORIG_DIR/state_store.sh"
done

if [ -s "$ORIG_DIR/state_store.sh" ] && ! cmp -s "$ORIG_DIR/state_store.sh" "$S"; then
  rm -f "$WORK/before.json"; seed_state "$WORK/before.json"; cp "$WORK/before.json" "$WORK/before.orig"
  if materialize_state "$ORIG_DIR/state_store.sh" "$APP_COMMENTS" "$WORK/before.json" "" "$APP_STATUS"; then
    echo "SKIP - pre-fix materialize unexpectedly folded an App token's appends"
  elif cmp -s "$WORK/before.json" "$WORK/before.orig"; then
    pass "reproduced on the actual pre-fix code: an App token's appends fold to {}, materialize refuses, readers stay on the committed file"
  else
    bad "pre-fix materialize changed the state file while failing"
  fi
else
  echo "SKIP - no distinct pre-fix source for materialize; fixed-side assertion below still gates"
fi

rm -f "$WORK/after.json"; seed_state "$WORK/after.json"
if materialize_state "$S" "$APP_COMMENTS" "$WORK/after.json" "" "$APP_STATUS" \
  && [ "$(jq -c 'keys' "$WORK/after.json")" = '["alpha","beta"]' ]; then
  pass "fixed materialize projects an App token's appends over the committed file"
else
  bad "fixed materialize: got $(jq -c . "$WORK/after.json" 2>/dev/null)"
fi

rm -rf "$WORK" "$ORIG_DIR"
rm -f "$ORIG_S" "$GH_FAKE_LIB"

# --- live integration (requires gh auth + explicit opt-in) ------------------
# Proves concurrent appends to the Issues-backed state store do NOT conflict
# (the whole point vs. the file + rebase loop). Creates and closes a
# throwaway issue, so it's gated:
#   STATE_STORE_LIVE=1 GH_REPO=<owner>/<repo> bash scripts/tests/test_state_store.sh
# SKIPS otherwise (no gh auth, or flag unset).
if ! command -v gh >/dev/null 2>&1 || ! gh auth status >/dev/null 2>&1; then
  echo "SKIP (live) - gh not installed/authenticated"
  echo "---"; [ "$fail" = "0" ] && echo "ALL PASS" || echo "SOME FAILED"; exit "$fail"
fi
if [ -z "${STATE_STORE_LIVE:-}" ]; then
  echo "SKIP (live) - set STATE_STORE_LIVE=1 (and GH_REPO) to run; creates + closes a test issue"
  echo "---"; [ "$fail" = "0" ] && echo "ALL PASS" || echo "SOME FAILED"; exit "$fail"
fi
: "${GH_REPO:?set GH_REPO to a test repo (e.g. you/aeon-dev)}"
export GH_REPO

TITLE="aeon-state-test-$$-$(date +%s)"
N=$(bash "$S" ensure "$TITLE")
if [ -n "$N" ]; then pass "created state issue #$N"; else bad "create state issue"; echo "SOME FAILED"; exit 1; fi

# two CONCURRENT appends — independent comments, no read-modify-write race
bash "$S" append "$N" '{"skill":"alpha","status":"success","ts":"2026-06-17T10:00:00Z","quality_score":4}' &
bash "$S" append "$N" '{"skill":"alpha","status":"failed","ts":"2026-06-17T11:00:00Z","error":"boom"}' &
bash "$S" append "$N" '{"skill":"beta","status":"success","ts":"2026-06-17T10:30:00Z"}' &
wait

STATE=$(bash "$S" read "$N")
if echo "$STATE" | python3 -c "
import sys,json; d=json.load(sys.stdin)
assert d['alpha']['total_runs']==2, d
assert d['alpha']['last_status']=='failed', d
assert d['alpha']['success_rate']==0.5, d
assert d['beta']['total_runs']==1, d
" 2>/dev/null; then
  pass "3 concurrent appends landed + folded correctly (no conflict, no rebase)"
else
  bad "concurrent appends fold: $STATE"
fi

gh issue close "$N" -c "test complete" >/dev/null 2>&1 && pass "closed test issue #$N" || bad "close issue #$N"

echo "---"; [ "$fail" = "0" ] && echo "ALL PASS" || echo "SOME FAILED"; exit "$fail"
