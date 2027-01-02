#!/usr/bin/env bash
# verify-vuln-scanner-evidence.sh - print the machine-readable evidence that
# vuln-scanner's staged scanners actually RAN (#109 Phase 3 / #112). Extracted from
# the "Verify vuln-scanner execution evidence" step, the only post hook in the
# inventory.
#
# Why it exists: the skill can describe a scan it never executed. stage-vuln-scanner.sh
# wraps each scanner so every invocation lands in /tmp/vuln-scan/executions.log, and
# the PoC gate writes /tmp/vuln-scan/poc-executions.log. This step is what makes the
# difference visible in the run log instead of in prose.
#
# Position (ADR-0001 D5): after `Run`, after `Lock git config` and `Rewrite
# placeholder model labels`, before `Restore standing instructions` and before `Capture
# skill output`, under `if: !cancelled() && steps.work.outputs.mode != ''`. It sits
# before the capture on purpose - a post hook must not be able to mutate the record
# the scorer grades.
#
# It reports, it does not gate: every branch ends in an echo, so the script exits 0
# exactly as the step did. The findings reach the operator as ::warning:: annotations.
set -uo pipefail

SKILL="${1:-}"
[ "$SKILL" = "vuln-scanner" ] || exit 0

SCAN_DIR="${VULN_SCAN_DIR:-/tmp/vuln-scan}"
EXEC_LOG="$SCAN_DIR/executions.log"
POC_LOG="$SCAN_DIR/poc-executions.log"
MANIFEST="$SCAN_DIR/prefetch.txt"

echo '--- staged scanner manifest ---'
if [ -f "$MANIFEST" ]; then cat "$MANIFEST"; else echo 'manifest=missing'; fi

echo '--- actual scanner invocations ---'
if [ -s "$EXEC_LOG" ]; then
  cat "$EXEC_LOG"
else
  echo 'executions=none'
  echo '::warning::vuln-scanner produced no machine-readable scanner invocation evidence'
fi

echo '--- per-tool execution status ---'
for tool in semgrep trufflehog osv-scanner; do
  if [ -s "$EXEC_LOG" ] && grep -q "^${tool} " "$EXEC_LOG"; then
    echo "${tool}=observed"
  else
    echo "${tool}=not-observed"
    echo "::warning::${tool} was staged but no invocation was recorded"
  fi
done
for tool in slither cargo-fuzz; do
  if [ -s "$EXEC_LOG" ] && grep -q "^${tool} " "$EXEC_LOG"; then
    echo "${tool}=observed"
  else
    echo "${tool}=not-observed-or-not-applicable"
  fi
done
if [ -s "$EXEC_LOG" ] && grep -q '^forge \[redacted\]$' "$EXEC_LOG" \
   && [ -s "$POC_LOG" ] && grep -q ' foundry-fork verified$' "$POC_LOG"; then
  echo 'foundry-poc=verified'
elif [ -s "$POC_LOG" ] && grep -q ' foundry-fork failed$' "$POC_LOG"; then
  echo 'foundry-poc=failed'
else
  echo 'foundry-poc=not-observed-or-not-applicable'
fi
echo '--- PoC gate verdicts (redacted) ---'
if [ -s "$POC_LOG" ]; then
  cat "$POC_LOG"
else
  echo 'poc-gate=not-observed-or-not-applicable'
fi
exit 0
