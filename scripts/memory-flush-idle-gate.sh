#!/usr/bin/env bash
# memory-flush-idle-gate.sh - the idle gate for the `memory-flush` skill (#109
# Phase 3 / #112). Extracted from the "Idle gate (memory-flush)" step, which is
# the only per-skill step in the run workflow that produces an OUTPUT the job
# branches on.
#
# What it does: `scripts/memory_prep.py idle` exits 0 when there is nothing new to
# flush, and this hook then writes `skip=true` so the `Run` step is skipped.
#
# The output contract (ADR-0001 D4): the hook writes $GITHUB_OUTPUT itself, because
# that file belongs to the step running it. Phase 4 (#113) moves `Run`'s condition
# from `steps.idle.outputs.skip != 'true'` to `steps.skill_pre.outputs.skip !=
# 'true'`, and the generic pre step is the step that runs this script, so the key
# lands in the right place with no change here. scripts/skill-hooks.sh only echoes
# a notice when it sees `skip=true` in the file.
#
# Exit status is deliberately 0 in every branch, as it is today: an unparseable
# watermark must not abort the job before the harness runs, it must just not skip.
set -uo pipefail

SKILL="${1:-}"
[ "$SKILL" = "memory-flush" ] || exit 0

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PREP="$ROOT/scripts/memory_prep.py"

log() { echo "memory-flush-idle-gate: $*"; }

if [ ! -f "$PREP" ]; then
  log "WARN $PREP missing - running memory-flush rather than skipping it"
  exit 0
fi

if ! command -v python3 >/dev/null 2>&1; then
  log "WARN no python3 - running memory-flush rather than skipping it"
  exit 0
fi

if python3 "$PREP" idle; then
  if [ -n "${GITHUB_OUTPUT:-}" ]; then
    echo "skip=true" >>"$GITHUB_OUTPUT"
  else
    log "GITHUB_OUTPUT unset (not a workflow step) - recording the skip on stdout only"
  fi
  echo "::notice::memory-flush skipped: no new log entries since the last flush"
else
  log "idle gate says there is work to flush"
fi
exit 0
