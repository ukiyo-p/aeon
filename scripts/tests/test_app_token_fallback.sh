#!/usr/bin/env bash
# The "Mint app token" / "Resolve GitHub token" steps of aeon.yml gate GitHub App
# mode on the GH_APP_ID secret: set => the run job authenticates through a 1-hour
# installation token (AEON_GH_TOKEN); unset => the resolver chain degrades to
# today's GH_GLOBAL || GITHUB_TOKEN byte-for-byte. Pins the step order, the mint
# gate + SHA-pinned uses + inputs, the resolver chain, the five consumer swaps,
# the deliberate GH_GLOBAL survivors (secrets-writeback step + ALL_SECRETS blob —
# the App secrets must NEVER appear there), the classic-PAT escape hatch position
# inside the Run step, the shadow unset mirror, and the push-error redaction of
# AEON_GH_TOKEN. Extracts steps with python3+PyYAML (like test_workflow_harness_choices.sh);
# SKIPs when unavailable.
# Run:  bash scripts/tests/test_app_token_fallback.sh
set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WF="$REPO/.github/workflows/aeon.yml"
RPS="$REPO/scripts/resolve-riva-capabilities.sh"
GPR="$REPO/scripts/git-push-retry.sh"

if ! python3 -c 'import yaml' 2>/dev/null; then
  echo "SKIP - needs python3+PyYAML"; exit 0
fi

pass=0; fail=0
ok()  { pass=$((pass+1)); echo "ok   - $1"; }
bad() { fail=$((fail+1)); echo "FAIL - $1"; }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# --- workflow structure (PyYAML) ---------------------------------------------
python3 - "$WF" "$TMP" <<'PY' > "$TMP/checks.out" 2>&1
import re, sys, yaml

wf = yaml.safe_load(open(sys.argv[1], encoding="utf-8"))
tmp = sys.argv[2]
steps = wf["jobs"]["run"]["steps"]
names = [s.get("name") for s in steps if isinstance(s, dict)]

def emit(label, good):
    print(("PASS " if good else "FAIL ") + label)

def step(name):
    return next(s for s in steps if isinstance(s, dict) and s.get("name") == name)

# 1. step order: Mint, Resolve, then the pre-existing first step.
emit("steps[0] is 'Mint app token'",
     names[0] == "Mint app token" and steps[0].get("id") == "app-token")
emit("steps[1] is 'Resolve GitHub token'", names[1] == "Resolve GitHub token")
emit("both precede 'Early checkout'",
     names[2] == "Early checkout" and names[3] == "Determine skill")

# 2. mint gate + inputs (the SHA-pin + '# v' comment is grep-checked by bash).
mint = steps[0]
emit("mint if: gates on GH_APP_ID", "secrets.GH_APP_ID != ''" in str(mint.get("if", "")))
emit("mint uses pinned action",
     re.match(r"^actions/create-github-app-token@[0-9a-f]{40}$", str(mint.get("uses", ""))))
withm = mint.get("with") or {}
emit("mint with: app-id", withm.get("app-id") == "${{ secrets.GH_APP_ID }}")
emit("mint with: private-key", withm.get("private-key") == "${{ secrets.GH_APP_PRIVATE_KEY }}")
emit("mint has no continue-on-error", mint.get("continue-on-error") is not True)

# 3. resolver chain writes GITHUB_ENV.
want = 'AEON_GH_TOKEN=${{ steps.app-token.outputs.token || secrets.GH_GLOBAL || secrets.GITHUB_TOKEN }}'
writer = step("Resolve GitHub token").get("run", "")
emit("writer has full fallback chain", want in writer)
emit('writer appends to "$GITHUB_ENV"', '>> "$GITHUB_ENV"' in writer)

# 4. consumers use env.AEON_GH_TOKEN, never secrets.GH_GLOBAL.
def envval(name, key, attr="env"):
    return str((step(name).get(attr) or {}).get(key, ""))
consumers = [
    ("Early checkout", "token", "with"), ("Checkout repo", "token", "with"),
    ("Run", "GITHUB_TOKEN", "env"), ("Run", "GH_TOKEN", "env"),
    ("Lock git config", "AEON_GIT_TOKEN", "env"),
    ("Send pending notifications", "GITHUB_TOKEN", "env"),
]
for name, key, attr in consumers:
    v = envval(name, key, attr)
    emit(f"{name}/{key} uses env.AEON_GH_TOKEN",
         "env.AEON_GH_TOKEN" in v and "secrets.GH_GLOBAL" not in v)

# 5. secrets-writeback step stays on the PAT (App tokens cannot write secrets).
emit("Install harness CLI keeps GH_GLOBAL bind",
     step("Install harness CLI")["env"].get("GH_GLOBAL") == "${{ secrets.GH_GLOBAL }}")

# 6. ALL_SECRETS blob: PAT yes, both App secrets never.
blob = step("Run")["env"]["ALL_SECRETS"]
emit("ALL_SECRETS keeps GH_GLOBAL", '"GH_GLOBAL"' in blob)
emit("ALL_SECRETS excludes app secrets",
     "GH_APP_ID" not in blob and "GH_APP_PRIVATE_KEY" not in blob)

# 7. Run step text: escape hatch after the requires-loop and after the shadow unset.
run_text = step("Run")["run"]
hatch = 'if [ -n "${GH_GLOBAL:-}" ]; then export GITHUB_TOKEN="$GH_GLOBAL" GH_TOKEN="$GH_GLOBAL"; fi'
emit("escape hatch present", hatch in run_text)
emit("escape hatch after requires loop",
     run_text.index("done < <(bash scripts/skill_requires.sh") < run_text.index(hatch))
emit("escape hatch after shadow unset",
     run_text.index("unset ALL_SECRETS GH_GLOBAL") < run_text.index(hatch))
emit("shadow unset includes AEON_GH_TOKEN",
     "unset ALL_SECRETS GH_GLOBAL GH_TOKEN GITHUB_TOKEN AEON_GH_TOKEN" in run_text)
open(f"{tmp}/run-step.sh", "w", encoding="utf-8").write(
    re.sub(r"\$\{\{.*?\}\}", "EXPR", run_text, flags=re.S))  # ${{ }} is GH-side-substituted

# char guard sanity: the raise this change ships must stay under the hard limit.
emit("run step within 20850 guard", len(run_text) <= 20_850)
PY
while IFS= read -r line; do
  case "$line" in
    PASS\ *) ok  "${line#PASS }" ;;
    FAIL\ *) bad "${line#FAIL }" ;;
    *)       bad "checker: $line" ;;
  esac
done < "$TMP/checks.out"

grep -qE 'uses: actions/create-github-app-token@[0-9a-f]{40} # v[0-9]' "$WF" \
  && ok "mint uses is SHA-pinned with a # vX.Y comment" \
  || bad "mint uses is not SHA-pinned with a version comment"

# --- 7b. bash -n on the extracted Run text (expressions stubbed) --------------
bash -n "$TMP/run-step.sh" && ok "Run step text parses (bash -n)" || bad "Run step text failed bash -n"

# --- 8a. shadow unset mirrored in the sourced resolver -------------------------
grep -qE '^ *unset ALL_SECRETS GH_GLOBAL GH_TOKEN GITHUB_TOKEN AEON_GH_TOKEN' "$RPS" \
  && ok "resolve-riva-capabilities.sh unset covers AEON_GH_TOKEN" \
  || bad "resolver unset line missing AEON_GH_TOKEN"

# --- 8b. push-error redaction of AEON_GH_TOKEN ---------------------------------
awk '/^report_push_error\(\) \{/,/^\}/' "$GPR" > "$TMP/rpe.sh"
[ -s "$TMP/rpe.sh" ] || bad "could not extract report_push_error"
SECRET="supersecretvalue$$"
out="$(AEON_GH_TOKEN="$SECRET" SECRET="$SECRET" RPE="$TMP/rpe.sh" bash -c '
  source "$RPE"
  report_push_error "remote: push denied for token=$SECRET at https://x-access-tokn:$SECRET@github.com/o/r"
' 2>&1)" || true
if printf '%s' "$out" | grep -qF "$SECRET"; then
  bad "report_push_error leaked AEON_GH_TOKEN"
else
  ok "report_push_error redacts AEON_GH_TOKEN (*_TOKEN scan)"
fi

echo "---"
echo "PASS: $pass   FAIL: $fail"
[ "$fail" -eq 0 ]
