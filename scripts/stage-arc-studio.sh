#!/usr/bin/env bash
# stage-arc-studio.sh - install the Arc Studio CLI for the `arc-studio` skill in
# the WORKFLOW step, before the harness starts (#109 Phase 3 / #112). Extracted
# verbatim from the "Install Arc Studio CLI (arc-studio)" step, so the behaviour
# of that step is what this script has.
#
# Why a step and not in-run: the sandbox denies an in-run toolchain install, and a
# PATH export dies with the shell that made it, so the bare `arc-studio` name would
# not resolve on the next call. Only a workflow step can append to $GITHUB_PATH.
#
# The prefix is the skill's own cache root (metadata.cache paths: ~/arc-studio-cli),
# deliberately NOT ~/.npm: the Claude Code cache above it already owns ~/.npm and
# does not save again after a hit, so an npm-global install there re-downloads every
# run. A cache hit already has the prefix; a miss installs into it and the cache
# step saves the prefix at the end of the job.
#
# Unlike the five scripts/stage-*.sh this one is NOT best-effort. The step it
# replaces ends with `"$PREFIX/bin/arc-studio" --version` precisely so a failed
# install cannot go green and do nothing, and that is kept: a non-zero exit fails
# the pre step (ADR-0001 D4).
set -uo pipefail

SKILL="${1:-}"
[ "$SKILL" = "arc-studio" ] || exit 0

# The CLI pin and the Node major both live in the cache salt
# (skills/arc-studio/SKILL.md -> metadata.cache.salt). Bump them together.
readonly ARC_STUDIO_CLI_VERSION="1.1.3"

PREFIX="${ARC_STUDIO_PREFIX:-$HOME/arc-studio-cli}"
CLI="$PREFIX/bin/arc-studio"

log() { echo "stage-arc-studio: $*"; }

if ! command -v npm >/dev/null 2>&1; then
  log "ERROR npm is not on PATH - cannot stage the Arc Studio CLI"
  exit 1
fi

if [ -x "$CLI" ] && grep -qxF "$ARC_STUDIO_CLI_VERSION" < <("$CLI" --version 2>/dev/null); then
  log "cache hit ($PREFIX)"
else
  log "cache miss, installing $ARC_STUDIO_CLI_VERSION"
  if ! npm install -g --prefix "$PREFIX" "@circle-fin/arc-studio-cli@$ARC_STUDIO_CLI_VERSION" --prefer-offline; then
    log "ERROR npm install failed for @circle-fin/arc-studio-cli@$ARC_STUDIO_CLI_VERSION"
    exit 1
  fi
fi

# PATH for every later step, then prove the binary actually runs.
if [ -n "${GITHUB_PATH:-}" ]; then
  grep -qxF "$PREFIX/bin" "$GITHUB_PATH" 2>/dev/null || echo "$PREFIX/bin" >> "$GITHUB_PATH"
fi

if ! "$CLI" --version; then
  log "ERROR $CLI is not runnable after install"
  exit 1
fi
log "arc-studio CLI ready"
