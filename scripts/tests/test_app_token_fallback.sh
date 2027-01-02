#!/usr/bin/env bash
# The "Check app mode" / "Mint app token" / "Resolve GitHub token" steps of
# .github/workflows/diel-cloud.yml gate GitHub App mode on the
# GH_RUNNER_CLIENT_ID secret, on main (via an app-check step output, since the
# secrets context is unavailable in step-level if:): set => the run job
# authenticates through a 1-hour installation token (AEON_GH_TOKEN) minted by
# workload federation, without a private key; otherwise the resolver chain
# degrades to GH_GLOBAL || GITHUB_TOKEN. Pins the step order, the app-check
# script, the mint gate + SHA-pinned uses + inputs, a regression guard against
# secrets.* in any step-level if:, the resolver chain, the consumer swaps, the
# deliberate GH_GLOBAL survivors (secrets-writeback step + ALL_SECRETS blob - the
# App secrets must NEVER appear there), the classic-PAT escape hatch position
# inside the Run body, the shadow unset mirror, and the push-error redaction of
# AEON_GH_TOKEN. Extracts steps with python3+PyYAML; SKIPs when unavailable.
# Run:  bash scripts/tests/test_app_token_fallback.sh
set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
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
  python3 - "$wf" "$TMP" "$label" <<'PY' > "$TMP/checks.out" 2>&1
import json, os, re, subprocess, sys, yaml

wf_path, tmp, label = sys.argv[1:4]
wf = yaml.safe_load(open(wf_path, encoding="utf-8"))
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
emit("check binds secrets.GH_RUNNER_CLIENT_ID via env",
     (check.get("env") or {}) == {"GH_RUNNER_CLIENT_ID": "${{ secrets.GH_RUNNER_CLIENT_ID }}"})

def enabled(client_id, ref="refs/heads/main", file="diel-cloud.yml"):
    out = f"{tmp}/app-check.out"
    open(out, "w").close()
    subprocess.run(["bash", "-eo", "pipefail", "-c", check["run"]], check=True, env={
        "PATH": os.environ["PATH"], "GITHUB_OUTPUT": out, "GH_RUNNER_CLIENT_ID": client_id,
        "GITHUB_REF": ref, "GITHUB_WORKFLOW_REF": f"o/r/.github/workflows/{file}@{ref}"})
    return open(out).read().strip()

emit("app mode on for diel-cloud.yml on main", enabled("Iv23x") == "enabled=true")
emit("app mode off without a client id", enabled("") == "enabled=false")
emit("app mode off on another branch", enabled("Iv23x", ref="refs/heads/topic") == "enabled=false")
emit("app mode off when another workflow calls this one",
     enabled("Iv23x", file="aeon.yml") == "enabled=false")

mint = steps[1]
emit("mint if: gates on app-check output",
     str(mint.get("if", "")).strip() == "steps.app-check.outputs.enabled == 'true'")
emit("mint uses pinned action",
     re.match(r"^actions/create-github-app-token@[0-9a-f]{40}$", str(mint.get("uses", ""))))
emit("mint takes the client id and repo owner, no private key",
     mint.get("with") == {"client-id": "${{ secrets.GH_RUNNER_CLIENT_ID }}",
                          "owner": "${{ github.repository_owner }}"})
emit("mint has no continue-on-error", mint.get("continue-on-error") is not True)
emit("job can request an OIDC token", (wf.get("permissions") or {}).get("id-token") == "write")

# The review-only app: pr-review on main only, never able to fail the run, and
# its token reaches the Run step env and nothing else.
rcheck = step("Check reviewer app mode")

def reviewer(client_id="Iv23y", skill="pr-review", ref="refs/heads/main", file="diel-cloud.yml"):
    out = f"{tmp}/reviewer-check.out"
    open(out, "w").close()
    subprocess.run(["bash", "-eo", "pipefail", "-c", rcheck["run"]], check=True, env={
        "PATH": os.environ["PATH"], "GITHUB_OUTPUT": out, "GH_REVIEWER_CLIENT_ID": client_id,
        "SKILL": skill, "GITHUB_REF": ref,
        "GITHUB_WORKFLOW_REF": f"o/r/.github/workflows/{file}@{ref}"})
    return open(out).read().strip()

emit("reviewer app on for pr-review on main", reviewer() == "enabled=true")
emit("reviewer app off for every other skill", reviewer(skill="feature") == "enabled=false")
emit("reviewer app off without a client id", reviewer(client_id="") == "enabled=false")
emit("reviewer app off on another branch", reviewer(ref="refs/heads/topic") == "enabled=false")
emit("reviewer app off when another workflow calls this one", reviewer(file="aeon.yml") == "enabled=false")

rmint = step("Mint reviewer app token")
emit("reviewer mint is gated and cannot fail the run",
     rmint.get("if") == "steps.reviewer-check.outputs.enabled == 'true'"
     and rmint.get("continue-on-error") is True)
emit("reviewer mint can only write pull requests",
     rmint.get("with") == {"client-id": "${{ secrets.GH_REVIEWER_CLIENT_ID }}",
                           "owner": "${{ github.repository_owner }}",
                           "permission-pull-requests": "write"})
readers = [s.get("name") for s in steps if "steps.reviewer-token.outputs.token" in json.dumps(s)]
emit(f"only the Run step reads the reviewer token: {readers}", readers == ["Run"])
emit("Run env binds the reviewer token",
     step("Run")["env"].get("AEON_REVIEWER_TOKEN") == "${{ steps.reviewer-token.outputs.token }}")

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

consumers = [
    ("Early checkout", "token", "with"), ("Checkout repo", "token", "with"),
    ("Run", "GITHUB_TOKEN", "env"), ("Run", "GH_TOKEN", "env"),
    ("Lock git config", "DIELCLOUD_GIT_TOKEN", "env"),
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
     not any(n in blob for n in ("GH_RUNNER_CLIENT_ID", "GH_REVIEWER_CLIENT_ID",
                                 "GH_SIGNER_CLIENT_ID")))
emit("Run env still binds XAI_API_KEY",
     step("Run")["env"].get("XAI_API_KEY") == "${{ secrets.XAI_API_KEY }}")

# Two env-bound skill-name expressions remain in the inline body; the hatch and
# shadow unset have to live in this scalar, and the harness-choice guard fails
# the lane above 20500 characters.
run_text = step("Run")["run"]
emit("inline Run stays within the 20500 guard", len(run_text) <= 20_500)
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

check_runner "$REPO/.github/workflows/diel-cloud.yml" "diel-cloud.yml"

# --- no workflow reads the retired app id or private key -------------------
if grep -rqE 'secrets\.(GH_APP_ID|GH_APP_PRIVATE_KEY)' "$REPO/.github/workflows"; then
  bad "a workflow still reads GH_APP_ID or GH_APP_PRIVATE_KEY"
else
  ok "no workflow reads GH_APP_ID or GH_APP_PRIVATE_KEY"
fi

# The signer can push past main's ruleset, so the model's workflow never reads it.
if grep -q 'GH_SIGNER_CLIENT_ID' "$REPO/.github/workflows/diel-cloud.yml"; then
  bad "diel-cloud.yml reads the signing app's client id"
else
  ok "diel-cloud.yml never reads the signing app's client id"
fi

# --- the OKF certify workflow runs on main and never touches PR code --------
OKF="$REPO/.github/workflows/okf-review-metadata.yml"
if [ -f "$OKF" ]; then
  if python3 - "$OKF" <<'PY'
import sys, yaml
wf = yaml.safe_load(open(sys.argv[1], encoding="utf-8"))
job = wf["jobs"]["certify"]
on = wf.get("on", wf.get(True))
checkouts = [s for s in job["steps"] if str(s.get("uses", "")).startswith("actions/checkout@")]
mint = next(s for s in job["steps"] if s.get("id") == "app-token")
ok = (list(on) == ["push"] and on["push"].get("branches") == ["main"]
      and [s["with"].get("ref") for s in checkouts] == ["main"]
      and job["permissions"].get("id-token") == "write"
      and mint["with"].get("client-id") == "${{ secrets.GH_SIGNER_CLIENT_ID }}"
      and "private-key" not in mint["with"])
sys.exit(0 if ok else 1)
PY
  then
    ok "OKF certify mints by federation, on pushes to main, checking out main only"
  else
    bad "OKF certify trigger, checkout or mint changed"
  fi
fi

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
