#!/usr/bin/env bash
# test_harness_envelope — coverage for harness-adapter/lib/envelope.sh.
#
# Unparseable adapter output is a failed run, never a schema-valid success
# envelope. These tests pin the diagnostic marker, exit status, and stdout
# withholding so malformed output cannot become a published deliverable.
#
# The marker is retained because .github/workflows/aeon.yml surfaces it in the
# step log alongside the normal failure diagnostics.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=harness-adapter/lib/envelope.sh
. "$ROOT/harness-adapter/lib/envelope.sh"

fail=0
ok(){ echo "ok   - $1"; }
bad(){ echo "FAIL - $1"; fail=1; }

RH_TMPDIR=$(mktemp -d "${TMPDIR:-/tmp}/envelope-test.XXXXXX")
export RH_TMPDIR
trap 'rm -rf "$RH_TMPDIR"' EXIT

# ── emit_envelope ────────────────────────────────────────────────────────────
OUT=$(emit_envelope "hello" 1 2 3 4)
[ "$(jq -r '.result' <<<"$OUT")" = "hello" ] \
  && ok "emit_envelope carries the result text" \
  || bad "emit_envelope carries the result text"
[ "$(jq -r '.usage.input_tokens' <<<"$OUT")" = "1" ] \
  && ok "emit_envelope carries the token counts" \
  || bad "emit_envelope carries the token counts"

# Non-numeric extractions must land as 0, not as a string that breaks the contract.
emit_envelope "x" "n/a" "" 3 4 | validate_envelope \
  && ok "emit_envelope coerces non-numeric usage back to 0" \
  || bad "emit_envelope coerces non-numeric usage back to 0"

# ── validate_envelope ────────────────────────────────────────────────────────
echo '{"result":"x","usage":{"input_tokens":0,"output_tokens":0,"cache_read_input_tokens":0,"cache_creation_input_tokens":0}}' \
  | validate_envelope && ok "validate_envelope accepts a well-formed envelope" \
  || bad "validate_envelope accepts a well-formed envelope"

for bogus in '{"usage":{"input_tokens":0,"output_tokens":0,"cache_read_input_tokens":0,"cache_creation_input_tokens":0}}' \
             '{"result":42,"usage":{"input_tokens":0,"output_tokens":0,"cache_read_input_tokens":0,"cache_creation_input_tokens":0}}' \
             '{"result":"x","usage":{"input_tokens":"lots","output_tokens":0,"cache_read_input_tokens":0,"cache_creation_input_tokens":0}}' \
             '{"result":"x"}' \
             'not json at all'; do
  if echo "$bogus" | validate_envelope 2>/dev/null; then
    bad "validate_envelope rejects: $(cut -c1-48 <<<"$bogus")"
  else
    ok "validate_envelope rejects: $(cut -c1-48 <<<"$bogus")"
  fi
done

# ── wrap_raw_output ──────────────────────────────────────────────────────────
printf 'plain text' > "$RH_TMPDIR/a"; printf '{"error":"boom"}' > "$RH_TMPDIR/b"
printf 'two\nlines\n\n' > "$RH_TMPDIR/c"; printf '' > "$RH_TMPDIR/d"
printf 'unicode -> OK "quoted" \\back' > "$RH_TMPDIR/e"
for f in a b c d e; do
  out="$RH_TMPDIR/out-$f"; err="$RH_TMPDIR/err-$f"
  RH_HARNESS=vibe wrap_raw_output < "$RH_TMPDIR/$f" >"$out" 2>"$err"
  rc=$?
  [ $rc -eq 3 ] \
    && ok "wrap_raw_output exits 3 (case $f)" \
    || bad "wrap_raw_output exit (case $f): expected 3, got $rc"
  [ ! -s "$out" ] \
    && ok "wrap_raw_output withholds stdout (case $f)" \
    || bad "wrap_raw_output emitted stdout (case $f)"
done

grep -q 'rh-wrap-fallback:' "$RH_TMPDIR/err-a" \
  && ok "wrap_raw_output emits the rh-wrap-fallback marker on stderr" \
  || bad "wrap_raw_output emits the rh-wrap-fallback marker on stderr"
grep -q 'harness=vibe' "$RH_TMPDIR/err-a" \
  && ok "marker names the harness (RH_HARNESS)" \
  || bad "marker names the harness (RH_HARNESS)"
grep -q 'plain text' "$RH_TMPDIR/err-a" \
  && ok "raw output is retained in the diagnostic" \
  || bad "raw output is missing from the diagnostic"
RH_HARNESS= wrap_raw_output < "$RH_TMPDIR/a" >/dev/null 2>"$RH_TMPDIR/err-unknown"
rc=$?
[ $rc -eq 3 ] \
  && ok "wrap_raw_output exits 3 when RH_HARNESS is unset" \
  || bad "wrap_raw_output exit with unknown harness: expected 3, got $rc"
grep -q 'harness=unknown' "$RH_TMPDIR/err-unknown" \
  && ok "marker degrades to harness=unknown when RH_HARNESS is unset" \
  || bad "marker degrades to harness=unknown when RH_HARNESS is unset"

# ── run-harness rejects unparseable adapter output ───────────────────────────
HA="$RH_TMPDIR/ha"
cp -R "$ROOT/harness-adapter" "$HA"
printf 'echo "a plausible sounding answer"\n' > "$HA/adapters/stubtest.sh"
envout=$(echo "prompt" | bash "$HA/run-harness" stubtest --mode write --timeout 30 2>"$RH_TMPDIR/rh.err")
rc=$?
[ $rc -eq 3 ] \
  && ok "run-harness exits 3 on unparseable adapter output" \
  || bad "run-harness exit on unparseable output: expected 3, got $rc"
[ -z "$envout" ] \
  && ok "run-harness withholds unparseable adapter output" \
  || bad "run-harness emitted unparseable adapter output"
if [ -n "$envout" ] && printf '%s\n' "$envout" | validate_envelope; then
  bad "raw adapter output must not pass validate_envelope"
else
  ok "raw adapter output is not accepted as an envelope"
fi
grep -q 'rh-wrap-fallback:' "$RH_TMPDIR/rh.err" \
  && ok "marker reaches run-harness stderr" \
  || bad "marker reaches run-harness stderr"
# A harness that ignores TERM is still stopped: timeout -k escalates to KILL, and
# run-harness reports that as the timeout (124), not a bare 137.
printf 'trap "" TERM\nsleep 30\n' > "$HA/adapters/stubhang.sh"
t0=$SECONDS
echo "prompt" | RH_KILL_AFTER=1 bash "$HA/run-harness" stubhang --mode write --timeout 1 >/dev/null 2>"$RH_TMPDIR/hang.err"
rc=$?
[ $rc -eq 124 ] && [ $((SECONDS - t0)) -lt 15 ] \
  && ok "TERM-ignoring harness is killed and reported as timeout 124" \
  || bad "TERM-ignoring harness: expected 124 within 15s, got rc=$rc after $((SECONDS - t0))s"

# ── liveness heartbeat ───────────────────────────────────────────────────────
# A long run must show it is alive: RH_HEARTBEAT=1 on a 3s hang emits at least
# one heartbeat naming the harness and the wall-clock budget.
echo "prompt" | RH_HEARTBEAT=1 RH_KILL_AFTER=1 bash "$HA/run-harness" stubhang --mode write --timeout 3 >/dev/null 2>"$RH_TMPDIR/hb.err"
rc=$?
[ $rc -eq 124 ] \
  && ok "heartbeat run still reports timeout 124" \
  || bad "heartbeat run: expected 124, got $rc"
grep -Eq 'rh-heartbeat: stubhang still running, [0-9]+s/3s budget' "$RH_TMPDIR/hb.err" \
  && ok "heartbeat lines name the harness and the budget" \
  || bad "no heartbeat line with budget text: $(cat "$RH_TMPDIR/hb.err")"

echo "prompt" | RH_HEARTBEAT=0 RH_KILL_AFTER=1 bash "$HA/run-harness" stubhang --mode write --timeout 2 >/dev/null 2>"$RH_TMPDIR/hb-off.err"
rc=$?
if [ $rc -eq 124 ] && ! grep -q 'rh-heartbeat:' "$RH_TMPDIR/hb-off.err"; then
  ok "RH_HEARTBEAT=0 disables the heartbeat"
else
  bad "RH_HEARTBEAT=0: rc=$rc stderr=$(cat "$RH_TMPDIR/hb-off.err")"
fi

# A short successful run emits zero heartbeat lines (default interval 60s).
printf 'echo '\''{"result":"ok","usage":{"input_tokens":1,"output_tokens":1,"cache_read_input_tokens":0,"cache_creation_input_tokens":0}}'\''\n' > "$HA/adapters/stubok.sh"
echo "prompt" | bash "$HA/run-harness" stubok --mode write --timeout 30 >/dev/null 2>"$RH_TMPDIR/ok.err"
rc=$?
if [ $rc -eq 0 ] && ! grep -q 'rh-heartbeat:' "$RH_TMPDIR/ok.err"; then
  ok "short successful run emits no heartbeat"
else
  bad "short success: rc=$rc stderr=$(cat "$RH_TMPDIR/ok.err")"
fi

# ── failure-evidence dump (rh-debug-files) ───────────────────────────────────
# The core "evidence survives timeout" contract: a registered scratch file is
# dumped to stderr (rh-debug: prefixed) BEFORE the scratch dir is deleted.
cat > "$HA/adapters/stubreg.sh" <<'STUB'
printf 'sentinel-evidence-XYZ\n' > "$RH_TMPDIR/evidence.txt"
printf '%s\n' "$RH_TMPDIR/evidence.txt" >> "$RH_TMPDIR/rh-debug-files"
trap "" TERM
sleep 30
STUB
mkdir -p "$RH_TMPDIR/tmpdir"
echo "prompt" | TMPDIR="$RH_TMPDIR/tmpdir" RH_KILL_AFTER=1 bash "$HA/run-harness" stubreg --mode write --timeout 2 >/dev/null 2>"$RH_TMPDIR/reg.err"
rc=$?
[ $rc -eq 124 ] \
  && ok "registered-evidence hang reports timeout 124" \
  || bad "stubreg timeout: expected 124, got $rc"
grep -q 'rh-debug:' "$RH_TMPDIR/reg.err" && grep -q 'sentinel-evidence-XYZ' "$RH_TMPDIR/reg.err" \
  && ok "timeout dumps the registered evidence file (rh-debug: prefixed)" \
  || bad "evidence missing from timeout stderr: $(cat "$RH_TMPDIR/reg.err")"
# The canonical error line stays LAST so the workflow's ::error:: tail and
# gateway-error.sh's last-line fallback keep working.
[ "$(tail -n 1 "$RH_TMPDIR/reg.err")" = "error: harness run exceeded --timeout 2s" ] \
  && ok "canonical error line stays the last stderr line after the dump" \
  || bad "last stderr line: $(tail -n 1 "$RH_TMPDIR/reg.err")"
# Scratch cleanup: no run-harness.* dir left under the run's TMPDIR.
if [ -z "$(find "$RH_TMPDIR/tmpdir" -maxdepth 1 -name 'run-harness.*')" ]; then
  ok "scratch tmpdir removed after the failed run"
else
  bad "run-harness.* scratch dir left behind in $RH_TMPDIR/tmpdir"
fi

# Any non-zero rc dumps, not just timeouts (covers OOM-137 / external kills).
cat > "$HA/adapters/stubreg7.sh" <<'STUB'
printf 'sentinel-exit7-ABC\n' > "$RH_TMPDIR/evidence.txt"
printf '%s\n' "$RH_TMPDIR/evidence.txt" >> "$RH_TMPDIR/rh-debug-files"
exit 7
STUB
echo "prompt" | bash "$HA/run-harness" stubreg7 --mode write --timeout 30 >/dev/null 2>"$RH_TMPDIR/reg7.err"
rc=$?
[ $rc -eq 7 ] && grep -q 'rh-debug:' "$RH_TMPDIR/reg7.err" && grep -q 'sentinel-exit7-ABC' "$RH_TMPDIR/reg7.err" \
  && ok "non-timeout failure (exit 7) also dumps the evidence" \
  || bad "stubreg7: rc=$rc stderr=$(cat "$RH_TMPDIR/reg7.err")"

# Directory entry = newest regular file beneath (qwen's session id is unknown
# pre-run, so only the parent dir can be registered).
mkdir -p "$RH_TMPDIR/chats"
printf 'old-session-content\n' > "$RH_TMPDIR/chats/old.jsonl"
printf 'new-session-content\n' > "$RH_TMPDIR/chats/new.jsonl"
touch -d '2020-01-01 00:00:00' "$RH_TMPDIR/chats/old.jsonl"
printf '%s\n' "$RH_TMPDIR/chats" > "$RH_TMPDIR/rh-debug-files"
rh_dump_debug_files 2>"$RH_TMPDIR/dir.err"
grep -q 'new-session-content' "$RH_TMPDIR/dir.err" && ! grep -q 'old-session-content' "$RH_TMPDIR/dir.err" \
  && ok "directory entry dumps only the newest file beneath" \
  || bad "directory entry dump: $(cat "$RH_TMPDIR/dir.err")"

echo "---"
[ $fail -eq 0 ] && echo "All harness envelope tests passed." || echo "FAILURES"
exit $fail
