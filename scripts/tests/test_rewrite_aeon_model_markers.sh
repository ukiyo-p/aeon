#!/usr/bin/env bash
# Tests for scripts/rewrite-aeon-model-markers.sh.
# Run: bash scripts/tests/test_rewrite_aeon_model_markers.sh
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="$ROOT/scripts/rewrite-aeon-model-markers.sh"
pass=0; fail=0
ok() { pass=$((pass+1)); echo "ok   - $1"; }
bad() { fail=$((fail+1)); echo "FAIL - $1"; }
check() { if [ "$2" = 0 ]; then ok "$1"; else bad "$1 (out: ${out:-})"; fi; }

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
export STUB="$TMP/stub" WS="$TMP/ws"
mkdir -p "$TMP/bin" "$STUB" "$WS/skills/feature" "$WS/skills/pr-review" "$WS/memory/logs" "$TMP/pending/notify-queue"
cp "$ROOT/skills/feature/SKILL.md" "$WS/skills/feature/SKILL.md"
cp "$ROOT/skills/pr-review/SKILL.md" "$WS/skills/pr-review/SKILL.md"

cat > "$TMP/bin/gh" <<'GH'
#!/usr/bin/env bash
echo "$*" >> "$STUB/calls"
case "$1 $2" in
  "api user") echo '{"message":"Resource not accessible by integration"}'; exit 1 ;;
  "auth status") printf 'Logged in to github.com account runner[bot] (GH_TOKEN)\n- Active account: true\n' >&2 ;;
  "api -X")
    case "$3" in
      PATCH)
        [ -z "${FAIL_PATCH:-}" ] || exit 1
        key=$(tr '/' '_' <<<"$4")
        cp "$6" "$STUB/patch_$key" ;;
      POST)
        # ensure_label creates the name in the repo; the issue endpoint attaches it.
        if [[ "$4" == */issues/*/labels ]]; then
          printf '%s %s\n' "$4" "${6#labels\[\]=}" >> "$STUB/labelled"
        else
          printf '%s %s\n' "$4" "${6#name=}" >> "$STUB/created"
        fi ;;
      DELETE)
        printf '%s\n' "$4" >> "$STUB/deleted" ;;
    esac ;;
  api\ repos/*/actions/runs/*)
    [ "${GH_TOKEN:-}" = run-reader ] || exit 1
    echo 2026-12-28T10:00:00Z ;;
  api\ repos/*/issues/*/labels\?*)
    key=$(printf '%s' "$2" | sed -E 's#^repos/##; s#/issues/#_#; s#/labels\?.*##; s#/#_#g')
    f="$STUB/labels_$key"
    [ -f "$f" ] || exit 1
    cat "$f" ;;
  api\ repos/*/pulls\?*)
    repo=${2#repos/}; repo=${repo%%/pulls*}
    f="$STUB/list_$(tr '/' '_' <<<"$repo")"
    [ -f "$f" ] || exit 1
    cat "$f" ;;
  *) exit 1 ;;
esac
GH
chmod +x "$TMP/bin/gh"

pr() {  # pr NUMBER AUTHOR CREATED BODY
  jq -cn --argjson n "$1" --arg a "$2" --arg c "$3" --arg b "$4" \
    '{number:$n, user:{login:$a}, created_at:$c, body:$b}'
}
list() { jq -s . > "$STUB/list_$(tr '/' '_' <<<"$1")"; }
patched() { jq -r .body "$STUB/patch_repos_$1" 2>/dev/null; }
setlabels() { printf '%s\n' "$3" > "$STUB/labels_$(tr '/' '_' <<<"$1")_$2"; }
watched() { printf '# Watched Repos\n- ukiyo-p/ukiyo\n\n## Trusted Authors\n- app/runner\n' > "$WS/memory/watched-repos.md"; }
labelled() { grep -F "$1 $2" "$STUB/labelled" 2>/dev/null | head -1; }
deleted() { grep -F "$1" "$STUB/deleted" 2>/dev/null | head -1; }
NEW=2026-12-28T10:20:00Z
OLD=2026-12-27T10:20:00Z

reset() {
  rm -f "$STUB"/* "$TMP/pending/notify-queue"/* "$WS/memory/watched-repos.md" "$WS/memory/logs"/*
  : > "$STUB/calls"; : > "$TMP/result"
  list ukiyo-p/aeon </dev/null
}
run() {
  out=$(cd "$WS" && env -u GITHUB_SHA -u AEON_MARKER_SINCE PATH="$TMP/bin:$PATH" \
    GH_TOKEN=app RUN_READ_TOKEN=run-reader GITHUB_REPOSITORY=ukiyo-p/aeon GITHUB_RUN_ID=42 \
    SKILL_NAME="${SKILL:-feature}" DIELCLOUD_PENDING_DIR="$TMP/pending" AEON_MARKER_RESULT="$TMP/result" \
    bash "$SCRIPT" "$@" 2>&1)
  rc=$?
}
patches() { find "$STUB" -name 'patch_*' | wc -l | tr -d ' '; }

reset
printf '# Watched Repos\n- ukiyo-p/ukiyo\n\n## Trusted Authors\n- app/runner\n' > "$WS/memory/watched-repos.md"
{
  pr 9 'runner[bot]' "$NEW" $'summary\n\n<!-- aeon-model:auto -->\n'
  pr 8 'runner[bot]' "$OLD" '<!-- aeon-model:auto -->'
  pr 7 someone "$NEW" '<!-- aeon-model:auto -->'
  pr 6 'runner[bot]' "$NEW" '<!-- aeon-model:grok-4.6 -->'
  pr 5 'runner[bot]' "$NEW" 'no marker'
} | list ukiyo-p/ukiyo
run auto grok-4.7
{ [ "$rc" = 0 ] && [ "$(patched ukiyo-p_ukiyo_pulls_9)" = "$(printf "summary\n\n<!-- aeon-model:grok-4.7 -->")" ]; }; check "rewrites a watched cross-repo PR opened this run" $?
{ jq -e '.body | endswith("-->\n")' "$STUB/patch_repos_ukiyo-p_ukiyo_pulls_9" >/dev/null; }; check "keeps the trailing newline" $?
{ [ "$(patches)" = 1 ]; }; check "leaves older, foreign, concrete and unmarked PRs alone" $?
{ ! grep -q app/runner "$STUB/calls"; }; check "ignores the trusted-authors section" $?

reset
echo 'Opened https://github.com/acme/one/pull/3 and acme/two#4' > "$TMP/result"
jq -n '{body:"PR: https://github.com/acme/three/pull/5", link:""}' > "$TMP/pending/notify-queue/1.json"
echo '- see acme/four#6' > "$WS/memory/logs/$(date -u +%Y-%m-%d).md"
for r in one two three four; do pr 1 'runner[bot]' "$NEW" '<!-- aeon-model: auto -->' | list "acme/$r"; done
run auto deepseek/deepseek-v4.1-flash
{ [ "$(patches)" = 4 ]; }; check "finds repos named in the result, notifications and log" $?
{ [ "$(patched acme_one_pulls_1)" = "<!-- aeon-model:deepseek/deepseek-v4.1-flash -->" ]; }; check "writes model ids that contain a slash" $?

reset
pr 2 'runner[bot]' "$NEW" $'<!-- aeon-model:auto -->\n<!-- aeon-model:grok-4.6 -->' | list ukiyo-p/aeon
run auto grok-4.7
{ [ "$(patches)" = 0 ]; }; check "only the last marker counts" $?

reset
pr 2 'runner[bot]' "$NEW" '<!-- aeon-model:default -->' | list ukiyo-p/aeon
run default grok-4.7
{ [ "$(patched ukiyo-p_aeon_pulls_2)" = "<!-- aeon-model:grok-4.7 -->" ]; }; check "rewrites the default placeholder" $?

reset
run grok-4.7 grok-4.6
{ [ "$rc" = 0 ] && [ ! -s "$STUB/calls" ]; }; check "does nothing when the run asked for a concrete model" $?
run auto auto
{ [ "$rc" = 0 ] && [ ! -s "$STUB/calls" ]; }; check "leaves markers when no concrete model is known" $?
SKILL=pr-review run auto grok-4.7
{ [ "$rc" = 0 ] && [ ! -s "$STUB/calls" ]; }; check "skips skills that write no receipt" $?

reset
echo 'acme/missing#1' > "$TMP/result"
pr 2 'runner[bot]' "$NEW" '<!-- aeon-model:auto -->' | list ukiyo-p/aeon
FAIL_PATCH=1 run auto grok-4.7
{ [ "$rc" = 0 ] && grep -q "::warning::.*acme/missing" <<<"$out" && grep -q "::warning::.*could not update ukiyo-p/aeon#2" <<<"$out"; }; check "API failures are warnings, not errors" $?

reset
out=$(cd "$WS" && env -u GITHUB_SHA -u AEON_MARKER_SINCE -u RUN_READ_TOKEN PATH="$TMP/bin:$PATH" GH_TOKEN=app \
  GITHUB_REPOSITORY=ukiyo-p/aeon GITHUB_RUN_ID=42 SKILL_NAME=feature bash "$SCRIPT" auto grok-4.7 2>&1); rc=$?
{ [ "$rc" = 0 ] && grep -q "::warning::" <<<"$out" && ! grep -q pulls "$STUB/calls"; }; check "an unknown run start rewrites nothing" $?

# --- the handover:model: label is rewritten too ------------------------------
# The feature skill no longer stamps a body marker; it applies the label. A run
# on `auto` therefore has to move the placeholder label, not just the body.
reset
watched
pr 20 'runner[bot]' "$NEW" 'no marker, label only' | list ukiyo-p/ukiyo
setlabels ukiyo-p/ukiyo 20 'bug,handover:model:auto'
run auto grok-4.7
{ [ "$(labelled ukiyo-p/ukiyo/issues/20/labels handover:model:grok-4.7)" ]; }; check "replaces the auto model label" $?
{ [ "$(deleted repos/ukiyo-p/ukiyo/issues/20/labels/handover%3Amodel%3Aauto)" ]; }; check "retires the auto model label" $?
{ [ "$(deleted repos/ukiyo-p/ukiyo/labels/handover%3Amodel%3Agrok-4.7)" ] || [ "$(grep -F 'repos/ukiyo-p/ukiyo/labels -f name=handover:model:grok-4.7' "$STUB/calls")" ]; }; check "creates the label in the repo before using it" $?
{ [ "$(patches)" = 0 ]; }; check "leaves a body with no marker alone" $?

reset
watched
pr 21 'runner[bot]' "$NEW" 'no marker' | list ukiyo-p/ukiyo
setlabels ukiyo-p/ukiyo 21 'handover:model:grok-4.6'
run auto grok-4.7
{ [ -z "$(labelled ukiyo-p/ukiyo/issues/21/labels handover:model:grok-4.7)" ]; }; check "leaves a concrete model label alone" $?

reset
watched
pr 22 'runner[bot]' "$NEW" 'no marker' | list ukiyo-p/ukiyo
setlabels ukiyo-p/ukiyo 22 'HANDOVER:MODEL:AUTO'
run auto 'DeepSeek/DeepSeek-V4.1-Flash'
{ [ "$(labelled ukiyo-p/ukiyo/issues/22/labels handover:model:deepseek-deepseek-v4.1-flash)" ]; }; check "normalises the effective model to a label slug" $?

reset
watched
pr 23 'runner[bot]' "$NEW" $'summary\n\n<!-- aeon-model:auto -->' | list ukiyo-p/ukiyo
setlabels ukiyo-p/ukiyo 23 'handover:model:auto'
run auto grok-4.7
{ [ "$(patched ukiyo-p_ukiyo_pulls_23)" = "$(printf "summary\n\n<!-- aeon-model:grok-4.7 -->")" ]; }; check "migrates a legacy marker body" $?
{ [ "$(labelled ukiyo-p/ukiyo/issues/23/labels handover:model:grok-4.7)" ]; }; check "and records the label beside it" $?

reset
watched
pr 24 'someone' "$NEW" 'no marker' | list ukiyo-p/ukiyo
setlabels ukiyo-p/ukiyo 24 'handover:model:auto'
run auto grok-4.7
{ [ -z "$(labelled ukiyo-p/ukiyo/issues/24/labels handover:model:grok-4.7)" ]; }; check "does not relabel another author PR" $?

reset
watched
pr 25 'runner[bot]' "$NEW" 'no marker' | list ukiyo-p/ukiyo
run auto grok-4.7
{ [ "$(grep -c 'issues/25/labels' "$STUB/calls")" = 1 ]; }; check "tries the labels once per PR" $?
{ [ -z "$(labelled ukiyo-p/ukiyo/issues/25/labels handover:model:grok-4.7)" ]; }; check "an unreadable label set is skipped, not guessed" $?

for wf in diel-cloud.yml aeon.yml; do
  # The rename shim only forwards a dispatch. The rewrite step lives on the runner.
  if [ "$wf" = aeon.yml ] && [ "$(head -1 "$ROOT/.github/workflows/$wf")" = "# diel-cloud: legacy dispatch shim" ]; then
    check "$wf shim has no rewrite step" 0
    continue
  fi
  out=$(python3 - "$ROOT/.github/workflows/$wf" <<'PY'
import sys, yaml
steps = [s for j in yaml.safe_load(open(sys.argv[1]))["jobs"].values() for s in j.get("steps", [])]
names = [s.get("name") for s in steps]
s = steps[names.index("Rewrite aeon-model markers")]
assert names.index("Rewrite aeon-model markers") > names.index("Lock git config")
assert "SKILL_MODEL_REQUESTED == 'auto'" in s["if"] and s["continue-on-error"] is True
assert s["env"]["EFFECTIVE_MODEL"] == "${{ steps.run.outputs.SKILL_MODEL }}"
assert s["env"]["REQUESTED_MODEL"] == "${{ steps.run.outputs.SKILL_MODEL_REQUESTED }}"
assert s["env"]["GH_TOKEN"] == "${{ env.AEON_GH_TOKEN }}"
assert 'git show "$GITHUB_SHA:scripts/rewrite-aeon-model-markers.sh"' in s["run"]
print("wired")
PY
  )
  { [ "$out" = wired ]; }; check "$wf rewrites markers after the run" $?
done

echo "rewrite-aeon-model-markers: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
