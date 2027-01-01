#!/usr/bin/env bash
# skill-hooks - the runtime for SKILL.md frontmatter hooks (ADR-0001, #109 Phase 2).
#
# A skill declares what it needs installed before the harness runs and verified
# after it, in its own SKILL.md, instead of in a conditional step of the run
# workflow:
#
#   metadata:
#     pre:
#       - scripts/install-foundry.sh
#       - scripts/stage-vuln-scanner.sh
#     post:
#       - scripts/verify-vuln-scanner-evidence.sh
#     cache:
#       paths: ~/.foundry
#       salt: v1
#       key-file: skills/remotion/project/package-lock.json
#       restore-keys: "true"
#
# This file is the reader and the executor. It does NOT touch the workflow:
# wiring these subcommands into one generic pre/post/cache step is Phase 4 (#113)
# and extracting the 15 conditional step bodies into the scripts named above is
# Phase 3 (#112). Until #113 lands nothing calls `pre`/`post`/`cache` on a live
# run, and no skill declares the keys today, so the runtime is inert by
# construction rather than by a flag someone has to remember to set.
#
# Usage (resolves its own repo root, so it runs from anywhere):
#   scripts/skill-hooks.sh hooks <skill-dir> <pre|post>   validated hook paths, one per line
#   scripts/skill-hooks.sh pre   <skill-dir>              run metadata.pre in declared order
#   scripts/skill-hooks.sh post  <skill-dir>              run metadata.post in declared order
#   scripts/skill-hooks.sh cache <skill-dir>              resolve metadata.cache to step outputs
#   scripts/skill-hooks.sh check <skill-dir>              validate every declaration, print a report
#   scripts/skill-hooks.sh records <skill-dir>            raw reader output, for debugging and the
#                                                         cross-check against scripts/validate-config.js
#
# Exit codes:
#   0 - nothing declared, or everything declared validated and ran clean
#   1 - a declaration is invalid (bad path, missing script, unknown cache key,
#       pack-declared hook) or a hook script exited non-zero. Fail closed:
#       ADR-0001 D4 keeps `continue-on-error` out of the schema precisely so a
#       skill cannot go green having installed nothing, which is the failure the
#       deploy-uni-hook Foundry step recorded in its own comment.
#   2 - usage error
#
# Trust boundary (ADR-0001 D6): a hook runs as a workflow step with the runner's
# full shell, OUTSIDE `mode: read-only` enforcement - that wraps the harness, not
# the job. So the path is the gate: only `scripts/<name>.sh` inside this checkout,
# and only for a skill this repo owns, meaning one `skills.lock` does not record
# as imported from a community pack.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

# D1: repo-relative script paths only. No inline shell, no arguments, no remote
# URL - every one of those forms fails this anchor, as does anything that does
# not start at scripts/ or ends at .sh. The cache attribute set (paths, salt,
# key-file, restore-keys) is enforced by the case arms in cmd_cache and cmd_check,
# and mirrored by CACHE_ATTR_KEYS in scripts/validate-config.js.
readonly HOOK_PATTERN='^scripts/[a-zA-Z0-9_./-]+\.sh$'

err() { echo "skill-hooks: $*" >&2; }
usage() {
  echo "usage: skill-hooks.sh {hooks <skill-dir> <pre|post>|pre <skill-dir>|post <skill-dir>|cache <skill-dir>|check <skill-dir>}" >&2
  exit 2
}

# --- the scoped frontmatter reader (ADR-0001 D2's accepted cost) -------------
# fm_records <skill-md>
#   Reads the three hook keys and their children, and nothing else, so the repo
#   gains no YAML dependency in either language. Covers the surface the existing
#   readers already cover - scripts/skill_mode.sh `_fm` (scalars) and
#   scripts/skill_requires.sh (inline and block lists, top-level or nested under
#   `metadata:`) - plus the one shape neither has: a map under `cache:` whose
#   `paths` is a scalar OR a block list. CRLF, a `#` comment after a value, and
#   surrounding quotes are stripped the same way `_fm` strips them.
#
#   Emits TAB records for the consumers below to interpret and validate:
#     pre<TAB><path> | post<TAB><path> | cache<TAB><key><TAB><value>
#     cachepath<TAB><value> | bad<TAB><message>
fm_records() {
  local f="$1"
  [ -f "$f" ] || return 0
  awk '
    function clean(s) {
      sub(/[ \t]#.*$/, "", s)
      gsub(/^[ \t]+|[ \t]+$/, "", s)
      gsub(/^["'\'']|["'\'']$/, "", s)
      return s
    }
    # beginkey opens a hook block. An inline flow list is consumed here, so the
    # block-list path below only ever sees `- item` lines.
    function beginkey(t, i,   key, rest, s, n, parts, j, v) {
      key = t; sub(/:.*/, "", key)
      rest = t; sub(/^[^:]*:[ \t]*/, "", rest)
      cur = key; curind = i; cfield = ""
      if (key == "cache") {
        if (rest != "") print "bad\tcache: must be a map of attributes, not an inline value"
        return
      }
      if (rest == "") return                    # a bare key: the block list follows
      if (rest !~ /^\[/) {
        print "bad\t" key ": must be a list of script paths (inline [a, b] or block - a)"
        cur = ""
        return
      }
      s = rest; sub(/^\[[ \t]*/, "", s); sub(/[ \t]*\].*$/, "", s)
      n = split(s, parts, ",")
      for (j = 1; j <= n; j++) { v = clean(parts[j]); if (v != "") print key "\t" v }
      cur = ""
    }
    {
      line = $0
      sub(/\r$/, "", line)
      if (line ~ /^[ \t]*$/) next
      if (line ~ /^[ \t]*#/) next

      if (line ~ /^---[ \t]*$/) { if (!open) { open = 1; next } exit }
      if (!open) next

      match(line, /^[ \t]*/); ind = RLENGTH
      txt = substr(line, ind + 1)

      # A column-0 key ends the metadata block; it may itself be a legacy
      # top-level hook key, which the older skills still use for mode:/requires:.
      if (ind == 0) {
        inmeta = 0; cur = ""; cfield = ""; curind = -1
        if (txt ~ /^metadata:[ \t]*$/) { inmeta = 1; next }
        if (txt ~ /^(pre|post|cache):/) beginkey(txt, 0)
        next
      }

      # A sibling key at or above the open block indent closes it, so a `cache:`
      # under `metadata:` cannot swallow the keys that follow it.
      if (cur != "" && ind <= curind && txt !~ /^-/) {
        if (txt ~ /^(pre|post|cache):/) { beginkey(txt, ind); next }
        cur = ""; cfield = ""; next
      }

      if (inmeta && cur == "" && txt ~ /^(pre|post|cache):/) { beginkey(txt, ind); next }
      if (cur == "") next

      if (txt ~ /^-([ \t]|$)/) {
        v = clean(substr(txt, 2))
        if (v == "") next
        if (cur == "cache") { if (cfield == "paths") print "cachepath\t" v }
        else print cur "\t" v
        next
      }

      if (cur == "cache" && txt ~ /^[A-Za-z][A-Za-z0-9_-]*:/) {
        key = txt; sub(/:.*/, "", key)
        rest = txt; sub(/^[^:]*:[ \t]*/, "", rest)
        cfield = key; cind = ind
        if (key == "paths" && rest == "") next
        if (rest ~ /^\[/) {
          s = rest; sub(/^\[[ \t]*/, "", s); sub(/[ \t]*\].*$/, "", s)
          n = split(s, parts, ",")
          for (i = 1; i <= n; i++) { v = clean(parts[i]); if (v != "") print "cachepath\t" v }
          cfield = ""
          next
        }
        print "cache\t" key "\t" clean(rest)
        next
      }
    }
  ' "$f"
}

# --- validation --------------------------------------------------------------
validate_hook() {
  local p="$1"
  case "$p" in
    *'${{'*) err "a hook path cannot carry a GitHub expression: $p (\${{ }} is expanded in the workflow file, not in data - ADR-0001 context note 3)"; return 1 ;;
    *..*)    err "a hook path cannot traverse the checkout: $p"; return 1 ;;
  esac
  if ! [[ "$p" =~ $HOOK_PATTERN ]]; then
    err "not a repo-owned script path: $p (must match ^scripts/[a-zA-Z0-9_./-]+\\.sh\$ - no inline shell, no arguments, no remote URL)"
    return 1
  fi
  if [ ! -f "$p" ]; then
    err "declared hook is missing from the checkout: $p"
    return 1
  fi
  return 0
}

validate_keyfile() {
  local p="$1"
  case "$p" in
    *'${{'*) err "cache key-file cannot carry a GitHub expression: $p (hashFiles() is a workflow expression; the resolver digests the file instead)"; return 1 ;;
    /*|~*)   err "cache key-file must be repo-relative: $p"; return 1 ;;
    *..*)    err "cache key-file cannot traverse the checkout: $p"; return 1 ;;
  esac
  if ! [[ "$p" =~ ^[A-Za-z0-9._-]+(/[A-Za-z0-9._-]+)*$ ]]; then
    err "cache key-file is not a plain repo path: $p"; return 1
  fi
  if [ ! -f "$p" ]; then
    err "cache key-file is missing from the checkout: $p"
    return 1
  fi
  return 0
}

# A skill directory name comes from a step output, so it is input, not fact.
# The negated class needs its trailing star: without it the pattern only tests
# the LAST character, and `a/b` sails through.
skill_dir_ok() {
  case "$1" in
    ''|*[!A-Za-z0-9._-]*) return 1 ;;
    *..*) return 1 ;;
    *) return 0 ;;
  esac
}

# D6: skills.lock is the provenance record bin/install-skill-pack writes. A skill
# named there came from a pack, and a pack-declared hook is an error, not a
# warning. Fails closed when the lock exists but jq cannot read it, matching
# skill_may_replace in scripts/lib/skill-install.sh.
pack_imported() {
  local dir="$1" lock="$ROOT/skills.lock"
  [ -s "$lock" ] || return 1
  if command -v jq >/dev/null 2>&1; then
    if jq -e --arg n "$dir" 'any(.[]?; .skill_name == $n)' "$lock" >/dev/null 2>&1; then
      return 0
    fi
    return 1
  fi
  return 0
}

# --- collection --------------------------------------------------------------
# collect <skill-dir> -> the record stream, or nothing when the skill has no
# SKILL.md. Callers decide whether an empty stream means "no hooks" (fine) or
# "no skill" (also fine: the generic step runs for every skill).
collect() {
  local dir="$1"
  fm_records "$ROOT/skills/$dir/SKILL.md"
}

# has_declarations <skill-dir> -> 0 when the skill declares any hook surface at
# all, so the pack check and the lock read stay off the path for the skills that
# declare nothing.
has_declarations() {
  local dir="$1" kind
  while IFS=$'\t' read -r kind _; do
    case "$kind" in
      pre|post|cache|cachepath|bad) return 0 ;;
    esac
  done < <(collect "$dir")
  return 1
}

# declared <skill-dir> <pre|post> -> validated paths in order, or exit 1.
declared() {
  local dir="$1" want="$2" kind val rest rc=0
  while IFS=$'\t' read -r kind val rest; do
    case "$kind" in
      bad) err "$val"; rc=1 ;;
      "$want")
        if ! validate_hook "$val"; then rc=1; else printf '%s\n' "$val"; fi
        ;;
    esac
  done < <(collect "$dir")
  return "$rc"
}

guard_owned() {
  local dir="$1"
  if pack_imported "$dir"; then
    err "$dir is imported from a skill pack; hooks are honored for repo-owned skills only (ADR-0001 D6)"
    return 1
  fi
  return 0
}

# The directory name is checked before anything is read from it: it arrives from
# a step output, so it is input, not fact, and a name that escapes skills/ must
# be refused even when the path it points at happens to hold no SKILL.md.
entry() {
  local dir="$1"
  skill_dir_ok "$dir" || { err "invalid skill directory name: $dir"; return 1; }
  return 0
}

# --- execution ---------------------------------------------------------------
# A hook inherits this step's $GITHUB_PATH / $GITHUB_ENV / $GITHUB_OUTPUT, which
# is the whole reason hooks are workflow steps rather than in-run commands: an
# export made inside the harness's own Bash call dies with that call, so the
# staged tool is gone by the next one. Nothing here redirects those files - the
# step owns them, and D4 says the hook writes them unchanged.
run_hook() {
  local dir="$1" script="$2" rc
  echo "::group::skill hook ($dir): $script"
  bash "$script" "$dir"
  rc=$?
  echo "::endgroup::"
  if [ "$rc" -ne 0 ]; then
    err "$script exited $rc for skill $dir"
    echo "::error::skill-hooks: hook $script failed for $dir (exit $rc)"
    return 1
  fi
  echo "skill-hooks: $script ok"
  return 0
}

cmd_pre() {
  local dir="$1" out s rc=0
  entry "$dir" || return 1
  if ! has_declarations "$dir"; then
    echo "skill-hooks: $dir declares no hooks"
    return 0
  fi
  guard_owned "$dir" || return 1
  if ! out=$(declared "$dir" pre); then
    return 1
  fi
  if [ -z "$out" ]; then
    echo "skill-hooks: $dir has no metadata.pre"
    return 0
  fi
  while IFS= read -r s; do
    [ -n "$s" ] || continue
    run_hook "$dir" "$s" || { rc=1; break; }
  done <<< "$out"
  [ "$rc" -eq 0 ] || return 1
  # The idle gate (today's step 10) is a pre hook that writes skip=true, and
  # Phase 4 moves Run's `if:` onto steps.skill_pre.outputs.skip. Surface it in
  # the log; the file itself is the step's, already written by the hook.
  if [ -n "${GITHUB_OUTPUT:-}" ] && [ -f "$GITHUB_OUTPUT" ] \
     && grep -q '^skip=true$' "$GITHUB_OUTPUT"; then
    echo "::notice::skill-hooks: $dir requested skip"
  fi
  return 0
}

cmd_post() {
  local dir="$1" out s
  entry "$dir" || return 1
  if ! has_declarations "$dir"; then
    echo "skill-hooks: $dir declares no hooks"
    return 0
  fi
  guard_owned "$dir" || return 1
  if ! out=$(declared "$dir" post); then
    return 1
  fi
  if [ -z "$out" ]; then
    echo "skill-hooks: $dir has no metadata.post"
    return 0
  fi
  while IFS= read -r s; do
    [ -n "$s" ] || continue
    run_hook "$dir" "$s" || return 1
  done <<< "$out"
  return 0
}

# step_output <name> <value> - GitHub's delimiter form for a value that spans
# lines, the plain form otherwise. A newline-joined cache path list is exactly
# the multiline case actions/cache expects.
#
# Opt-in only: SKILL_HOOKS_EMIT_OUTPUT=1 is set by the dedicated cache step,
# never by the model's Run step. Invoking `skill-hooks.sh cache` from a shell
# with GITHUB_OUTPUT inherited must not append file commands to that step's
# output. A fixed heredoc delimiter is also unsafe: if a line inside the value
# matches it, GitHub's runner closes early and rejects the leftover delimiter
# with "Invalid format '__SKILL_HOOKS_path__'", failing the step after the
# model already spent its budget.
step_output() {
  local name="$1" value="$2" delim nonce
  [ "${SKILL_HOOKS_EMIT_OUTPUT:-0}" = 1 ] || return 0
  [ -n "${GITHUB_OUTPUT:-}" ] || return 0
  if [[ "$value" == *$'\n'* ]]; then
    while :; do
      nonce="$(date +%s%N 2>/dev/null || date +%s)-$$-${RANDOM}${RANDOM}"
      delim="__SKILL_HOOKS_${name}_${nonce}__"
      [[ "$value" == *"$delim"* ]] || break
    done
    {
      printf '%s<<%s\n' "$name" "$delim"
      printf '%s\n' "$value"
      printf '%s\n' "$delim"
    } >> "$GITHUB_OUTPUT"
  else
    printf '%s=%s\n' "$name" "$value" >> "$GITHUB_OUTPUT"
  fi
  return 0
}

sha256_12() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | cut -c1-12
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$1" | cut -c1-12
  else
    return 1
  fi
}

truthy() {
  case "${1:-}" in
    true|True|TRUE|yes|Yes|YES|1) return 0 ;;
    *) return 1 ;;
  esac
}

cmd_cache() {
  local dir="$1" kind key val paths="" salt="" keyfile="" restore="" rc=0 digest
  entry "$dir" || return 1
  if ! has_declarations "$dir"; then
    echo "skill-hooks: $dir declares no hooks"
    return 0
  fi
  guard_owned "$dir" || return 1
  while IFS=$'\t' read -r kind key val; do
    case "$kind" in
      bad) err "$key"; rc=1 ;;
      cachepath) paths="${paths:+$paths
}$key" ;;
      cache)
        case "$key" in
          paths)
            if [ -n "$val" ]; then paths="${paths:+$paths
}$val"; fi
            ;;
          salt) salt="$val" ;;
          key-file) keyfile="$val" ;;
          restore-keys) restore="$val" ;;
          *) err "unknown metadata.cache key: $key (allowed: paths, salt, key-file, restore-keys)"; rc=1 ;;
        esac
        ;;
    esac
  done < <(collect "$dir")
  [ "$rc" -eq 0 ] || return 1
  if [ -z "$paths" ]; then
    echo "skill-hooks: $dir has no metadata.cache"
    return 0
  fi
  if [ -n "$keyfile" ] && ! validate_keyfile "$keyfile"; then
    return 1
  fi
  # D2: the resolver substitutes the runner facts itself instead of hoping the
  # workflow expanded them, and digests the key-file because hashFiles() is a
  # workflow expression a shell script cannot call.
  [ -n "$salt" ] || salt="v1"
  key="${dir}-${RUNNER_OS:-Linux}-${RUNNER_ARCH:-X64}-${salt}"
  if [ -n "$keyfile" ]; then
    digest=$(sha256_12 "$keyfile") || { err "cannot digest cache key-file: $keyfile"; return 1; }
    key="$key-$digest"
  fi
  step_output path "$paths"
  step_output key "$key"
  # Deliberately absent unless asked for: steps 26 and 30 omit restore-keys
  # today because an older install is the wrong binary, and a prefix restore
  # would hand canister-audit a PocketIC server that does not match its pin.
  if truthy "$restore"; then
    step_output restore-keys "$key-"
  fi
  printf 'path=%s\n' "$paths"
  printf 'key=%s\n' "$key"
  truthy "$restore" && printf 'restore-keys=%s\n' "$key-"
  return 0
}

cmd_check() {
  local dir="$1" kind key val rc=0 n=0
  skill_dir_ok "$dir" || { err "invalid skill directory name: $dir"; return 1; }
  if ! has_declarations "$dir"; then
    echo "skill-hooks: $dir declares no hooks"
    return 0
  fi
  if pack_imported "$dir"; then
    err "$dir is imported from a skill pack; hooks are honored for repo-owned skills only (ADR-0001 D6)"
    return 1
  fi
  while IFS=$'\t' read -r kind key val; do
    case "$kind" in
      bad) err "$key"; rc=1 ;;
      pre|post)
        n=$((n + 1))
        validate_hook "$key" || rc=1
        ;;
      cachepath) : ;;
      cache)
        case "$key" in
          paths) [ -n "$val" ] || continue ;;
          salt|restore-keys) : ;;
          key-file) validate_keyfile "$val" || rc=1 ;;
          *) err "unknown metadata.cache key: $key (allowed: paths, salt, key-file, restore-keys)"; rc=1 ;;
        esac
        ;;
    esac
  done < <(collect "$dir")
  echo "skill-hooks: $dir declares $n hook script(s)"
  return "$rc"
}

case "${1:-}" in
  hooks)
    d="${2:?skill directory required}"; k="${3:?pre or post required}"
    case "$k" in pre|post) ;; *) usage ;; esac
    skill_dir_ok "$d" || { err "invalid skill directory name: $d"; exit 1; }
    if pack_imported "$d" && has_declarations "$d"; then
      err "$d is imported from a skill pack; hooks are honored for repo-owned skills only (ADR-0001 D6)"
      exit 1
    fi
    declared "$d" "$k"
    ;;
  pre)   cmd_pre   "${2:?skill directory required}" ;;
  post)  cmd_post  "${2:?skill directory required}" ;;
  cache) cmd_cache "${2:?skill directory required}" ;;
  check) cmd_check "${2:?skill directory required}" ;;
  records)
    d="${2:?skill directory required}"
    skill_dir_ok "$d" || { err "invalid skill directory name: $d"; exit 1; }
    collect "$d"
    ;;
  *) usage ;;
esac
