#!/usr/bin/env bash
# install-foundry.sh - repo-owned Foundry installer, the replacement for the three
# `uses: foundry-rs/foundry-toolchain` steps in the run workflow (ADR-0001 D3,
# #109 Phase 3 / #112). Declared as a `metadata.pre` hook by vuln-scanner,
# sc-audit and deploy-uni-hook.
#
# Why this is a script and not an action: a `uses:` step cannot be called from a
# `run:` block, so as long as Foundry is an action the workflow keeps a per-skill
# step for each of the three skills. Converting it to repo-owned shell is what
# lets those steps go away (66 -> 54).
#
# Why a pin and a checksum: all three steps passed `version: stable`, which
# floats - a run is not reproducible against a moving toolchain, and the
# deploy-uni-hook step comment records the earlier `curl https://foundry.paradigm.xyz |
# bash` path getting rate-limited on shared runner IPs, the stage script swallowing
# the failure, and a deploy run going GREEN having installed nothing. So: one
# pinned release tag, the sha256 of each release tarball from the tag's own
# `.sha256` asset, and a fail-closed `forge` check at the end. A non-zero exit
# here fails the pre step (ADR-0001 D4 keeps `continue-on-error` out of the
# schema), which is the point: a skill cannot claim a PoC it had no forge for.
#
# Unlike scripts/stage-*.sh this does NOT self-guard on `$1`. The hook runtime
# only runs it for a skill that declares it, so a name guard here would turn a
# fourth declaration into exactly the failure the pin exists to prevent: a silent
# exit 0 with no toolchain. `$1` is used only to label the log.
#
# Cached runs: the actions/cache step in front of it (metadata.cache paths:
# ~/.foundry) restores the release tarball, not trusted binaries. A run can write
# to that directory, so the tarball is checked against the pin every time and the
# bin directory is rebuilt from it. A warm cache saves the download only.
#
# Bumping Foundry: change FOUNDRY_VERSION, then replace both digests with the
# values from https://github.com/foundry-rs/foundry/releases/tag/<new-tag> (the
# foundry_<tag>_linux_amd64.sha256 and ..._linux_arm64.sha256 assets), and bump
# the `salt` in the three skills' metadata.cache so a stale cache cannot serve the
# old binaries.
set -uo pipefail

FOUNDRY_VERSION="v1.11.0"

# sha256 of foundry_${FOUNDRY_VERSION}_linux_<arch>.tar.gz, published by the
# release itself as foundry_${FOUNDRY_VERSION}_linux_<arch>.sha256.
readonly CHECKSUM_AMD64="efd0d8fedb6d8d07c33a66ce3743fe146b63d5f7f673f3e5b77538a0e9088b99"
readonly CHECKSUM_ARM64="cd35b56bfe3522b5cf2c60315ae687ae25a271abe0dcfbecd19712a3eb606c9c"

# The binaries the tarball ships. forge is the one the skills gate on; the rest
# come along in the same archive and are needed by the same arms (cast/anvil for
# fork simulation, chisel for opcode spelunking).
readonly FOUNDRY_BINARIES=(forge cast anvil chisel)

PREFIX="${FOUNDRY_PREFIX:-$HOME/.foundry}"
BIN="$PREFIX/bin"

log() { echo "install-foundry: $*"; }
fail() { log "ERROR $*"; return 1; }

# --- arch -------------------------------------------------------------------
# The runner is ubuntu-latest, so amd64 or arm64. Anything else fails closed
# rather than downloading a tarball the loader cannot run.
case "$(uname -m)" in
  x86_64 | amd64) ARCH="amd64"; EXPECTED="$CHECKSUM_AMD64" ;;
  aarch64 | arm64) ARCH="arm64"; EXPECTED="$CHECKSUM_ARM64" ;;
  *)
    log "ERROR unsupported architecture $(uname -m): no pinned Foundry digest for it"
    exit 1
    ;;
esac

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

TARBALL="foundry_${FOUNDRY_VERSION}_linux_${ARCH}.tar.gz"
URL="https://github.com/foundry-rs/foundry/releases/download/${FOUNDRY_VERSION}/${TARBALL}"

CACHED="$PREFIX/cache/$TARBALL"
digest_of() { sha256sum "$1" | cut -d' ' -f1; }

if [ -f "$CACHED" ] && [ "$(digest_of "$CACHED")" = "$EXPECTED" ]; then
  log "cache hit ($FOUNDRY_VERSION), checksum verified"
  cp "$CACHED" "$TMP/$TARBALL" || exit 1
else
  log "downloading Foundry $FOUNDRY_VERSION (linux_$ARCH)"
  if ! curl -fsSL --retry 3 --retry-delay 5 --max-time 600 -o "$TMP/$TARBALL" "$URL"; then
    log "ERROR download failed: $URL"
    exit 1
  fi
  actual="$(digest_of "$TMP/$TARBALL")"
  if [ "$actual" != "$EXPECTED" ]; then
    log "ERROR checksum mismatch for $TARBALL"
    log "  expected $EXPECTED"
    log "  actual   $actual"
    rm -f "$TMP/$TARBALL"
    exit 1
  fi
  log "checksum verified"
  mkdir -p "$PREFIX/cache" && cp "$TMP/$TARBALL" "$CACHED" || log "WARN could not cache the tarball"
fi

if ! tar -xzf "$TMP/$TARBALL" -C "$TMP"; then
  log "ERROR could not extract $TARBALL"
  exit 1
fi

# Rebuilt from scratch: this directory goes on PATH, so nothing else may be in it.
rm -rf "$BIN"
mkdir -p "$BIN" || exit 1
moved=0
for name in "${FOUNDRY_BINARIES[@]}"; do
  if [ -f "$TMP/$name" ]; then
    mv -f "$TMP/$name" "$BIN/$name" && chmod +x "$BIN/$name" && moved=$((moved + 1))
  fi
done
[ "$moved" -gt 0 ] || { log "ERROR tarball carried none of: ${FOUNDRY_BINARIES[*]}"; exit 1; }
log "installed $moved binaries -> $BIN"

# Make the toolchain resolvable in every LATER step, including `claude -p` and the
# fresh shell it spawns per Bash call - an in-run `export PATH` dies with that
# shell, which is the whole reason staging happens in a step.
if [ -n "${GITHUB_PATH:-}" ]; then
  grep -qxF "$BIN" "$GITHUB_PATH" 2>/dev/null || echo "$BIN" >> "$GITHUB_PATH"
fi
export PATH="$BIN:$PATH"

# Fail closed. This is the check the old `curl | bash` path never had.
if [ ! -x "$BIN/forge" ] || ! "$BIN/forge" --version >/dev/null 2>&1; then
  log "ERROR forge is still absent or unrunnable after install - failing the hook rather than letting the run go green without a toolchain"
  exit 1
fi

log "forge ready: $("$BIN/forge" --version 2>/dev/null | head -1)"
