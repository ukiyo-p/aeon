#!/usr/bin/env bash
# Tests for #112: the extracted hook scripts and the metadata.pre/post/cache
# declarations that replace the 15 per-skill conditional steps of the run workflow.
#
# Three things are checked, in order of how much they cost to get wrong:
#   1. Parity with the workflow. Every per-skill conditional step still in
#      diel-cloud.yml maps to a declared hook or cache entry, and the count of
#      such steps is exactly the table below - so a new per-skill step added
#      later fails here until someone declares its hook. This is #112's own
#      acceptance criterion ("no behavior is silently dropped"), made mechanical.
#   2. The declarations are valid: paths match ADR-0001 D1/D6, the files exist and
#      are executable, and the cache attributes are the D2 set.
#   3. The five new scripts behave: self-guards, the skip output, the fail-closed
#      paths, and the checksum/arch pins. Run hermetically - no network, no apt,
#      no npm, by pointing PATH and $0 at stubs in a temp tree.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WORKFLOW="$ROOT/.github/workflows/diel-cloud.yml"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail=0
pass() { echo "ok   - $1"; }
bad() { echo "FAIL - $1"; fail=1; }

# Absolute, because two cases below run a script with an empty PATH to prove it
# fails closed - and `bash` itself has to survive that.
BASH_BIN="${BASH:-/bin/bash}"

# The 8 skills whose steps #112 extracts, and the legacy dispatch key each step
# matched. weekly-card is the one whose step keyed off the OLD name.
SKILLS=(memory-flush vuln-scanner sc-audit canister-audit deploy-uni-hook arc-studio remotion weekly-card)

# --- the parity table -------------------------------------------------------
# <step>|<skill-dir>|<kind>|<declared token that carries the step's body>
PARITY=(
  '10|memory-flush|pre|scripts/memory-flush-idle-gate.sh'
  '22|vuln-scanner|pre|scripts/install-foundry.sh'
  '23|vuln-scanner|pre|scripts/stage-vuln-scanner.sh'
  '24|sc-audit|pre|scripts/install-foundry.sh'
  '25|sc-audit|pre|scripts/stage-sc-audit.sh'
  '26|canister-audit|cache|~/.diel-cloud-canister/bin'
  '27|canister-audit|pre|scripts/stage-canister-audit.sh'
  '28|deploy-uni-hook|pre|scripts/install-foundry.sh'
  '29|deploy-uni-hook|pre|scripts/stage-deploy-uni-hook.sh'
  '30|arc-studio|cache|~/arc-studio-cli'
  '31|arc-studio|pre|scripts/stage-arc-studio.sh'
  '32|remotion|cache|skills/remotion/project/node_modules'
  '33|remotion|pre|scripts/stage-remotion.sh'
  '34|weekly-card|pre|scripts/stage-weekly-card-rasterizer.sh'
  '42|vuln-scanner|post|scripts/verify-vuln-scanner-evidence.sh'
)

# Reads a skill's frontmatter metadata block (the first --- fence).
fm_block() {
  awk '/^---$/{n++; next} n==1{print} n>1{exit}' "$ROOT/skills/$1/SKILL.md"
}

# declared <skill> <pre|post> -> the listed paths, in order
declared() {
  fm_block "$1" | awk -v k="$2" '
    $0 ~ "^  " k ":" { inlist = 1; next }
    inlist && /^    - / { sub(/^    - /, ""); print; next }
    inlist && /^  [A-Za-z]/ { exit }
  '
}

# cache_attr <skill> <attr> -> its scalar value under metadata.cache
cache_attr() {
  fm_block "$1" | awk -v a="$2" '
    /^  cache:/ { incache = 1; next }
    incache && /^    [A-Za-z][A-Za-z0-9_-]*:/ {
      line = $0; sub(/^    /, "", line)
      key = line; sub(/:.*/, "", key)
      val = line; sub(/^[^:]*:[ ]*/, "", val); gsub(/^"|"$/, "", val)
      if (key == a) print val
      next
    }
    incache && !/^    / { exit }
  '
}

echo "== 1. parity with the 15 conditional steps =="

# The steps are gone (#113): the table is what they did, and the hooks below are
# now the only thing that does it. No step may be conditioned on a skill again,
# and the generic steps must be there to run the declarations.
live_steps=$(grep -cE "^        if:.*steps\.skill(dir)?\.outputs\.(name|legacy|dir) ==" "$WORKFLOW" || true)
if [ "$live_steps" -eq 0 ]; then
  pass "diel-cloud.yml has no skill-conditioned step"
else
  bad "diel-cloud.yml has $live_steps skill-conditioned steps; declare a hook instead"
fi
for want in 'skill-hooks.sh cache "$SKILL_DIR"' 'skill-hooks.sh pre "$SKILL_DIR"' 'skill-hooks.sh" post "$SKILL_DIR"'; do
  grep -qF "$want" "$WORKFLOW" && pass "the workflow calls: $want" || bad "the workflow no longer calls: $want"
done
grep -qF 'git archive "$GITHUB_SHA"' "$WORKFLOW" \
  && pass "post hooks come from the starting commit, not the tree Run could edit" \
  || bad "post hooks must be read from GITHUB_SHA"
grep -qF "steps.skill_pre.outputs.skip != 'true'" "$WORKFLOW" \
  && pass "Run still honors a pre hook's skip" || bad "Run ignores skill_pre.outputs.skip"

for row in "${PARITY[@]}"; do
  IFS='|' read -r step skill kind token <<<"$row"
  case "$kind" in
    pre | post)
      if declared "$skill" "$kind" | grep -qxF "$token"; then
        pass "step $step ($skill/$kind) -> $token"
      else
        bad "step $step ($skill/$kind) is not declared: $token missing from metadata.$kind"
      fi
      ;;
    cache)
      if [ "$(cache_attr "$skill" paths)" = "$token" ]; then
        pass "step $step ($skill/cache) -> paths: $token"
      else
        bad "step $step ($skill/cache) not covered: metadata.cache.paths is '$(cache_attr "$skill" paths)', expected '$token'"
      fi
      ;;
  esac
done

# The three Foundry steps used an action that cached the toolchain itself. Dropping
# that cache would make every vuln-scanner/sc-audit/deploy run re-download ~130 MB,
# so each of the three declares the same prefix instead.
for skill in vuln-scanner sc-audit deploy-uni-hook; do
  if [ "$(cache_attr "$skill" paths)" = "~/.foundry" ]; then
    pass "$skill caches ~/.foundry (replaces the foundry action's internal cache)"
  else
    bad "$skill does not cache ~/.foundry - the action's implicit cache would be silently dropped"
  fi
done

echo "== 2. the declarations are valid =="

for skill in "${SKILLS[@]}"; do
  fm=$(fm_block "$skill")
  printf '%s\n' "$fm" | grep -qE '^  (pre|post|cache):' \
    && pass "$skill declares at least one hook surface" \
    || bad "$skill declares no hooks"
  # D1: repo-relative script paths only, no args, no inline shell, no expression.
  for kind in pre post; do
    while IFS= read -r p; do
      [ -n "$p" ] || continue
      if [[ "$p" =~ ^scripts/[a-zA-Z0-9_./-]+\.sh$ ]]; then
        pass "$skill/$kind path matches D1: $p"
      else
        bad "$skill/$kind path violates D1: $p"
      fi
      if [ -f "$ROOT/$p" ]; then
        pass "$skill/$kind script exists: $p"
      else
        bad "$skill/$kind script is missing from the checkout: $p"
      fi
      # skill-hooks.sh runs a hook as `bash "$script" "$dir"`, so what a hook needs
      # is to be readable and to name bash - not to carry the exec bit. (Four of the
      # five existing stage scripts are 100755 and one is 100644; the runner does not
      # care, and #112 is not the place to churn modes.)
      if [ -r "$ROOT/$p" ] && head -1 "$ROOT/$p" | grep -qE '^#!/usr/bin/env bash$'; then
        pass "$skill/$kind script is a readable bash hook: $p"
      else
        bad "$skill/$kind script is not a readable bash hook: $p"
      fi
    done < <(declared "$skill" "$kind")
  done
  # D2: the cache attribute set is exactly paths/salt/key-file/restore-keys.
  if printf '%s\n' "$fm" | grep -qE '^  cache:'; then
    while IFS= read -r key; do
      case "$key" in
        paths | salt | key-file | restore-keys) pass "$skill cache key '$key' is in the D2 set" ;;
        *) bad "$skill cache key '$key' is not a D2 attribute" ;;
      esac
    done < <(printf '%s\n' "$fm" | awk '/^  cache:/{f=1;next} f&&/^    [A-Za-z][A-Za-z0-9_-]*:/{k=$0;sub(/^    /,"",k);sub(/:.*/,"",k);print k} f&&!/^    /{exit}')
    [ -n "$(cache_attr "$skill" paths)" ] \
      && pass "$skill cache has a path" \
      || bad "$skill cache declares no paths"
    [ -z "$(cache_attr "$skill" key-file)" ] || [ -f "$ROOT/$(cache_attr "$skill" key-file)" ] \
      && pass "$skill cache key-file resolves" \
      || bad "$skill cache key-file is missing from the checkout"
  fi
done

# restore-keys is opt-in and only remotion wants it (ADR-0001 D2 rejects the rest:
# an older install is the wrong binary for canister-audit and arc-studio).
for skill in "${SKILLS[@]}"; do
  printf '%s\n' "$(fm_block "$skill")" | grep -qE '^  cache:' || continue
  rk=$(cache_attr "$skill" restore-keys)
  if [ "$skill" = "remotion" ]; then
    [ "$rk" = "true" ] && pass "remotion opts into restore-keys" || bad "remotion must set restore-keys: \"true\""
  else
    [ -z "$rk" ] && pass "$skill omits restore-keys (an older install is the wrong binary)" \
      || bad "$skill must not set restore-keys (got '$rk')"
  fi
done

echo "== 3. the extracted scripts behave =="

# --- memory-flush-idle-gate.sh: the skip output is the whole point ------------
G="$TMP/gate"; mkdir -p "$G/scripts"
cp "$ROOT/scripts/memory-flush-idle-gate.sh" "$G/scripts/"
printf 'import sys\nsys.exit(0)\n' >"$G/scripts/memory_prep.py"
out="$G/out"; : >"$out"
GITHUB_OUTPUT="$out" bash "$G/scripts/memory-flush-idle-gate.sh" memory-flush
grep -qx 'skip=true' "$out" && pass "idle gate writes skip=true when memory_prep.py idle exits 0" \
  || bad "idle gate did not write skip=true (got: $(cat "$out"))"

printf 'import sys\nsys.exit(1)\n' >"$G/scripts/memory_prep.py"
: >"$out"
GITHUB_OUTPUT="$out" bash "$G/scripts/memory-flush-idle-gate.sh" memory-flush
[ ! -s "$out" ] && pass "idle gate writes nothing when there is work to flush" \
  || bad "idle gate wrote skip=true with work pending: $(cat "$out")"

: >"$out"
GITHUB_OUTPUT="$out" bash "$G/scripts/memory-flush-idle-gate.sh" vuln-scanner
[ ! -s "$out" ] && [ -z "$(GITHUB_OUTPUT="$out" bash "$G/scripts/memory-flush-idle-gate.sh" vuln-scanner 2>&1)" ] \
  && pass "idle gate self-guards to memory-flush" \
  || bad "idle gate ran for another skill"

# --- verify-vuln-scanner-evidence.sh: reports, never fails -------------------
E="$TMP/evidence"; mkdir -p "$E"
VULN_SCAN_DIR="$E/missing" bash "$ROOT/scripts/verify-vuln-scanner-evidence.sh" vuln-scanner >"$E/none.txt" 2>&1
rc=$?
[ "$rc" -eq 0 ] && pass "evidence check exits 0 with no logs at all" || bad "evidence check exited $rc with no logs"
grep -q 'executions=none' "$E/none.txt" && grep -q 'no machine-readable scanner invocation evidence' "$E/none.txt" \
  && pass "missing executions.log is reported as a warning, not swallowed" \
  || bad "missing executions.log was not reported: $(head -3 "$E/none.txt")"
grep -q 'semgrep=not-observed' "$E/none.txt" \
  && pass "an unobserved staged scanner is named" || bad "unobserved scanners not named"

mkdir -p "$E/full"
{
  echo 'semgrep /tmp/repo'
  echo 'trufflehog /tmp/repo'
  echo 'osv-scanner --lockfile'
  echo 'slither /tmp/repo'
  echo 'forge [redacted]'
} >"$E/full/executions.log"
echo 'anvil foundry-fork verified' >"$E/full/poc-executions.log"
echo 'semgrep pinned' >"$E/full/prefetch.txt"
VULN_SCAN_DIR="$E/full" bash "$ROOT/scripts/verify-vuln-scanner-evidence.sh" vuln-scanner >"$E/full.txt" 2>&1
for want in 'semgrep=observed' 'trufflehog=observed' 'osv-scanner=observed' 'slither=observed' 'cargo-fuzz=not-observed-or-not-applicable' 'foundry-poc=verified' 'semgrep pinned'; do
  grep -qF "$want" "$E/full.txt" && pass "a complete log reports '$want'" || bad "complete log did not yield '$want'"
done

VULN_SCAN_DIR="$E/full" bash "$ROOT/scripts/verify-vuln-scanner-evidence.sh" sc-audit >"$E/guard.txt" 2>&1
[ ! -s "$E/guard.txt" ] && pass "evidence check self-guards to vuln-scanner" || bad "evidence check ran for sc-audit"

# --- stage-weekly-card-rasterizer.sh: best-effort, bounded -------------------
W="$TMP/rasterizer"; mkdir -p "$W"
# A fully empty PATH: the point is that apt-get is absent, and a prepended stub
# dir would leave the real one reachable.
PATH="$W/empty" "$BASH_BIN" "$ROOT/scripts/stage-weekly-card-rasterizer.sh" weekly-card >"$W/noapt.txt" 2>&1
rc=$?
grep -q 'no apt-get' "$W/noapt.txt" && [ "$rc" -eq 0 ] \
  && pass "rasterizer degrades to exit 0 without apt-get (the card ships as SVG only)" \
  || bad "rasterizer did not degrade cleanly (exit $rc): $(cat "$W/noapt.txt")"
bash "$ROOT/scripts/stage-weekly-card-rasterizer.sh" vuln-scanner >"$W/guard.txt" 2>&1
[ ! -s "$W/guard.txt" ] && pass "rasterizer self-guards to weekly-card" || bad "rasterizer ran for vuln-scanner"
grep -q 'APT_WALL_SECONDS=300' "$ROOT/scripts/stage-weekly-card-rasterizer.sh" \
  && pass "the step's timeout-minutes: 5 lives in the script as a 300 s bound (D4)" \
  || bad "the apt wall bound did not move into the script"

# --- stage-arc-studio.sh: fails closed, unlike the best-effort stage scripts --
A="$TMP/arc"; mkdir -p "$A"
PATH="$A/empty" "$BASH_BIN" "$ROOT/scripts/stage-arc-studio.sh" arc-studio >"$A/nonpm.txt" 2>&1
rc=$?
[ "$rc" -ne 0 ] && grep -q 'npm is not on PATH' "$A/nonpm.txt" \
  && pass "arc-studio staging fails closed with no npm (a green run with no CLI is the bug D3 names)" \
  || bad "arc-studio staging exited $rc without npm: $(cat "$A/nonpm.txt")"
bash "$ROOT/scripts/stage-arc-studio.sh" remotion >"$A/guard.txt" 2>&1
[ ! -s "$A/guard.txt" ] && pass "arc-studio staging self-guards to arc-studio" || bad "arc-studio staging ran for remotion"

# --- install-foundry.sh: pinned, checksummed, fail-closed --------------------
F="$ROOT/scripts/install-foundry.sh"
grep -qE '^FOUNDRY_VERSION="v[0-9]+\.[0-9]+\.[0-9]+"$' "$F" \
  && pass "Foundry is pinned to a release tag, not to 'stable'" \
  || bad "Foundry is not pinned to a concrete tag"
for arch in AMD64 ARM64; do
  grep -qE "^readonly CHECKSUM_$arch=\"[0-9a-f]{64}\"$" "$F" \
    && pass "install-foundry carries a 64-hex sha256 for $arch" \
    || bad "install-foundry checksum for $arch is missing or malformed"
done
grep -q 'grep -qxF "$BIN" "$GITHUB_PATH"' "$F" \
  && pass "install-foundry appends its bin dir to GITHUB_PATH (PATH must survive into claude -p)" \
  || bad "install-foundry does not publish PATH"
# An unsupported architecture must fail closed rather than fetch a tarball that
# cannot run. Stubbed uname keeps this hermetic.
mkdir -p "$TMP/fakebin"
printf '#!/usr/bin/env bash\ncase "$1" in -m) echo riscv64 ;; *) /bin/uname "$@" ;; esac\n' >"$TMP/fakebin/uname"
chmod +x "$TMP/fakebin/uname"
PATH="$TMP/fakebin:$PATH" FOUNDRY_PREFIX="$TMP/nofoundry" bash "$F" vuln-scanner >"$TMP/arch.txt" 2>&1
rc=$?
[ "$rc" -eq 1 ] && grep -q 'unsupported architecture' "$TMP/arch.txt" \
  && pass "install-foundry fails closed on an unpinned architecture" \
  || bad "install-foundry exited $rc on riscv64: $(cat "$TMP/arch.txt")"
# No self-guard by design: a fourth skill declaring it must not silently no-op.
grep -qE '^\[ "\$SKILL" = ' "$F" \
  && bad "install-foundry self-guards on a skill name; a fourth declaration would exit 0 having installed nothing" \
  || pass "install-foundry has no skill-name guard (declared by three skills, guarded by the checksum and the forge check)"

echo "== 4. the repo's own rules =="

# #112's acceptance criteria: no non-ASCII in anything this change adds.
nonascii=0
for f in scripts/install-foundry.sh scripts/stage-arc-studio.sh scripts/stage-weekly-card-rasterizer.sh \
  scripts/memory-flush-idle-gate.sh scripts/verify-vuln-scanner-evidence.sh scripts/tests/test_skill_hook_scripts.sh; do
  LC_ALL=C grep -qP '[^\x00-\x7F]' "$ROOT/$f" 2>/dev/null && { bad "$f contains a non-ASCII byte"; nonascii=1; }
done
[ "$nonascii" -eq 0 ] && pass "no non-ASCII in the new files"

# The five stage scripts the hooks reuse keep their own self-guards, so a hook
# called with the skill DIRECTORY still no-ops for the wrong skill.
for s in vuln-scanner sc-audit canister-audit deploy-uni-hook remotion; do
  grep -qE "^\[ \"\\\$SKILL\" = \"$s\" \] \|\| exit 0$" "$ROOT/scripts/stage-$s.sh" \
    && pass "stage-$s.sh still guards on \$1, which skill-hooks.sh passes as the skill dir" \
    || bad "stage-$s.sh no longer self-guards on \$1"
done

if command -v shellcheck >/dev/null 2>&1; then
  shellcheck -x -S warning \
    "$ROOT/scripts/install-foundry.sh" "$ROOT/scripts/stage-arc-studio.sh" \
    "$ROOT/scripts/stage-weekly-card-rasterizer.sh" "$ROOT/scripts/memory-flush-idle-gate.sh" \
    "$ROOT/scripts/verify-vuln-scanner-evidence.sh" >"$TMP/shellcheck.txt" 2>&1 \
    && pass "shellcheck -x -S warning clean on all five new scripts" \
    || { bad "shellcheck reported findings"; cat "$TMP/shellcheck.txt"; }
else
  pass "shellcheck not installed here - the CI lane runs it"
fi

echo
[ "$fail" -eq 0 ] && echo "test_skill_hook_scripts: ALL PASS" || echo "test_skill_hook_scripts: FAILURES PRESENT"
exit "$fail"
