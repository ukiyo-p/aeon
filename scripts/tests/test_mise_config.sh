#!/usr/bin/env bash
# Tests that .mise.toml stays a faithful mirror of the root package.json scripts and that
# every pinned toolchain version is a version CI actually uses. Run:
#   bash scripts/tests/test_mise_config.sh
#
# mise is optional in this repo: the point of the file is that `mise run <task>` does what
# `npm run <task>` does, and that a fresh clone lands on the same Node its CI lane uses.
# Both guarantees are checkable without installing mise, so they are checked here rather
# than left to whoever runs it first. A task that drifts from its npm script, or a pin that
# no CI job matches, is a local-dev environment that silently differs from the gate.
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 1
fail=0
pass() { echo "ok   - $1"; }
bad()  { echo "FAIL - $1"; fail=1; }

MISE_ROOT=".mise.toml"

# --- the file parses as TOML -------------------------------------------------------------
if command -v python3 >/dev/null 2>&1; then
  if python3 - "$MISE_ROOT" <<'PY'
import sys
try:
    import tomllib
except ModuleNotFoundError:
    sys.exit(3)
with open(sys.argv[1], "rb") as handle:
    tomllib.load(handle)
PY
  then
    pass "$MISE_ROOT parses as TOML"
  else
    rc=$?
    if [ "$rc" = 3 ]; then
      bad "python3 has no tomllib (needs 3.11+) - cannot validate $MISE_ROOT"
    else
      bad "$MISE_ROOT is not valid TOML"
    fi
  fi
else
  bad "python3 not found - cannot validate $MISE_ROOT"
fi

# --- every root script has a task, and every task names a real script --------------------
scripts=$(node -e 'process.stdout.write(Object.keys(require("./package.json").scripts).join("\n"))' 2>/dev/null)
if [ -z "$scripts" ]; then
  bad "could not read root package.json scripts with node"
else
  tasks=$(python3 - "$MISE_ROOT" <<'PY'
import sys
try:
    import tomllib
except ModuleNotFoundError:
    sys.exit(3)
with open(sys.argv[1], "rb") as handle:
    data = tomllib.load(handle)
for name in data.get("tasks", {}):
    print(name)
PY
)
  if [ -z "$tasks" ]; then
    bad "could not list [tasks] from $MISE_ROOT"
  else
    missing=""
    while IFS= read -r script; do
      [ -n "$script" ] || continue
      echo "$tasks" | grep -qxF "$script" || missing="$missing $script"
    done <<< "$scripts"
    if [ -z "$missing" ]; then
      pass "every package.json script has a mise task"
    else
      bad "no mise task for:$missing"
    fi

    extra=""
    while IFS= read -r task; do
      [ -n "$task" ] || continue
      echo "$scripts" | grep -qxF "$task" || extra="$extra $task"
    done <<< "$tasks"
    if [ -z "$extra" ]; then
      pass "no mise task names a script that does not exist"
    else
      bad "mise tasks with no matching npm script:$extra"
    fi
  fi
fi

# --- each task delegates to its npm script, so there is one source of command text -------
drift=$(python3 - "$MISE_ROOT" <<'PY'
import sys
try:
    import tomllib
except ModuleNotFoundError:
    sys.exit(3)
with open(sys.argv[1], "rb") as handle:
    data = tomllib.load(handle)
for name, task in data.get("tasks", {}).items():
    run = task.get("run") if isinstance(task, dict) else task
    if run != f"npm run {name}":
        print(name)
PY
)
if [ -n "$drift" ]; then
  bad "task does not delegate to \`npm run <name>\`:$(echo "$drift" | tr '\n' ' ')"
else
  pass "every task delegates to its npm script (no duplicated command text to drift)"
fi

# --- pinned node versions are versions CI actually installs ------------------------------
# Each mise config's node pin must appear as a node-version in .github/workflows/ci-apps.yml,
# which is the only place this repo states a Node version today.
for config in "$MISE_ROOT" apps/dashboard/.mise.toml apps/mcp-server/.mise.toml; do
  if [ ! -f "$config" ]; then
    bad "$config is missing"
    continue
  fi
  pin=$(grep -E '^[[:space:]]*node[[:space:]]*=' "$config" | head -1 | tr -d ' ' | cut -d'"' -f2)
  if [ -z "$pin" ]; then
    bad "$config declares no [tools] node version"
    continue
  fi
  if grep -qE "node-version:[[:space:]]*'?$pin'?" .github/workflows/ci-apps.yml; then
    pass "$config pins node $pin, which ci-apps.yml installs"
  else
    bad "$config pins node $pin, which no ci-apps.yml job uses"
  fi
done

# --- the dashboard and mcp-server pins match their own CI jobs ----------------------------
for app in dashboard mcp-server; do
  pin=$(grep -E '^[[:space:]]*node[[:space:]]*=' "apps/$app/.mise.toml" 2>/dev/null | head -1 | tr -d ' ' | cut -d'"' -f2)
  job=$(python3 - "$app" <<'PY'
import re
import sys
try:
    import yaml
except ModuleNotFoundError:
    sys.exit(3)
with open(".github/workflows/ci-apps.yml") as handle:
    wf = yaml.safe_load(handle)
job = wf.get("jobs", {}).get(sys.argv[1], {})
versions = {
    step["with"]["node-version"]
    for step in job.get("steps", [])
    if step.get("uses", "").startswith("actions/setup-node")
}
print(next(iter(versions)) if len(versions) == 1 else "")
PY
)
  if [ -z "$job" ]; then
    bad "could not read the $app job's node-version from ci-apps.yml"
  elif [ "$pin" = "$job" ]; then
    pass "apps/$app mise pin ($pin) equals its ci-apps.yml job pin"
  else
    bad "apps/$app pins node $pin in mise but $job in ci-apps.yml"
  fi
done

# --- local overrides are not committable --------------------------------------------------
if git check-ignore -q .mise.local.toml; then
  pass ".mise.local.toml is gitignored"
else
  bad ".mise.local.toml is not gitignored - a local override could be committed"
fi
if git check-ignore -q .env; then
  pass ".env (loaded by [env]) is gitignored"
else
  bad ".env is not gitignored, but $MISE_ROOT loads it"
fi

# --- npm stays the supported path ---------------------------------------------------------
if grep -q '"bootstrap"' package.json && grep -q '"format:check"' package.json; then
  pass "root package.json still carries the scripts mise mirrors"
else
  bad "root package.json lost a script that $MISE_ROOT mirrors"
fi

if [ "$fail" = 0 ]; then
  echo "PASS: mise config mirrors package.json and matches CI"
fi
exit "$fail"
