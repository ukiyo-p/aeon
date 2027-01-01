#!/usr/bin/env bash
# Tests for scripts/skill-hooks.sh - the SKILL.md frontmatter hook runtime
# (ADR-0001, #109 Phase 2 / #111). Run: bash scripts/tests/test_skill_hooks.sh
#
# Everything runs against a fixture tree in a temp dir rather than the repo's own
# skills/, because the runtime resolves its root from BASH_SOURCE: copying it to
# $T/scripts/ makes $T the checkout, so hook paths, key-files and skills.lock all
# resolve inside the fixture and the real tree is never touched.
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 1
SRC="scripts/skill-hooks.sh"
READER="scripts/skill_frontmatter.py"
fail=0
pass() { echo "ok   - $1"; }
bad()  { echo "FAIL - $1"; fail=1; }

T="$(mktemp -d)"
cleanup() { rm -rf "$T"; }
trap cleanup EXIT
mkdir -p "$T/scripts" "$T/skills"
cp "$SRC" "$T/scripts/skill-hooks.sh"
cp "$READER" "$T/scripts/skill_frontmatter.py"
H="$T/scripts/skill-hooks.sh"

# A hook script that reports the argument it was handed, so the $1 convention is
# observable, and one that fails on demand.
printf '%s\n' '#!/usr/bin/env bash' 'echo "ran:${1:-none}"' > "$T/scripts/ok.sh"
printf '%s\n' '#!/usr/bin/env bash' 'echo "ran:${1:-none}"' 'exit 3' > "$T/scripts/fail.sh"
printf '%s\n' '#!/usr/bin/env bash' 'echo "ran:${1:-none}"' > "$T/scripts/second.sh"
printf '%s\n' '#!/usr/bin/env bash' 'echo "skip=true" >> "$GITHUB_OUTPUT"' 'echo "/tmp/added" >> "$GITHUB_PATH"' 'echo "HOOK_ENV=1" >> "$GITHUB_ENV"' > "$T/scripts/skipper.sh"

mk() { # mk <skill-dir> <frontmatter-body>
  mkdir -p "$T/skills/$1"
  printf -- '---\nname: %s\n%s\n---\nbody\n' "$1" "$2" > "$T/skills/$1/SKILL.md"
}
run() { bash "$H" "$@" 2>&1; }

# --- nothing declared --------------------------------------------------------
mk plain 'category: dev'
[ -z "$(run hooks plain pre)" ] && pass "no hooks declared -> empty list" || bad "no hooks declared -> empty list"
bash "$H" pre plain >/dev/null 2>&1 && pass "no hooks declared -> pre exits 0" || bad "no hooks declared -> pre exits 0"
bash "$H" pre nonexistent-xyz >/dev/null 2>&1 && pass "missing skill -> pre exits 0 (generic step runs for every skill)" || bad "missing skill -> pre exits 0"

# --- reading the schema ------------------------------------------------------
mk block 'metadata:
  pre:
    - scripts/ok.sh
    - scripts/second.sh
  post:
    - scripts/ok.sh'
[ "$(run hooks block pre | tr '\n' ' ')" = "scripts/ok.sh scripts/second.sh " ] \
  && pass "block list keeps declared order" || bad "block list keeps declared order"
[ "$(run hooks block post | tr '\n' ' ')" = "scripts/ok.sh " ] \
  && pass "post is read separately from pre" || bad "post is read separately from pre"

mk inline 'metadata:
  pre: [scripts/ok.sh, scripts/second.sh]'
[ "$(run hooks inline pre | tr '\n' ' ')" = "scripts/ok.sh scripts/second.sh " ] \
  && pass "inline flow list parses" || bad "inline flow list parses"

mk legacy 'pre:
  - scripts/ok.sh'
[ "$(run hooks legacy pre)" = "scripts/ok.sh" ] && pass "legacy top-level pre: parses" || bad "legacy top-level pre: parses"

mk empty 'metadata:
  pre: []'
[ -z "$(run hooks empty pre)" ] && pass "empty inline list -> no hooks, exit 0" || bad "empty inline list -> no hooks, exit 0"

mkdir -p "$T/skills/crlf"
printf -- '---\r\nname: x\r\nmetadata:\r\n  pre:\r\n    - scripts/ok.sh  # trailing note\r\n  cache:\r\n    paths: "~/.foundry"\r\n    salt: v9\r\n---\r\nbody\r\n' > "$T/skills/crlf/SKILL.md"
[ "$(run hooks crlf pre)" = "scripts/ok.sh" ] && pass "CRLF frontmatter parses" || bad "CRLF frontmatter parses"
[ "$(bash "$H" cache crlf | grep '^key=')" = "key=crlf-Linux-X64-v9" ] && pass "inline comment stripped from a hook value" || bad "inline comment stripped from a hook value"
[ "$(bash "$H" cache crlf | grep '^path=')" = "path=~/.foundry" ] && pass "surrounding quotes stripped from a cache path" || bad "surrounding quotes stripped from a cache path"

# A cache: map must not swallow the metadata keys written after it.
mk sibling 'metadata:
  cache:
    paths: ~/x
    salt: v3
  mode: read-only
  category: dev'
[ "$(bash "$H" cache sibling | grep '^key=')" = "key=sibling-Linux-X64-v3" ] \
  && pass "a following metadata key closes the cache map" || bad "a following metadata key closes the cache map"
[ "$(run hooks sibling pre)" = "" ] && pass "cache map does not leak into pre" || bad "cache map does not leak into pre"

# --- validation: every rejected form fails closed ----------------------------
reject() { # reject <label> <frontmatter-body> <expected substring>
  local label="$1" body="$2" want="$3" out
  mkdir -p "$T/skills/rej"
  printf -- '---\nname: r\n%s\n---\nbody\n' "$body" > "$T/skills/rej/SKILL.md"
  out="$(bash "$H" hooks rej pre 2>&1)"
  if [ $? -eq 0 ]; then bad "$label -> rejected"; return; fi
  case "$out" in *"$want"*) pass "$label -> rejected" ;; *) bad "$label -> rejected (got: $out)" ;; esac
  rm -rf "$T/skills/rej"
}
reject "inline shell"        'metadata:
  pre:
    - echo hi'                        'no inline shell'
reject "remote URL"          'metadata:
  pre:
    - https://example.com/x.sh'       'no remote URL'
reject "absolute path"       'metadata:
  pre:
    - /etc/passwd.sh'                 'no inline shell'
reject "wrong extension"     'metadata:
  pre:
    - scripts/tool.py'                'no inline shell'
reject "path traversal"      'metadata:
  pre:
    - scripts/../../etc/x.sh'         'cannot traverse'
reject "github expression"   'metadata:
  pre:
    - scripts/${{ runner.os }}.sh'    'cannot carry a GitHub expression'
reject "missing script"      'metadata:
  pre:
    - scripts/not-here.sh'            'missing from the checkout'
reject "scalar not a list"   'metadata:
  pre: scripts/ok.sh'                 'must be a list'

# --- the cache resolver ------------------------------------------------------
mk cache1 'metadata:
  cache:
    paths: ~/.foundry'
OUT="$(bash "$H" cache cache1)"
[ "$(printf '%s' "$OUT" | grep '^key=')" = "key=cache1-Linux-X64-v1" ] && pass "absent salt defaults to v1" || bad "absent salt defaults to v1"
printf '%s' "$OUT" | grep -q '^restore-keys=' && bad "restore-keys stays absent unless asked for" || pass "restore-keys stays absent unless asked for"

mkdir -p "$T/skills/cache2"; mkdir -p "$T/skills/cache2/fixtures"
printf 'pinned\n' > "$T/skills/cache2/fixtures/lock"
printf -- '---\nname: c2\nmetadata:\n  cache:\n    paths:\n      - skills/cache2/fixtures\n      - /tmp/bin\n    salt: v4\n    key-file: skills/cache2/fixtures/lock\n    restore-keys: "true"\n---\nbody\n' > "$T/skills/cache2/SKILL.md"
OUT="$(bash "$H" cache cache2)"
printf '%s' "$OUT" | grep -q '^/tmp/bin$' && pass "paths block list resolves to a newline-joined path" || bad "paths block list resolves to a newline-joined path"
KEY="$(printf '%s' "$OUT" | sed -n 's/^key=//p')"
DIGEST="$(sha256sum "$T/skills/cache2/fixtures/lock" | cut -c1-12)"
[ "$KEY" = "cache2-Linux-X64-v4-$DIGEST" ] && pass "key-file appends its first-12 sha256" || bad "key-file appends its first-12 sha256 (got $KEY)"
[ "$(printf '%s' "$OUT" | sed -n 's/^restore-keys=//p')" = "${KEY%-*}-" ] && pass "restore-keys stops before the key-file digest" || bad "restore-keys stops before the key-file digest"

OUT="$(RUNNER_OS=Windows RUNNER_ARCH=ARM64 bash "$H" cache cache1)"
[ "$(printf '%s' "$OUT" | grep '^key=')" = "key=cache1-Windows-ARM64-v1" ] && pass "the resolver substitutes RUNNER_OS/RUNNER_ARCH itself" || bad "the resolver substitutes RUNNER_OS/RUNNER_ARCH itself"

mkdir -p "$T/skills/cache3"
printf -- '---\nname: c3\nmetadata:\n  cache:\n    paths: ~/x\n    max-size: 1GB\n---\nbody\n' > "$T/skills/cache3/SKILL.md"
OUT="$(bash "$H" cache cache3 2>&1)"; rc=$?
[ $rc -ne 0 ] && case "$OUT" in *'unknown metadata.cache key'*) pass "unknown cache attribute fails closed" ;; *) bad "unknown cache attribute (got: $OUT)" ;; esac || bad "unknown cache attribute fails closed"

mkdir -p "$T/skills/cache4"
printf -- '---\nname: c4\nmetadata:\n  cache:\n    paths: ~/x\n    key-file: skills/nope/package-lock.json\n---\nbody\n' > "$T/skills/cache4/SKILL.md"
OUT="$(bash "$H" cache cache4 2>&1)"; rc=$?
[ $rc -ne 0 ] && case "$OUT" in *'key-file is missing'*) pass "a missing key-file fails closed" ;; *) bad "a missing key-file (got: $OUT)" ;; esac || bad "a missing key-file fails closed"

# --- step outputs ------------------------------------------------------------
# Tiny mirror of GitHub runner's EnvFileKeyValuePairs heredoc parser: a stray
# delimiter line reaches `Invalid format '...'` and fails the whole step.
parse_gha_output() {
  python3 - "$1" <<'PY'
import sys
text = open(sys.argv[1]).read()
i = 0
out = {}
def readline():
    global i
    if i >= len(text):
        return None, None
    j = text.find('\n', i)
    if j < 0:
        return text[i:], None
    res = text[i:j], '\n'
    i = j + 1
    return res
line, nl = readline()
while line is not None:
    if line == '':
        line, nl = readline()
        continue
    eq, hd = line.find('='), line.find('<<')
    if eq >= 0 and (hd < 0 or eq < hd):
        k, v = line.split('=', 1)
        out[k] = v
    elif hd >= 0 and (eq < 0 or hd < eq):
        k, d = line.split('<<', 1)
        buf = []
        t, nl = readline()
        while t != d:
            assert t is not None, "matching delimiter not found"
            assert nl is not None, "EOF marker missing new line"
            buf.append(t)
            t, nl = readline()
        out[k] = '\n'.join(buf)
    else:
        raise SystemExit("Invalid format '%s'" % line)
    line, nl = readline()
for k, v in out.items():
    print('%s=%s' % (k, v.replace('\n', '\\n')))
PY
}

mkdir -p "$T/skills/cache5"
printf -- '---\nname: c5\nmetadata:\n  cache:\n    paths:\n      - ~/a\n      - ~/b\n    salt: v2\n---\nbody\n' > "$T/skills/cache5/SKILL.md"
: > "$T/gha_output"
GITHUB_OUTPUT="$T/gha_output" bash "$H" cache cache5 >/dev/null
[ ! -s "$T/gha_output" ] && pass "cache stays out of GITHUB_OUTPUT unless the cache step opts in" \
  || bad "cache wrote to GITHUB_OUTPUT without SKILL_HOOKS_EMIT_OUTPUT=1"
GITHUB_OUTPUT="$T/gha_output" SKILL_HOOKS_EMIT_OUTPUT=1 bash "$H" cache cache5 >/dev/null
OUT=$(parse_gha_output "$T/gha_output") && pass "a multi-line path is written with a parseable delimiter form" \
  || bad "a multi-line path failed the runner parser: $(cat "$T/gha_output")"
printf '%s\n' "$OUT" | grep -qF 'path=~/a\n~/b' \
  && pass "a multi-line path value round-trips intact" || bad "multi-line path value changed: $OUT"
grep -q '^key=cache5-Linux-X64-v2$' "$T/gha_output" && pass "a scalar output uses the plain name=value form" || bad "a scalar output uses the plain name=value form"

# A value containing the old fixed delimiter line must not close the heredoc
# early and leave a stray line for the runner to reject.
printf -- '---\nname: c5b\nmetadata:\n  cache:\n    paths:\n      - ~/a\n      - __SKILL_HOOKS_path__\n    salt: v2\n---\nbody\n' > "$T/skills/cache5/SKILL.md"
: > "$T/gha_output"
GITHUB_OUTPUT="$T/gha_output" SKILL_HOOKS_EMIT_OUTPUT=1 bash "$H" cache cache5 >/dev/null
OUT=$(parse_gha_output "$T/gha_output") && pass "a value holding the old fixed delimiter still parses cleanly" \
  || bad "fixed delimiter collision failed the runner parser: $(cat "$T/gha_output")"
printf '%s\n' "$OUT" | grep -qF 'path=~/a\n__SKILL_HOOKS_path__' \
  && pass "the colliding delimiter line survives as a path value" || bad "delimiter line lost from value: $OUT"

# --- execution ---------------------------------------------------------------
mk exec 'metadata:
  pre:
    - scripts/ok.sh
    - scripts/second.sh'
OUT="$(bash "$H" pre exec)"
[ "$(printf '%s' "$OUT" | grep -c '^ran:exec$')" = "2" ] && pass "pre runs every hook in order" || bad "pre runs every hook in order"
printf '%s' "$OUT" | grep -q '^::group::skill hook (exec): scripts/ok.sh$' && pass "each hook is logged in its own group" || bad "each hook is logged in its own group"
printf '%s' "$OUT" | grep -q '^ran:exec$' && pass "the skill directory reaches the hook as \$1" || bad "the skill directory reaches the hook as \$1"

mk stops 'metadata:
  pre:
    - scripts/ok.sh
    - scripts/fail.sh
    - scripts/second.sh'
OUT="$(bash "$H" pre stops 2>&1)"; rc=$?
[ $rc -ne 0 ] && pass "a failing hook fails the step" || bad "a failing hook fails the step"
printf '%s' "$OUT" | grep -q '^ran:none$\|^ran:stops$' && pass "the first hook ran before the failure" || bad "the first hook ran before the failure"
printf '%s' "$OUT" | grep -q '::error::' && pass "the failure is surfaced as ::error::" || bad "the failure is surfaced as ::error::"
[ "$(printf '%s' "$OUT" | grep -c 'scripts/second.sh')" = "0" ] && pass "a hook after the failure never runs (D4: no silent continue-on-error)" || bad "a hook after the failure never runs"

mk postf 'metadata:
  post:
    - scripts/ok.sh'
bash "$H" post postf >/dev/null 2>&1 && pass "post runs its declared hooks" || bad "post runs its declared hooks"
mkdir -p "$T/skills/postbad"
printf -- '---\nname: postbad\nmetadata:\n  post:\n    - scripts/fail.sh\n---\nbody\n' > "$T/skills/postbad/SKILL.md"
bash "$H" post postbad >/dev/null 2>&1 && bad "a failing post hook fails too" || pass "a failing post hook fails too"

# A hook writes the step env files itself; the runtime must not intercept them.
mkdir -p "$T/skills/idle"
printf -- '---\nname: idle\nmetadata:\n  pre:\n    - scripts/skipper.sh\n---\nbody\n' > "$T/skills/idle/SKILL.md"
: > "$T/gha_out2"; : > "$T/gha_path"; : > "$T/gha_env"
OUT="$(GITHUB_OUTPUT="$T/gha_out2" GITHUB_PATH="$T/gha_path" GITHUB_ENV="$T/gha_env" bash "$H" pre idle)"
rc=$?
[ $rc -eq 0 ] && pass "an idle-gate hook exits 0" || bad "an idle-gate hook exits 0"
grep -q '^skip=true$' "$T/gha_out2" && pass "the hook writes the step GITHUB_OUTPUT unchanged (D4)" || bad "the hook writes the step GITHUB_OUTPUT unchanged"
grep -q '^/tmp/added$' "$T/gha_path" && pass "the hook writes the step GITHUB_PATH, so PATH survives to later steps" || bad "the hook writes the step GITHUB_PATH"
printf '%s' "$OUT" | grep -q 'requested skip' && pass "a skip request is surfaced in the log" || bad "a skip request is surfaced in the log"

# One step runs every hook, so a later hook must see what an earlier one exported.
mkdir -p "$T/skills/chain" "$T/tooldir"
printf '#!/bin/sh\necho tool-ran\n' > "$T/tooldir/hook-made-tool"; chmod +x "$T/tooldir/hook-made-tool"
printf '%s\n' '#!/usr/bin/env bash' "echo '$T/tooldir' >> \"\$GITHUB_PATH\"" 'printf "A=1\nB<<EOF\nx\ny\nEOF\n" >> "$GITHUB_ENV"' 'cat >/dev/null' > "$T/scripts/chain-first.sh"
printf '%s\n' '#!/usr/bin/env bash' 'hook-made-tool' 'echo "A=$A B=$B"' > "$T/scripts/chain-second.sh"
printf -- '---\nname: chain\nmetadata:\n  pre:\n    - scripts/chain-first.sh\n    - scripts/chain-second.sh\n---\nbody\n' > "$T/skills/chain/SKILL.md"
: > "$T/gha_path"; : > "$T/gha_env"
OUT="$(GITHUB_PATH="$T/gha_path" GITHUB_ENV="$T/gha_env" bash "$H" pre chain 2>&1)"
printf '%s' "$OUT" | grep -q '^tool-ran$' && pass "a later hook finds a tool an earlier one put on PATH" || bad "PATH is not carried between hooks: $OUT"
printf '%s' "$OUT" | grep -q '^A=1 B=x$' && printf '%s' "$OUT" | grep -q '^y$' && pass "a later hook sees GITHUB_ENV values, multiline included" || bad "env is not carried between hooks: $OUT"

# --- the D6 trust boundary ---------------------------------------------------
mkdir -p "$T/skills/packed"
printf -- '---\nname: packed\nmetadata:\n  pre:\n    - scripts/ok.sh\n---\nbody\n' > "$T/skills/packed/SKILL.md"
printf '%s\n' '[{"skill_name":"packed","source_repo":"someone/else","pack":"x"}]' > "$T/skills.lock"
OUT="$(bash "$H" pre packed 2>&1)"; rc=$?
[ $rc -ne 0 ] && case "$OUT" in *'repo-owned skills only'*) pass "a pack-declared hook is an error, not a warning (D6)" ;; *) bad "a pack-declared hook (got: $OUT)" ;; esac || bad "a pack-declared hook is an error, not a warning"
OUT="$(bash "$H" hooks packed pre 2>&1)"; rc=$?
[ $rc -ne 0 ] && pass "the hooks subcommand applies D6 too" || bad "the hooks subcommand applies D6 too"
OUT="$(bash "$H" cache packed 2>&1)"; rc=$?
[ $rc -ne 0 ] && pass "the cache subcommand applies D6 too" || bad "the cache subcommand applies D6 too"

# A pack skill that declares nothing must not trip the check: the generic step
# runs for all 96 skills, and a false positive here would fail every one of them.
mkdir -p "$T/skills/quiet"
printf -- '---\nname: quiet\ncategory: dev\n---\nbody\n' > "$T/skills/quiet/SKILL.md"
bash "$H" pre quiet >/dev/null 2>&1 && pass "a pack skill with no hooks is untouched by the D6 check" || bad "a pack skill with no hooks is untouched by the D6 check"

printf '%s\n' '[{"skill_name":"other","source_repo":"someone/else"}]' > "$T/skills.lock"
bash "$H" pre packed >/dev/null 2>&1 && pass "a lock entry for another skill does not block this one" || bad "a lock entry for another skill does not block this one"
rm -f "$T/skills.lock"
bash "$H" pre packed >/dev/null 2>&1 && pass "no skills.lock at all -> every skill is repo-owned" || bad "no skills.lock at all -> every skill is repo-owned"

# --- the check subcommand ----------------------------------------------------
mkdir -p "$T/skills/mixed"
printf -- '---\nname: mixed\nmetadata:\n  pre:\n    - scripts/ok.sh\n    - scripts/not-here.sh\n---\nbody\n' > "$T/skills/mixed/SKILL.md"
OUT="$(bash "$H" check mixed 2>&1)"; rc=$?
[ $rc -ne 0 ] && case "$OUT" in *'missing from the checkout'*) pass "check reports every invalid hook, not just the first" ;; *) bad "check reports every invalid hook (got: $OUT)" ;; esac || bad "check reports every invalid hook, not just the first"
OUT="$(bash "$H" check exec 2>&1)"
printf '%s' "$OUT" | grep -q 'declares 2 hook script(s)' && pass "check counts the declared hooks" || bad "check counts the declared hooks"

# A directory name arrives from a step output, so it is input, not fact.
bash "$H" pre '../escape' >/dev/null 2>&1 && bad "a traversal-shaped skill dir is refused" || pass "a traversal-shaped skill dir is refused"
bash "$H" pre 'a/b' >/dev/null 2>&1 && bad "a nested skill dir is refused" || pass "a nested skill dir is refused"

# --- the shared reader reproduces the parser it replaced ----------------------
# #133 retires the awk reader that used to live in fm_records and the JS twin in
# validate-config.js in favour of scripts/skill_frontmatter.py. A swap of the only
# parser is exactly the change that must not be graded on "it still looks right":
# the retired program is kept here, frozen, and every fixture built above has to
# parse the same way through the new one as it did through the old. The oracle is
# test-only, so production carries one parser while the migration stays pinned.
oracle_records() {
  awk '
    function clean(s) {
      sub(/[ \t]#.*$/, "", s)
      gsub(/^[ \t]+|[ \t]+$/, "", s)
      gsub(/^["'\'']|["'\'']$/, "", s)
      return s
    }
    function beginkey(t, i,   key, rest, s, n, parts, j, v) {
      key = t; sub(/:.*/, "", key)
      rest = t; sub(/^[^:]*:[ \t]*/, "", rest)
      cur = key; curind = i; cfield = ""
      if (key == "cache") {
        if (rest != "") print "bad\tcache: must be a map of attributes, not an inline value"
        return
      }
      if (rest == "") return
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
      if (ind == 0) {
        inmeta = 0; cur = ""; cfield = ""; curind = -1
        if (txt ~ /^metadata:[ \t]*$/) { inmeta = 1; next }
        if (txt ~ /^(pre|post|cache):/) beginkey(txt, 0)
        next
      }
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
  ' "$1" | sort
}

# The record kinds and values must match. Two deliberate differences are normalised
# away first: the old reader emitted a scalar `paths:` as a `cache` record where the
# new one emits the same value as a `cachepath` record, and shape problems the old
# reader left for its caller to catch are now reported as `bad` records here. Neither
# changes what gets executed. Order within a kind may not matter either, so both
# sides are sorted.
normalise_oracle() {
  awk -F'\t' '
    $1 == "cache" && $2 == "paths" && $3 != "" { print "cachepath\t" $3; next }
    $1 == "cache" && $2 != "salt" && $2 != "key-file" && $2 != "restore-keys" { next }
    { print }
  ' | sort
}

same=0
for d in "$T"/skills/*/; do
  name="$(basename "$d")"
  [ -f "$d/SKILL.md" ] || continue
  want="$(oracle_records "$d/SKILL.md" | normalise_oracle)"
  got="$(bash "$H" records "$name" | awk -F'\t' '$1 != "bad"' | sort)"
  if [ "$want" = "$got" ]; then
    same=$((same + 1))
  else
    bad "the shared reader reproduces the retired awk parser on $name"
    printf '   oracle: %s\n   reader: %s\n' "$(printf '%s' "$want" | tr '\n' ';')" "$(printf '%s' "$got" | tr '\n' ';')"
  fi
done
[ "$same" -ge 15 ] && pass "the shared reader reproduces the retired parser on all $same fixtures" \
  || bad "the shared reader reproduces the retired parser (only $same compared)"

# The shape problems the old reader pushed onto its caller are the reader's own now,
# so at least one fixture has to arrive carrying one. cache3 declares `max-size`,
# which nothing in the old parser objected to.
bash "$H" records cache3 2>&1 | grep -q 'unknown metadata.cache key: max-size' \
  && pass "an unknown cache attribute is caught by the reader, not only the caller" \
  || bad "an unknown cache attribute is caught by the reader, not only the caller"

# --- the two callers must marshal it the same way ----------------------------
# The runtime and the gate read the same parser now, so this no longer proves the
# parsers agree. It proves something narrower but still load-bearing: that the bash
# record stream and the Node JSON mapping carry the same declarations, so a hook
# cannot be visible to one caller and invisible to the other.
VC="$PWD/scripts/validate-config.js"
agree=0
for d in "$T"/skills/*/; do
  name="$(basename "$d")"
  [ -f "$d/SKILL.md" ] || continue
  rec="$(bash "$H" records "$name")"
  B_PRE="$(printf '%s\n' "$rec" | awk -F'\t' '$1=="pre"{print $2}' | paste -sd, -)"
  B_POST="$(printf '%s\n' "$rec" | awk -F'\t' '$1=="post"{print $2}' | paste -sd, -)"
  B_PATHS="$(printf '%s\n' "$rec" | awk -F'\t' '$1=="cachepath"{print $2} $1=="cache" && $2=="paths" && $3!=""{print $3}' | paste -sd, -)"
  J="$(node -e 'const { readSkillHooks } = require(process.argv[1]); const fs = require("fs"); const h = readSkillHooks(fs.readFileSync(process.argv[2], "utf8")); process.stdout.write([h.pre.join(","), h.post.join(","), h.cache.paths.join(",")].join("|"));' "$VC" "$d/SKILL.md")"
  if [ "$B_PRE|$B_POST|$B_PATHS" = "$J" ]; then
    agree=$((agree + 1))
  else
    bad "the bash and node callers marshal the reader alike on $name (bash: '$B_PRE|$B_POST|$B_PATHS' node: '$J')"
  fi
done
[ "$agree" -ge 15 ] && pass "both callers agree on all $agree fixtures" || bad "both callers agree on all fixtures (only $agree compared)"

# --- --key is a drop-in for the awk scalar reader ---------------------------
# scripts/skill_mode.sh still reads scalars with its own awk `_fm`. #133 lists
# retiring it as optional, and that retirement is only safe once `--key` answers
# identically over the real inventory, so the comparison is made here rather than
# assumed: every skill in the repo, every scalar the runner reads off frontmatter.
PY="$PWD/scripts/skill_frontmatter.py"
scalar_mismatch=0
scalar_checked=0
for f in "$PWD"/skills/*/SKILL.md; do
  [ -f "$f" ] || continue
  for k in name category mode effort reasoning_effort max_turns best_of_n verify timeout title; do
    want="$(awk -v key="$k" -v strip="^[ \t\"']+|[ \t\"']+\$" '
      { sub(/\r$/,"") }
      /^---$/{n++; next}
      n!=1{next}
      /^[^ \t#]/{inmeta=0}
      /^metadata:/{inmeta=1}
      $0 ~ "^"key":" || (inmeta && $0 ~ "^[ \t]+"key":") {
        v=$0; sub("^[ \t]*"key":[ \t]*","",v); sub(/[ \t]*#.*$/,"",v);
        gsub(strip,"",v); print v; exit
      }' "$f")"
    got="$(python3 "$PY" --key "$k" "$f")"
    scalar_checked=$((scalar_checked + 1))
    [ "$want" = "$got" ] || scalar_mismatch=$((scalar_mismatch + 1))
  done
done
[ "$scalar_checked" -ge 100 ] || bad "--key compared against _fm on only $scalar_checked fields"
[ "$scalar_mismatch" -eq 0 ] \
  && pass "--key matches the awk _fm reader on all $scalar_checked real frontmatter fields" \
  || bad "--key disagrees with _fm on $scalar_mismatch of $scalar_checked real frontmatter fields"


# --- the runtime is inert on the real repo -----------------------------------
# No skill in this repo declares hooks yet (Phase 3, #112, adds them), so the
# gate must find nothing to complain about on the tree as it stands.
bash "$SRC" check feature >/dev/null 2>&1 && pass "the real feature skill declares no hooks" || bad "the real feature skill declares no hooks"

[ "$fail" -eq 0 ] && echo "PASS test_skill_hooks" || { echo "FAILURES in test_skill_hooks"; exit 1; }
