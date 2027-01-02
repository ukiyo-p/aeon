#!/usr/bin/env bash
# stage-weekly-card-rasterizer.sh - give the `weekly-card` skill a rasterizer so
# render_card.py can emit the PNG copy next to the SVG (#109 Phase 3 / #112).
# Extracted from the "Stage weekly-card rasterizer" step.
#
# Why a step and not in-run: apt needs root, and the agent allowlist blocks in-run
# pip/apt, so librsvg2-bin (rsvg-convert) has to be installed before the harness
# starts. render_card.py's fallback picks the binary up from PATH.
#
# Best-effort, like the step it replaces: without a rasterizer the skill ships the
# SVG alone, which is a degraded run, not a failed one. So the apt outcome is
# logged and the script exits 0 either way.
#
# The bound is load-bearing and it came across with the body. The step carried
# `timeout-minutes: 5`; ADR-0001 D4 moves that into the script, because `|| true`
# catches a non-zero exit but not a hang on the dpkg lock, and an apt stall would
# otherwise eat the job wall. One `timeout` wraps BOTH commands so the 300 s covers
# the pair, exactly as the step's timeout-minutes covered the pair.
#
# The step matched `steps.skilldir.outputs.legacy == 'weekly-aeoncard'`, a dispatch
# key. Hooks resolve from skills/<dir>/SKILL.md, so the guard is on the directory
# name and the legacy alias needs no special case (ADR-0001, Consequences/Gained).
set -uo pipefail

SKILL="${1:-}"
[ "$SKILL" = "weekly-card" ] || exit 0

readonly APT_WALL_SECONDS=300
readonly DPkg_LOCK_TIMEOUT=120

log() { echo "stage-weekly-card-rasterizer: $*"; }

if ! command -v apt-get >/dev/null 2>&1; then
  log "WARN no apt-get on this runner - skipping, the card ships as SVG only"
  exit 0
fi

SUDO=""
if [ "$(id -u)" -ne 0 ]; then
  if command -v sudo >/dev/null 2>&1; then
    SUDO="sudo"
  else
    log "WARN not root and no sudo - skipping, the card ships as SVG only"
    exit 0
  fi
fi

if ! command -v timeout >/dev/null 2>&1; then
  log "WARN no timeout(1) to bound the apt wall - running unbounded"
  $SUDO apt-get -o "DPkg::Lock::Timeout=$DPkg_LOCK_TIMEOUT" update -qq \
    && $SUDO apt-get -o "DPkg::Lock::Timeout=$DPkg_LOCK_TIMEOUT" install -y -qq librsvg2-bin \
    || log "WARN librsvg2-bin unavailable - the card ships as SVG only"
  exit 0
fi

if timeout "$APT_WALL_SECONDS" sh -c \
  "$SUDO apt-get -o DPkg::Lock::Timeout=$DPkg_LOCK_TIMEOUT update -qq && \
   $SUDO apt-get -o DPkg::Lock::Timeout=$DPkg_LOCK_TIMEOUT install -y -qq librsvg2-bin"; then
  if command -v rsvg-convert >/dev/null 2>&1; then
    log "rsvg-convert ready"
  else
    log "WARN apt reported success but rsvg-convert is not on PATH"
  fi
else
  log "WARN librsvg2-bin not installed (apt failed or hit the ${APT_WALL_SECONDS}s bound) - the card ships as SVG only"
fi
exit 0
