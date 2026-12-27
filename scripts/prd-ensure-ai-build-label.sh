#!/usr/bin/env bash
# Make sure a repo has the ai-build label before prd-issues files issues there.
#
#   prd-ensure-ai-build-label.sh <owner/repo>
#     exit 0 and print "exists" when the label is already present
#     exit 0 and print "created" when it was created
#     exit 2 on bad input or when GitHub could not be read or written
set -euo pipefail

usage() {
  echo "usage: $0 <owner/repo>" >&2
  exit 2
}

[ $# -eq 1 ] || usage
repo=$1
[[ "$repo" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || usage

label_status() {
  gh api -i "repos/$repo/labels/ai-build" 2>/dev/null | awk 'NR==1{sub(/\r$/, ""); print $2; exit}' || true
}

case "$(label_status)" in
200) echo exists; exit 0 ;;
404) ;;
*) echo "could not read the ai-build label on $repo" >&2; exit 2 ;;
esac

if gh label create ai-build -R "$repo" \
  --description "Eligible for autonomous feature builds" \
  --color "0E8A16" >/dev/null 2>&1; then
  echo created
  exit 0
fi

# Someone else may have created it in the meantime.
if [ "$(label_status)" = 200 ]; then
  echo exists
  exit 0
fi
echo "could not create the ai-build label on $repo" >&2
exit 2
