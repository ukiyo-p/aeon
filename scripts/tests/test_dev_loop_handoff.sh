#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
CHECK="$ROOT/scripts/dev-loop-pr.sh"
. "$ROOT/scripts/tests/lib/runner-paths.sh"
CONFIG="$(config_file "$ROOT")"
RUNNER="$ROOT/.github/workflows/chain-runner.yml"
REVIEW_SKILL="$ROOT/skills/pr-review/SKILL.md"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$TMP/bin"
cat > "$TMP/bin/gh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
if [ "$1" = api ] && [ "$2" = user ]; then
  if [ "${TEST_USER_CODE:-200}" = 403 ]; then
    # The real CLI prints the error body on stdout and the message on stderr.
    printf '%s\n' '{"message":"Resource not accessible by integration","status":"403"}'
    echo "gh: Resource not accessible by integration (HTTP 403)" >&2
    exit 1
  fi
  printf 'aeonframework\n'
  exit 0
fi
if [ "$1" = auth ] && [ "$2" = status ]; then
  printf '%s\n' "github.com
  ✓ Logged in to github.com account ${TEST_AUTH_LOGIN:-ukiyo-runner-bot[bot]} (GH_TOKEN)
  - Active account: true
  - Git operations protocol: https" >&2
  exit 0
fi
if [ "$1" = api ] && [ "$2" = repos/acme/demo ]; then
  printf '%s\n' "${TEST_PUSH:-true}"
  exit 0
fi
[ "$1" = pr ]
[ "$2" = list ]
calls=$(cat "$TEST_GH_CALLS" 2>/dev/null || echo 0)
calls=$((calls + 1))
printf '%s\n' "$calls" > "$TEST_GH_CALLS"
case "$TEST_GH_SCENARIO:$calls" in
  empty:1) : ;;
  empty:2) printf '[{"number":42,"author":{"login":"aeonframework"},"body":"summary\\n\\n<!-- aeon-dispatch:chain-0123456789abcdef0123456789abcdef -->"}]\n' ;;
  one:1) printf '41\n' ;;
  one:2) printf '[{"number":41,"author":{"login":"aeonframework"},"body":"old"},{"number":42,"author":{"login":"aeonframework"},"body":"summary\\n\\n<!-- aeon-dispatch:chain-0123456789abcdef0123456789abcdef -->\\nmore"}]\n' ;;
  none:1) printf '41\n' ;;
  none:2) printf '[{"number":41,"author":{"login":"aeonframework"},"body":"old"}]\n' ;;
  many:1) printf '41\n' ;;
  many:2) printf '[{"number":41,"author":{"login":"aeonframework"},"body":"old"},{"number":42,"author":{"login":"aeonframework"},"body":"<!-- aeon-dispatch:chain-0123456789abcdef0123456789abcdef -->"},{"number":43,"author":{"login":"aeonframework"},"body":"<!-- aeon-dispatch:chain-0123456789abcdef0123456789abcdef -->"}]\n' ;;
  wrong-actor:1) printf '41\n' ;;
  wrong-actor:2) printf '[{"number":41,"author":{"login":"other-user"},"body":"old"},{"number":42,"author":{"login":"other-user"},"body":"<!-- aeon-dispatch:chain-0123456789abcdef0123456789abcdef -->"}]\n' ;;
  concurrent-other:1) printf '41\n' ;;
  concurrent-other:2) printf '[{"number":41,"author":{"login":"aeonframework"},"body":"old"},{"number":42,"author":{"login":"aeonframework"},"body":"summary\\n<!-- aeon-dispatch:chain-0123456789abcdef0123456789abcdef -->"},{"number":43,"author":{"login":"other-user"},"body":"unrelated"}]\n' ;;
  concurrent-same-actor:1) printf '41\n' ;;
  concurrent-same-actor:2) printf '[{"number":41,"author":{"login":"aeonframework"},"body":"old"},{"number":42,"author":{"login":"aeonframework"},"body":"unrelated same-actor pr"}]\n' ;;
  app-bot:1) printf '41\n' ;;
  app-bot:2) printf '[{"number":41,"author":{"login":"ukiyo-runner-bot[bot]"},"body":"old"},{"number":42,"author":{"login":"ukiyo-runner-bot[bot]"},"body":"summary\\n\\n<!-- aeon-dispatch:chain-0123456789abcdef0123456789abcdef -->"}]\n' ;;
  *) exit 1 ;;
esac
EOF
chmod +x "$TMP/bin/gh"

PATH="$TMP/bin:$PATH" bash "$CHECK" validate-owned-target external:acme/demo | grep -Fx 'acme/demo'
if TEST_PUSH=false PATH="$TMP/bin:$PATH" bash "$CHECK" validate-owned-target external:acme/demo; then
  echo 'repository without push access unexpectedly passed ownership gate' >&2
  exit 1
fi

before="$TMP/before"
calls="$TMP/calls"
dispatch_id="chain-0123456789abcdef0123456789abcdef"

grep -Fq 'target:' "$RUNNER"
grep -Fq '_INPUT_TARGET: ${{ inputs.target }}' "$RUNNER"
grep -Fq 'var: "$chain_target"' "$CONFIG"
grep -Fq 'var: "$feature_pr"' "$CONFIG"
# The aeon-dispatch marker itself is a kept machine marker (matched by older runners).
# The skill writes the ID literally (a harness refuses a `${VAR:+...}` expansion),
# so the workflow has to put it in the prompt.
[ "$(grep -Fc '<!-- aeon-dispatch:CORRELATION_ID -->' "$ROOT/skills/feature/SKILL.md")" -eq 3 ]
grep -Fq 'Workflow correlation ID: $DIELCLOUD_DISPATCH_ID' "$ROOT/.github/workflows/diel-cloud.yml"

# A docs/lockfile/test-only early exit is still a completed review. Its GitHub
# body must carry the same SHA-bound receipt the chain verifies; otherwise a
# fluent "no blockers" sentence can make the child green while the chain has no
# deterministic routing input.
TRIVIAL_CONTRACT=$(sed -n '/For trivial-PR early-exits/,/\*\*Fallback/p' "$REVIEW_SKILL")
if ! grep -Fq 'approve-ready receipt' <<<"$TRIVIAL_CONTRACT" ||
   ! grep -Fq 'A trivial PR is reviewed, not skipped' <<<"$TRIVIAL_CONTRACT"; then
  echo 'trivial review can still exit without the required receipt' >&2
  exit 1
fi

[ "$(bash "$CHECK" validate-target external:acme/demo#7)" = 'acme/demo' ]
TEST_GH_CALLS="$calls" TEST_GH_SCENARIO=one PATH="$TMP/bin:$PATH" bash "$CHECK" snapshot external:acme/demo > "$before"
[ "$(TEST_GH_CALLS="$calls" TEST_GH_SCENARIO=one DEV_LOOP_PR_VERIFY_ATTEMPTS=1 PATH="$TMP/bin:$PATH" bash "$CHECK" verify-new-pr external:acme/demo "$before" "$dispatch_id")" = 'acme/demo#42' ]

printf '0\n' > "$calls"
TEST_GH_CALLS="$calls" TEST_GH_SCENARIO=empty PATH="$TMP/bin:$PATH" bash "$CHECK" snapshot external:acme/demo > "$before"
[ ! -s "$before" ]
[ "$(TEST_GH_CALLS="$calls" TEST_GH_SCENARIO=empty DEV_LOOP_PR_VERIFY_ATTEMPTS=1 PATH="$TMP/bin:$PATH" bash "$CHECK" verify-new-pr external:acme/demo "$before" "$dispatch_id")" = 'acme/demo#42' ]

printf '0\n' > "$calls"
TEST_GH_CALLS="$calls" TEST_GH_SCENARIO=none PATH="$TMP/bin:$PATH" bash "$CHECK" snapshot external:acme/demo > "$before"
if TEST_GH_CALLS="$calls" TEST_GH_SCENARIO=none DEV_LOOP_PR_VERIFY_ATTEMPTS=1 PATH="$TMP/bin:$PATH" bash "$CHECK" verify-new-pr external:acme/demo "$before" "$dispatch_id"; then
  echo 'no-op unexpectedly produced a PR handoff' >&2
  exit 1
else
  [ "$?" -eq 3 ]
fi

printf '0\n' > "$calls"
TEST_GH_CALLS="$calls" TEST_GH_SCENARIO=many PATH="$TMP/bin:$PATH" bash "$CHECK" snapshot external:acme/demo > "$before"
if TEST_GH_CALLS="$calls" TEST_GH_SCENARIO=many DEV_LOOP_PR_VERIFY_ATTEMPTS=1 PATH="$TMP/bin:$PATH" bash "$CHECK" verify-new-pr external:acme/demo "$before" "$dispatch_id"; then
  echo 'ambiguous handoff unexpectedly verified' >&2
  exit 1
fi

printf '0\n' > "$calls"
TEST_GH_CALLS="$calls" TEST_GH_SCENARIO=wrong-actor PATH="$TMP/bin:$PATH" bash "$CHECK" snapshot external:acme/demo > "$before"
if TEST_GH_CALLS="$calls" TEST_GH_SCENARIO=wrong-actor DEV_LOOP_PR_VERIFY_ATTEMPTS=1 PATH="$TMP/bin:$PATH" bash "$CHECK" verify-new-pr external:acme/demo "$before" "$dispatch_id"; then
  echo 'wrong-actor handoff unexpectedly verified' >&2
  exit 1
fi

printf '0\n' > "$calls"
TEST_GH_CALLS="$calls" TEST_GH_SCENARIO=concurrent-other PATH="$TMP/bin:$PATH" bash "$CHECK" snapshot external:acme/demo > "$before"
[ "$(TEST_GH_CALLS="$calls" TEST_GH_SCENARIO=concurrent-other DEV_LOOP_PR_VERIFY_ATTEMPTS=1 PATH="$TMP/bin:$PATH" bash "$CHECK" verify-new-pr external:acme/demo "$before" "$dispatch_id")" = 'acme/demo#42' ]

printf '0\n' > "$calls"
TEST_GH_CALLS="$calls" TEST_GH_SCENARIO=concurrent-same-actor PATH="$TMP/bin:$PATH" bash "$CHECK" snapshot external:acme/demo > "$before"
if TEST_GH_CALLS="$calls" TEST_GH_SCENARIO=concurrent-same-actor DEV_LOOP_PR_VERIFY_ATTEMPTS=1 PATH="$TMP/bin:$PATH" bash "$CHECK" verify-new-pr external:acme/demo "$before" "$dispatch_id"; then
  echo 'unmarked same-actor impostor unexpectedly verified' >&2
  exit 1
else
  [ "$?" -eq 3 ]
fi

if bash "$CHECK" validate-target watched; then
  echo 'implicit watched target unexpectedly validated' >&2
  exit 1
fi

# An App installation token cannot read /user. The handoff still has to find
# the PR the App bot opened, and the 403 body must never become the author.
printf '0\n' > "$calls"
TEST_GH_CALLS="$calls" TEST_GH_SCENARIO=one PATH="$TMP/bin:$PATH" bash "$CHECK" snapshot external:acme/demo > "$before"
app_out="$TMP/app-out"
if ! TEST_USER_CODE=403 TEST_AUTH_LOGIN='ukiyo-runner-bot[bot]' TEST_GH_CALLS="$calls" TEST_GH_SCENARIO=app-bot DEV_LOOP_PR_VERIFY_ATTEMPTS=1 PATH="$TMP/bin:$PATH" bash "$CHECK" verify-new-pr external:acme/demo "$before" "$dispatch_id" > "$app_out"; then
  echo 'app-token handoff failed to find the bot PR' >&2
  exit 1
fi
[ "$(cat "$app_out")" = 'acme/demo#42' ]
if grep -q 'Resource not accessible' "$app_out"; then
  echo 'the /user error body leaked into the handoff result' >&2
  exit 1
fi

echo 'dev-loop handoff tests passed'
