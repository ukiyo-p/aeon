#!/usr/bin/env bash
# The "Queue failure notification" step of diel-cloud.yml queues a critical card when a
# skill run fails, so a killed/timed-out agent (which never ran ./notify) still
# produces a Slack/etc. notification via the existing delivery step. Pins the
# notify-queue payload schema (scripts/notify.sh), the sha256 dedup hash, the
# bash-side NOTIFY_ON_FAILURE opt-out (an if: comparison would numeric-coerce an
# unset var to 0), the if: gates, and the handover to "Send pending notifications".
# Extracts the real steps with yq, falling back to python3+PyYAML; skips if neither.
# Run:  bash scripts/tests/test_notify_failure_step.sh
set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=scripts/tests/lib/runner-paths.sh
. "$REPO/scripts/tests/lib/runner-paths.sh"
WF="$(runner_workflow "$REPO")"
HAVE_YQ=0; command -v yq >/dev/null 2>&1 && HAVE_YQ=1
if [ "$HAVE_YQ" = 0 ] && ! python3 -c 'import yaml' 2>/dev/null; then
  echo "SKIP - needs yq or python3+PyYAML"; exit 0
fi

pass=0; fail=0
ok()  { pass=$((pass+1)); echo "ok   - $1"; }
bad() { fail=$((fail+1)); echo "FAIL - $1"; }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# extract STEP_NAME FIELD OUT - one step's .run / .if as plain text
extract() {
  if [ "$HAVE_YQ" = 1 ]; then
    yq ".jobs[].steps[] | select(.name == \"$1\") | .[\"$2\"]" "$WF" > "$3"
  else
    python3 - "$WF" "$1" "$2" > "$3" <<'PY'
import sys, yaml
wf = yaml.safe_load(open(sys.argv[1], encoding="utf-8"))
for job in wf.get("jobs", {}).values():
    for step in job.get("steps", []):
        if isinstance(step, dict) and step.get("name") == sys.argv[2]:
            v = step.get(sys.argv[3])
            if isinstance(v, str):
                sys.stdout.write(v)
                sys.exit(0)
sys.exit(1)
PY
  fi
}

extract "Queue failure notification" run "$TMP/queue.sh"
extract "Queue failure notification" if "$TMP/queue.if"
extract "Send pending notifications" run "$TMP/deliver.sh"
for f in queue.sh queue.if deliver.sh; do
  [ -s "$TMP/$f" ] || { echo "FAIL - could not extract $f"; exit 1; }
done

# --- static if: gates (same deliverability gates as the delivery step) --------
for gate in 'failure()' '!cancelled()' "steps.work.outputs.mode != ''" \
            'github.ref_name == github.event.repository.default_branch' \
            "vars.NOTIFY_ON_BRANCH == '1'"; do
  grep -qF "$gate" "$TMP/queue.if" && ok "if: gate present: $gate" || bad "if: gate missing: $gate"
done
if grep -q 'NOTIFY_ON_FAILURE' "$TMP/queue.if"; then
  bad "opt-out must NOT be in if: (unset var numeric-coerces to 0)"
else
  ok "opt-out is not in the if: expression"
fi
grep -q 'NOTIFY_ON_FAILURE' "$TMP/queue.sh" \
  && ok "opt-out is a bash check inside the step" || bad "no bash-side NOTIFY_ON_FAILURE check"

# --- run the extracted queue step in a fresh workdir --------------------------
# Extra env assignments (e.g. NOTIFY_ON_FAILURE=0) pass through "$@". NO_SIG=1
# removes the SKILL_ERROR_FILE fixture (failure before/without harness output).
RUN_URL="https://example.test/actions/runs/1"
run_queue() {
  rm -rf "$TMP/w"; mkdir -p "$TMP/w/pending"
  [ "${NO_SIG:-0}" = 1 ] || printf 'error: harness run exceeded --timeout 1800s' > "$TMP/w/skill-error.txt"
  ( cd "$TMP/w" && env -u NOTIFY_ON_FAILURE \
      DIELCLOUD_PENDING_DIR="$TMP/w/pending" AEON_PENDING_DIR="$TMP/w/pending" SKILL=feature RUN_HARNESS=qwen \
      SKILL_MODEL=qwen3.8-max RUN_URL="$RUN_URL" \
      SKILL_ERROR_FILE="$TMP/w/skill-error.txt" \
      "$@" bash --noprofile --norc "$TMP/queue.sh" ) > "$TMP/out" 2>&1
}
payload() { find "$TMP/w/pending/notify-queue" -name '*.json' 2>/dev/null | head -n 1; }

run_queue
P="$(payload)"
if [ -n "$P" ]; then ok "failure card queued"; else bad "no payload queued: $(cat "$TMP/out")"; fi
if [ -n "$P" ]; then
  [ "$(jq -c 'keys' "$P")" = '["body","hash","link","plain","reply_markup","severity","skill_name","title"]' ] \
    && ok "payload has exactly the 8 notify-queue schema fields" || bad "schema keys: $(jq -c 'keys' "$P")"
  [ "$(jq -r '.severity' "$P")" = critical ] && ok "severity is critical" || bad "severity: $(jq -r '.severity' "$P")"
  jq -r '.title' "$P" | grep -q 'feature' && ok "title names the skill" || bad "title: $(jq -r '.title' "$P")"
  [ "$(jq -r '.skill_name' "$P")" = feature ] && ok "skill_name carried" || bad "skill_name: $(jq -r '.skill_name' "$P")"
  [ "$(jq -r '.link' "$P")" = "$RUN_URL" ] && ok "link is the run URL" || bad "link: $(jq -r '.link' "$P")"
  jq -e '.reply_markup == null' "$P" >/dev/null && ok "reply_markup is null" || bad "reply_markup: $(jq -c '.reply_markup' "$P")"
  TITLE=$(jq -r '.title' "$P"); BODY=$(jq -r '.body' "$P")
  EXPECT=$(printf '%s' "$TITLE|critical|$BODY" | sha256sum | awk '{print $1}')
  [ "$(jq -r '.hash' "$P")" = "$EXPECT" ] && ok "hash = sha256(TITLE|SEVERITY|BODY), matching notify.sh" || bad "hash mismatch"
  [ "$(jq -r '.plain' "$P")" = "$BODY" ] && ok "plain mirrors body" || bad "plain != body"
  grep -q 'error: harness run exceeded --timeout 1800s' <<<"$BODY" \
    && ok "body carries the SKILL_ERROR_FILE signature" || bad "signature missing from body: $BODY"
  grep -q 'qwen' <<<"$BODY" && grep -q 'qwen3.8-max' <<<"$BODY" \
    && ok "body names harness and model" || bad "harness/model missing from body: $BODY"
fi

NO_SIG=1 run_queue
P="$(payload)"
if [ -n "$P" ] && jq -r '.body' "$P" | grep -q 'workflow failed before/without harness output'; then
  ok "no signature file -> fallback text"
else
  bad "fallback signature: $(cat "$TMP/out")"
fi

run_queue NOTIFY_ON_FAILURE=0
if [ -z "$(payload)" ] && grep -q 'failure notify disabled' "$TMP/out"; then
  ok "NOTIFY_ON_FAILURE=0 queues nothing"
else
  bad "opt-out failed: payload=$(payload) out=$(cat "$TMP/out")"
fi

# --- handover: the existing delivery step sends the workflow-queued card ------
run_queue
P="$(payload)"
# The delivery step empties the queue, so snapshot the hash before handing over.
PHASH=""; [ -n "$P" ] && PHASH=$(jq -r '.hash' "$P")
mkdir -p "$TMP/w/scripts" "$TMP/handoff"
cat > "$TMP/w/scripts/notify-deliver.sh" <<'STUB'
#!/usr/bin/env bash
cp "$1" "$HANDOFF_DIR/$(basename "$1")"
STUB
( cd "$TMP/w" && env -u TELEGRAM_BOT_TOKEN -u TELEGRAM_CHAT_ID -u SLACK_WEBHOOK_URL \
    -u BUZZ_PRIVATE_KEY -u BUZZ_CHANNEL_ID -u RESEND_API_KEY -u NOTIFY_EMAIL_TO \
    DISCORD_WEBHOOK_URL="https://discord.example/hook" \
    DIELCLOUD_PENDING_DIR="$TMP/w/pending" AEON_PENDING_DIR="$TMP/w/pending" SKILL_NAME=feature HANDOFF_DIR="$TMP/handoff" \
    bash --noprofile --norc "$TMP/deliver.sh" ) > "$TMP/deliver-out" 2>&1
H="$(find "$TMP/handoff" -name '*.json' | head -n 1)"
if [ -n "$PHASH" ] && [ -n "$H" ] && [ "$(jq -r '.hash' "$H")" = "$PHASH" ]; then
  ok "delivery step hands the failure card to notify-deliver.sh"
else
  bad "handover missing: $(cat "$TMP/deliver-out")"
fi
grep -q 'Delivered 1/1' "$TMP/deliver-out" && ok "delivery reports 1/1" || bad "delivery count: $(cat "$TMP/deliver-out")"
[ -z "$(payload)" ] && ok "queue emptied after delivery" || bad "queue not emptied"

# --- order: a failure() step only sees failures of the steps above it ---------
line_of() { grep -n "^      - name: $1\$" "$WF" | cut -d: -f1; }
gate=$(line_of 'Three-record gate')
for step in 'Queue failure notification' 'Send pending notifications' 'Notify Slack on skill failure'; do
  [ "$(line_of "$step")" -gt "$gate" ] && ok "'$step' runs after the three-record gate" \
    || bad "'$step' runs before the gate, so a gate failure is silent"
done

echo "---"
echo "PASS: $pass   FAIL: $fail"
[ "$fail" -eq 0 ]