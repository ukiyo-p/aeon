#!/usr/bin/env bash
# ukiyo-p/aeon#72: after the aeon.yml -> diel-cloud.yml move, every reader named
# there still resolves the operator config under BOTH names. Behavioural for the
# two shell readers: the config block of the "Run chain" step in
# .github/workflows/chain-runner.yml and the one in scripts/run-skill.sh are
# extracted verbatim and run against temp checkouts, so a reader that drifts back
# to a literal file name fails here instead of in a scheduled run. The TypeScript
# reader is exercised by apps/mcp-server/test/config-path.test.mjs (ci-apps runs
# it); pinned below is that it still knows both names and opens the config only
# through configPath().
# Run: bash scripts/tests/test_config_name_readers.sh
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
CHAIN="$ROOT/.github/workflows/chain-runner.yml"
RUN_SH="$ROOT/scripts/run-skill.sh"
EXEC="$ROOT/apps/mcp-server/src/skill-executor.ts"
MCP_TEST="$ROOT/apps/mcp-server/test/config-path.test.mjs"

pass=0
fail=0
ok() { pass=$((pass + 1)); }
bad() {
  fail=$((fail + 1))
  printf 'FAIL: %s\n' "$1"
}
eq() {
  if [ "$2" = "$3" ]; then ok; else bad "$1 (want '$3', got '$2')"; fi
}

# between FILE START END: every line from the first one containing the literal
# START to the first later one containing the literal END, inclusive, with the
# step's indentation removed so the block runs as a script. Literal matching
# (index) keeps the anchors free of regex escaping.
between() {
  awk -v from="$2" -v to="$3" '
    !on && index($0, from) { on = 1 }
    on { line = $0; sub(/^[[:space:]]+/, "", line); print line }
    on && index(line, to) { exit }
  ' "$1"
}

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# CHAIN_BLOCK ends at the "./" strip so the reported config is the bare file name.
CHAIN_BLOCK=$(between "$CHAIN" '. scripts/lib/names.sh' '${CONFIG_FILE#./}')
RUN_BLOCK=$(between "$RUN_SH" '${CONFIG_FILE:-}' 'CONFIG_MODEL=')

# probe SCRIPT [NAME=VALUE...] : run an extracted block in the caller's directory
# and echo what it settled on (stderr rides along so a broken block is visible).
# The config-name environment is cleared first: a scheduled run exports
# CONFIG_FILE (and an operator may set DIELCLOUD_CONFIG / AEON_YML), and a reader
# that honours them must still be tested against a plain checkout.
probe() {
  local script="$1"
  shift
  (
    env -u CONFIG_FILE -u DIELCLOUD_CONFIG -u AEON_YML -u AEON_YML_PATH "$@" \
      bash "$script"
  ) 2>&1
}

field() { sed -n "s/^$2=//p" <<<"$1"; }

# A checkout under test needs only the resolver next to the config files.
new_checkout() {
  mkdir -p "$1/scripts/lib" "$1/.github/workflows"
  cp "$ROOT/scripts/lib/names.sh" "$1/scripts/lib/names.sh"
}

put_model() { printf 'model: %s\n' "$2" >"$1/$3"; }

# tail_probe FILE BLOCK : the extracted block plus the reads it is supposed to drive.
tail_probe() {
  {
    printf '%s\n' "$2"
    printf 'printf "config=%%s\\n" "${CONFIG_FILE#./}"\n'
    printf 'printf "runner=%%s\\n" "${RUNNER_WF:-}"\n'
    printf 'printf "model=%%s\\n" "${CONFIG_MODEL:-}"\n'
  } >"$1"
}

CHAIN_SCRIPT="$TMP/chain-config.sh"
RUN_SCRIPT="$TMP/run-config.sh"
tail_probe "$CHAIN_SCRIPT" "$CHAIN_BLOCK"
tail_probe "$RUN_SCRIPT" "$RUN_BLOCK"

# --- 0. the blocks were found -------------------------------------------------
if grep -qF 'dielcloud_config_path' <<<"$CHAIN_BLOCK"; then ok; else bad "chain-runner.yml: its config block no longer resolves through names.sh (or the anchor drifted)"; fi
if grep -qF 'dielcloud_config_path' <<<"$RUN_BLOCK"; then ok; else bad "run-skill.sh: its config block no longer resolves through names.sh (or the anchor drifted)"; fi

# --- 1. chain-runner's "Run chain" step ---------------------------------------
R="$TMP/chain-legacy"
new_checkout "$R"
put_model "$R" legacy-m aeon.yml
touch "$R/.github/workflows/diel-cloud.yml"
O=$(cd "$R" && probe "$CHAIN_SCRIPT")
eq "chain-runner: a legacy-only checkout reads aeon.yml" "$(field "$O" config)" "aeon.yml"
eq "chain-runner: a legacy-only checkout dispatches the renamed runner" "$(field "$O" runner)" "diel-cloud.yml"

R="$TMP/chain-both"
new_checkout "$R"
put_model "$R" legacy-m aeon.yml
put_model "$R" new-m diel-cloud.yml
touch "$R/.github/workflows/diel-cloud.yml"
O=$(cd "$R" && probe "$CHAIN_SCRIPT")
eq "chain-runner: legacy aeon.yml wins when both exist" "$(field "$O" config)" "aeon.yml"

R="$TMP/chain-new"
new_checkout "$R"
put_model "$R" new-m diel-cloud.yml
O=$(cd "$R" && probe "$CHAIN_SCRIPT")
eq "chain-runner: the renamed config when it is alone" "$(field "$O" config)" "diel-cloud.yml"
eq "chain-runner: a checkout without the renamed runner dispatches aeon.yml" "$(field "$O" runner)" "aeon.yml"

R="$TMP/chain-env"
new_checkout "$R"
put_model "$R" legacy-m aeon.yml
put_model "$R" new-m diel-cloud.yml
put_model "$R" env-m other.yml
O=$(cd "$R" && probe "$CHAIN_SCRIPT" DIELCLOUD_CONFIG=other.yml)
eq "chain-runner: DIELCLOUD_CONFIG overrides both names" "$(field "$O" config)" "other.yml"

# --- 2. scripts/run-skill.sh, the Run body of the kept aeon.yml runner --------
for layout in legacy both new; do
  R="$TMP/run-$layout"
  new_checkout "$R"
  if [ "$layout" != new ]; then put_model "$R" legacy-m aeon.yml; fi
  if [ "$layout" != legacy ]; then put_model "$R" new-m diel-cloud.yml; fi
  O=$(cd "$R" && probe "$RUN_SCRIPT")
  want_config=diel-cloud.yml
  want_model=new-m
  if [ "$layout" != new ]; then
    want_config=aeon.yml
    want_model=legacy-m
  fi
  eq "run-skill.sh: resolves the right config ($layout)" "$(field "$O" config)" "$want_config"
  eq "run-skill.sh: reads the model from the resolved file ($layout)" "$(field "$O" model)" "$want_model"
done

R="$TMP/run-passed"
new_checkout "$R"
put_model "$R" legacy-m aeon.yml
put_model "$R" new-m diel-cloud.yml
put_model "$R" passed-m custom.yml
O=$(cd "$R" && probe "$RUN_SCRIPT" CONFIG_FILE=custom.yml)
eq "run-skill.sh: a CONFIG_FILE passed by the workflow wins" "$(field "$O" config)" "custom.yml"
eq "run-skill.sh: and the model comes from that file" "$(field "$O" model)" "passed-m"

# --- 3. apps/mcp-server/src/skill-executor.ts ---------------------------------
if grep -qF 'join(repoRoot, "aeon.yml")' "$EXEC" &&
  grep -qF 'existsSync(legacy) ? legacy : join(repoRoot, "diel-cloud.yml")' "$EXEC"; then
  ok
else
  bad "skill-executor.ts no longer prefers aeon.yml over diel-cloud.yml"
fi
if grep -qF 'readFileSync(configPath(repoRoot)' "$EXEC"; then ok; else bad "skill-executor.ts opens a config without configPath()"; fi
if grep -qF 'configPath uses diel-cloud.yml when aeon.yml is gone' "$MCP_TEST" &&
  grep -qF 'configPath prefers a legacy aeon.yml while it exists' "$MCP_TEST"; then
  ok
else
  bad "config-path.test.mjs no longer covers both config names"
fi

echo "---"
echo "PASS: $pass   FAIL: $fail"
[ "$fail" -eq 0 ]
