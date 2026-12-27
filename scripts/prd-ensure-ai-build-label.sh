#!/usr/bin/env bash
# Ensure the target repo has an `ai-build` label so prd-issues can attach it to
# every issue it creates. Creates the label when missing; never invents other
# labels.
#
#   prd-ensure-ai-build-label.sh <owner/repo>
#     exit 0 and print "exists" when the label is already present
#     exit 0 and print "created" when it was created
#     exit 2 on bad input or when GitHub could not be read/written
set -euo pipefail

usage() {
  echo "usage: $0 <owner/repo>" >&2
  exit 2
}

[ $# -eq 1 ] || usage
repo=$1
[[ "$repo" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || usage

if ! labels=$(gh label list -R "$repo" --limit 100 --json name 2>/dev/null); then
  echo "could not list labels on $repo" >&2
  exit 2
fi

if printf '%s' "$labels" | jq -e '
  [.[] | (.name // "") | ascii_downcase] | index("ai-build") != null
' >/dev/null; then
  echo exists
  exit 0
fi

# --force upserts if a race created it between list and create.
if ! gh label create ai-build -R "$repo" \
  --description "Eligible for autonomous feature builds" \
  --color "0E8A16" \
  --force >/dev/null 2>&1; then
  echo "could not create ai-build label on $repo" >&2
  exit 2
fi

echo created
