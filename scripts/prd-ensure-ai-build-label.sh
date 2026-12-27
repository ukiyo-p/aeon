#!/usr/bin/env bash
# Make sure a repo has the labels prd-issues attaches before it files issues:
# ai-build, plus every complexity:S|M|L|XL|XXL label.
#
#   prd-ensure-ai-build-label.sh <owner/repo>
#     exit 0 and print "exists" when every required label is already present
#     exit 0 and print "created" when at least one missing label was created
#     exit 2 on bad input or when GitHub could not be read or written
set -euo pipefail

usage() {
  echo "usage: $0 <owner/repo>" >&2
  exit 2
}

[ $# -eq 1 ] || usage
repo=$1
[[ "$repo" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || usage

# name|description|color
REQUIRED=(
  'ai-build|Eligible for autonomous feature builds|0E8A16'
  'complexity:S|PRD complexity S (small)|0E8A16'
  'complexity:M|PRD complexity M (medium)|FBCA04'
  'complexity:L|PRD complexity L (large)|D93F0B'
  'complexity:XL|PRD complexity XL (extra large)|B60205'
  'complexity:XXL|PRD complexity XXL (extra extra large)|5319E7'
)

label_status() {
  # Percent-encode the label name for the Labels API (complexity:S → complexity%3AS).
  local encoded
  encoded=$(printf '%s' "$1" | jq -sRr @uri)
  gh api -i "repos/$repo/labels/$encoded" 2>/dev/null \
    | awk 'NR==1{sub(/\r$/, ""); print $2; exit}' || true
}

created=0
for entry in "${REQUIRED[@]}"; do
  IFS='|' read -r name description color <<<"$entry"
  case "$(label_status "$name")" in
  200) continue ;;
  404) ;;
  *) echo "could not read the $name label on $repo" >&2; exit 2 ;;
  esac

  if gh label create "$name" -R "$repo" \
    --description "$description" \
    --color "$color" >/dev/null 2>&1; then
    created=1
    continue
  fi

  # Someone else may have created it in the meantime.
  if [ "$(label_status "$name")" = 200 ]; then
    continue
  fi
  echo "could not create the $name label on $repo" >&2
  exit 2
done

if [ "$created" -eq 1 ]; then
  echo created
else
  echo exists
fi
