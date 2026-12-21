#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
. "$ROOT/scripts/tests/lib/runner-paths.sh"
WORKFLOW="$(runner_workflow "$ROOT")"

choices=$(awk '
  /^      harness:$/ { in_harness=1; next }
  in_harness && /^      var:$/ { exit }
  in_harness && /^          - / { sub(/^          - /, ""); print }
' "$WORKFLOW")

if ! grep -qx 'fx' <<<"$choices"; then
  echo 'workflow_dispatch harness choices omit fx' >&2
  exit 1
fi

python3 - "$WORKFLOW" "$ROOT" <<'PY'
import sys

import yaml

workflow = yaml.safe_load(open(sys.argv[1], encoding="utf-8"))
run_script = open(f"{sys.argv[2]}/scripts/run-skill.sh", encoding="utf-8").read()
for job_name, job in workflow.get("jobs", {}).items():
    for step in job.get("steps", []):
        run = step.get("run") if isinstance(step, dict) else None
        # Guard raised 20500 -> 20850 for the app-token classic-PAT escape hatch,
        # restored to 20500 after the Run step body moved to scripts/run-skill.sh:
        # the inline run: scalars are all small now, so this guards the remaining
        # inline steps with headroom under the 21000 hard limit.
        if isinstance(run, str) and len(run) > 20_500:
            name = step.get("name", "unnamed")
            raise SystemExit(
                f"workflow run expression too large: {job_name}/{name} "
                f"is {len(run)} characters (limit 21000, guard 20500)"
            )

# Both harness invocations in scripts/run-skill.sh (the Run step body, executed via
# `bash <(git show "$GITHUB_SHA:scripts/run-skill.sh")`) must stream stderr live
# through tee WITHOUT masking the harness exit code: the script runs under
# bash -e with NO global pipefail, so each capture needs a subshell-local
# `set -o pipefail` plus the fd swap (2>&1 to tee, 1>&3 to the stdout capture).
# A plain `| tee` returns tee's 0.
run_text = run_script  # the harness-call guards below read the extracted Run body
if "2>/tmp/harness-stderr.txt" in run_text:
    raise SystemExit("run-skill.sh still redirects stderr to a file with no live stream")
for marker in ('bash "$RH" claude', 'bash "$RH" "$HARNESS"'):
    i = run_text.find(marker)
    if i < 0:
        raise SystemExit(f"Run invocation missing: {marker}")
    before, after = run_text[max(0, i - 400):i], run_text[i:i + 400]
    if "set -o pipefail" not in before:
        raise SystemExit(f"{marker}: capture lacks subshell-local set -o pipefail (tee would mask failures)")
    if "2>&1 1>&3" not in after or "tee /tmp/harness-stderr.txt" not in after:
        raise SystemExit(f"{marker}: stderr is not fd-swapped through tee")
PY

echo 'workflow harness choice tests passed'
