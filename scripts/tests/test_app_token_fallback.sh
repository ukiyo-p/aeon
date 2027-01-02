#!/usr/bin/env bash
# The "Check app mode" / "Mint app token" / "Resolve GitHub token" steps of the
# skill runners gate GitHub App mode on the GH_APP_ID secret (via an app-check
# step output, since the secrets context is unavailable in step-level if:): set
# => the run job authenticates through a 1-hour installation token
# (AEON_GH_TOKEN); unset => the resolver chain degrades to GH_GLOBAL ||
# GITHUB_TOKEN. Pins, on every runner this instance ships
# (.github/workflows/diel-cloud.yml, and a kept full aeon.yml): the step order,
# the mint gate + SHA-pinned uses + inputs, the app-check bind, a regression
# guard against secrets.* in any step-level if:, the resolver chain, the consumer
# swaps, the deliberate GH_GLOBAL survivors (secrets-writeback step + ALL_SECRETS
# blob - the App secrets must NEVER appear there), the classic-PAT escape hatch
# position inside the Run body, the shadow unset mirror, and the push-error
# redaction of AEON_GH_TOKEN. aeon.yml runs scripts/run-skill.sh; diel-cloud.yml
# keeps that body inline. Extracts steps with python3+PyYAML; SKIPs when unavailable.
# Run:  bash scripts/tests/test_app_token_fallback.sh
set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SK="$REPO/scripts/run-skill.sh"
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

check_runner() {
  local wf="$1" label="$2"
  python3 - "$wf" "$TMP" "$SK" "$label" <<'PY' > "$TMP/checks.out" 2>&1
import json, re, sys, yaml

wf_path, tmp, script_path, label = sys.argv[1:5]
wf = yaml.safe_load(open(wf_path, encoding="utf-8"))
script_text = open(script_path, encoding="utf-8").read()
steps = wf["jobs"]["run"]["steps"]
names = [s.get("name") for s in steps if isinstance(s, dict)]

def emit(text, good):
    print(("PASS " if good else "FAIL ") + f"{label}: {text}")

def step(name):
    return next(s for s in steps if isinstance(s, dict) and s.get("name") == name)

emit("steps[0] is 'Check app mode'",
     names[0] == "Check app mode" and steps[0].get("id") == "app-check")
emit("steps[1] is 'Mint app token'",
     names[1] == "Mint app token" and steps[1].get("id") == "app-token")
emit("steps[2] is 'Resolve GitHub token'", names[2] == "Resolve GitHub token")
emit("all precede 'Early checkout'",
     names[3] == "Early checkout" and names[4] == "Determine skill")

check = steps[0]
emit("check binds secrets.GH_APP_ID via env",
     (check.get("env") or {}).get("GH_APP_ID") == "${{ secrets.GH_APP_ID }}")
emit("check writes enabled output to $GITHUB_OUTPUT",
     'enabled=true' in str(check.get("run", "")) and '>> "$GITHUB_OUTPUT"' in str(check.get("run", "")))

mint = steps[1]
emit("mint if: gates on app-check output",
     str(mint.get("if", "")).strip() == "steps.app-check.outputs.enabled == 'true'")
emit("mint uses pinned action",
     re.match(r"^actions/create-github-app-token@[0-9a-f]{40}$", str(mint.get("uses", ""))))
withm = mint.get("with") or {}
emit("mint with: app-id", withm.get("app-id") == "${{ secrets.GH_APP_ID }}")
emit("mint with: private-key", withm.get("private-key") == "${{ secrets.GH_APP_PRIVATE_KEY }}")
emit("mint with: owner defaults to the repo owner (org)", withm.get("owner") == "${{ github.repository_owner }}")
emit("mint has no continue-on-error", mint.get("continue-on-error") is not True)

# The #163 mints are a no-op check: nothing may depend on them or fail with them.
# Only the live runner has them: a fork's kept full aeon.yml does not.
if label == "diel-cloud.yml":
    for who, sid in (("runner", "app-runner"), ("reviewer", "app-reviewer")):
        probe = step(f"Mint {who} app token (no-op)")
        secret = "${{ secrets.GH_%s_CLIENT_ID }}" % who.upper()
        emit(f"{who} no-op mint cannot fail the run", probe.get("continue-on-error") is True)
        emit(f"{who} no-op mint takes only a client id and metadata read",
             probe.get("with") == {"client-id": secret, "permission-metadata": "read"})
        emit(f"{who} no-op mint is gated on its secret check",
             probe.get("if") == f"steps.app-federation.outputs.{who} == 'true'")
        emit(f"{who} no-op token is never read",
             f"steps.{sid}.outputs.token" not in json.dumps(wf, default=str))
    emit("no-op mints run on main only",
         step("Check app federation secrets").get("if") == "github.ref == 'refs/heads/main'")

offenders = [
    f"{jid}#{s.get('name') or s.get('id') or i}"
    for jid, job in (wf.get("jobs") or {}).items()
    for i, s in enumerate(job.get("steps") or [])
    if isinstance(s, dict) and "secrets." in str(s.get("if", ""))
]
emit(f"no step-level if: references secrets.{'' if not offenders else ' -> ' + ', '.join(offenders)}",
     not offenders)

want = 'AEON_GH_TOKEN=${{ steps.app-token.outputs.token || secrets.GH_GLOBAL || secrets.GITHUB_TOKEN }}'
writer = step("Resolve GitHub token").get("run", "")
emit("writer has full fallback chain", want in writer)
emit('writer appends to "$GITHUB_ENV"', '>> "$GITHUB_ENV"' in writer)

def envval(name, key, attr="env"):
    return str((step(name).get(attr) or {}).get(key, ""))

# diel-cloud.yml's git-config guard reads DIELCLOUD_GIT_TOKEN; the kept
# aeon.yml runner still passes the legacy AEON_GIT_TOKEN name.
git_key = "DIELCLOUD_GIT_TOKEN" if label == "diel-cloud.yml" else "AEON_GIT_TOKEN"
consumers = [
    ("Early checkout", "token", "with"), ("Checkout repo", "token", "with"),
    ("Run", "GITHUB_TOKEN", "env"), ("Run", "GH_TOKEN", "env"),
    ("Lock git config", git_key, "env"),
    ("Send pending notifications", "GITHUB_TOKEN", "env"),
]
for name, key, attr in consumers:
    v = envval(name, key, attr)
    emit(f"{name}/{key} uses env.AEON_GH_TOKEN",
         "env.AEON_GH_TOKEN" in v and "secrets.GH_GLOBAL" not in v)

emit("Install harness CLI keeps GH_GLOBAL bind",
     step("Install harness CLI")["env"].get("GH_GLOBAL") == "${{ secrets.GH_GLOBAL }}")

blob = step("Run")["env"]["ALL_SECRETS"]
emit("ALL_SECRETS keeps GH_GLOBAL", '"GH_GLOBAL"' in blob)
emit("ALL_SECRETS excludes app secrets",
     "GH_APP_ID" not in blob and "GH_APP_PRIVATE_KEY" not in blob)
emit("Run env still binds XAI_API_KEY",
     step("Run")["env"].get("XAI_API_KEY") == "${{ secrets.XAI_API_KEY }}")

run_one = step("Run")["run"]
if "scripts/run-skill.sh" in run_one:
    emit("Run step run: has no inline ${{ expressions", "${{" not in run_one)
    emit('Run step runs scripts/run-skill.sh at GITHUB_SHA',
         'git show "$GITHUB_SHA:scripts/run-skill.sh"' in run_one)
    run_text = script_text
    emit("script reuses env SKILL_NAME (no leftover expressions)",
         'AEON_SKILL="$SKILL_NAME"' in run_text and "${{" not in run_text)
    emit("Run step env binds SKILL_NAME from the skill step output",
         str((step("Run").get("env") or {}).get("SKILL_NAME")) == "${{ steps.skill.outputs.name }}")
    emit("run step within 20850 guard", len(run_one) <= 20_850)
else:
    # Live runner keeps the body inline. Two env-bound skill-name expressions
    # remain; the hatch and shadow unset have to live in this scalar, and the
    # harness-choice guard fails the lane above 20500 characters.
    run_text = run_one
    emit("inline Run stays within the 20500 guard", len(run_one) <= 20_500)
    emit("inline Run still sources the Riva capability resolver",
         "source scripts/resolve-riva-capabilities.sh" in run_text)

hatch = 'if [ -n "${GH_GLOBAL:-}" ]; then export GITHUB_TOKEN="$GH_GLOBAL" GH_TOKEN="$GH_GLOBAL"; fi'
emit("escape hatch present", hatch in run_text)
emit("escape hatch after requires loop",
     run_text.index("done < <(bash scripts/skill_requires.sh") < run_text.index(hatch))
emit("escape hatch after shadow unset",
     run_text.index("unset ALL_SECRETS GH_GLOBAL") < run_text.index(hatch))
emit("shadow unset includes AEON_GH_TOKEN",
     "unset ALL_SECRETS GH_GLOBAL GH_TOKEN GITHUB_TOKEN AEON_GH_TOKEN" in run_text)

stubbed = re.sub(r"\$\{\{[^}]+\}\}", "STUB", run_text)
open(f"{tmp}/run-step.sh", "w", encoding="utf-8").write(stubbed)
PY
  while IFS= read -r line; do
    case "$line" in
      PASS\ *) ok  "${line#PASS }" ;;
      FAIL\ *) bad "${line#FAIL }" ;;
      *)       bad "$label checker: $line" ;;
    esac
  done < "$TMP/checks.out"

  grep -qE 'uses: actions/create-github-app-token@[0-9a-f]{40} # v[0-9]' "$wf" \
    && ok "$label: mint uses is SHA-pinned with a # vX.Y comment" \
    || bad "$label: mint uses is not SHA-pinned with a version comment"

  bash -n "$TMP/run-step.sh" && ok "$label: Run step text parses (bash -n)" \
    || bad "$label: Run step text failed bash -n"
}

runners=0
if [ -f "$REPO/.github/workflows/diel-cloud.yml" ]; then
  check_runner "$REPO/.github/workflows/diel-cloud.yml" "diel-cloud.yml"
  runners=$((runners+1))
fi
if [ -f "$REPO/.github/workflows/aeon.yml" ] && ! grep -q 'uses: ./.github/workflows/diel-cloud.yml' "$REPO/.github/workflows/aeon.yml"; then
  check_runner "$REPO/.github/workflows/aeon.yml" "aeon.yml"
  runners=$((runners+1))
fi
[ "$runners" -gt 0 ] || bad "no skill runner workflow found"

# --- shadow unset mirrored in the sourced resolver -------------------------
grep -qE '^ *unset ALL_SECRETS GH_GLOBAL GH_TOKEN GITHUB_TOKEN AEON_GH_TOKEN' "$RPS" \
  && ok "resolve-riva-capabilities.sh unset covers AEON_GH_TOKEN" \
  || bad "resolver unset line missing AEON_GH_TOKEN"

# --- push-error redaction of AEON_GH_TOKEN ---------------------------------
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
