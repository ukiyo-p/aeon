#!/usr/bin/env bash
# One log writer for every skill run, so a run's three records agree.
#
# A skill run leaves three artifacts: the captured output in
# output/.chains/<skill>.md (what the health scorer grades and the next chain
# step consumes), the "### <skill>" entry in memory/logs/YYYY-MM-DD.md (what the
# next run dedupes against), and the ./notify message (what the operator reads).
# Before this script each was written by a different rule, so a fact could be
# present in one and missing from another - and the same run could be logged by
# the skill in write mode but by the workflow in read-only mode, in two shapes.
#
#   skill-log.sh append --skill <name> [--mode write|read-only] [--status TOKEN]
#                       [--run-id ID] [--utc TS] [--body-file PATH|-]
#                       [--log-dir DIR] [--log FILE] [--stdout]
#     Appends one envelope to <log-dir>/YYYY-MM-DD.md (default memory/logs), or
#     to FILE when --log names one - a caller that already resolved today's path
#     (the workflow's read-only guard) must not resolve it a second time, or a
#     run that crosses midnight gets its entry in a different file than it
#     checked for a duplicate.
#
#       ### <skill>
#       - time: 2026-12-30T09:46:12Z
#       - run: 1234567890
#       - mode: read-only
#       - status: FEATURE_OK
#       <body>
#
#     A second append for the same skill AND the same run id is refused: a run
#     that logs itself and a workflow that logs on its behalf must not both land.
#     A "### <skill>" heading inside the body is stripped, so one entry has one
#     heading - the shape diel-cloud-doctor's heading-level check expects.
#
#   skill-log.sh verify --skill <name> [--log FILE] [--chain FILE]
#                       [--notify FILE] [--field status|targets|skips|envelope|all]
#     Compares one run's records on the facts that must not disagree: the status
#     token, the number of distinct owner/repo targets, and the number of skip
#     lines. exit 0 when they agree (or when a record does not exist yet, which
#     is an unmigrated run, not a disagreement); exit 1 with one line per
#     mismatch; exit 2 on bad arguments.
#
# Both modes call this same script, which is the point: a write-mode skill calls
# it, and diel-cloud.yml's read-only guard calls it for a run that cannot write.
set -euo pipefail

usage() {
  echo "usage: $0 append --skill NAME [--mode M] [--status TOKEN] [--run-id ID] [--utc TS] [--body-file PATH|-] [--log-dir DIR] [--log FILE] [--stdout]" >&2
  echo "       $0 verify --skill NAME [--log FILE] [--chain FILE] [--notify FILE] [--field F]" >&2
  exit 2
}

cmd="${1:-}"
[ -n "$cmd" ] || usage
shift

# A status token is upper case by contract, so verify can find it in a record
# that carries no envelope of its own (a skill's prose output names its token).
TOKEN_RE='^[[:space:]#*`-]*([A-Z][A-Z0-9_]{2,60})[[:space:]`*.,)-]*$'

skill=""
mode="write"
status=""
run_id="${GITHUB_RUN_ID:-local}"
utc=""
body_file=""
log_dir="memory/logs"
to_stdout=0
log_file=""
chain_file=""
notify_file=""
field="all"

while [ $# -gt 0 ]; do
  case "$1" in
    --skill) skill="${2:-}"; shift 2 ;;
    --mode) mode="${2:-}"; shift 2 ;;
    --status) status="${2:-}"; shift 2 ;;
    --run-id) run_id="${2:-}"; shift 2 ;;
    --utc) utc="${2:-}"; shift 2 ;;
    --body-file) body_file="${2:-}"; shift 2 ;;
    --log-dir) log_dir="${2:-}"; shift 2 ;;
    --log) log_file="${2:-}"; shift 2 ;;
    --chain) chain_file="${2:-}"; shift 2 ;;
    --notify) notify_file="${2:-}"; shift 2 ;;
    --field) field="${2:-}"; shift 2 ;;
    --stdout) to_stdout=1; shift ;;
    *) usage ;;
  esac
done

[ -n "$skill" ] || usage
case "$skill" in
  *[!a-zA-Z0-9._-]*) echo "skill-log: invalid skill name '$skill'" >&2; exit 2 ;;
esac

# The first bare upper-case token in a file, or the empty string. A line that
# does not match yields no capture at all, so an empty result is a miss and not
# a hit - only a non-empty token is returned.
bare_token() {
  local file="$1" line token
  while IFS= read -r line; do
    token=$(printf '%s\n' "$line" | sed -nE "s/$TOKEN_RE/\1/p")
    [ -n "$token" ] && { printf '%s\n' "$token"; return 0; }
  done <"$file"
  return 0
}

# The first bare upper-case token in a file that actually reads as a status,
# or the caller's fallback. Heading markers, prose words that happen to be upper
# case, and priority tags are not statuses.
scan_token() {
  local token
  token="$(bare_token "$1")"
  case "$token" in
    '' | UTC | TODO | NOTE | NOTEABLE | WARNING | ERROR | CRITICAL | ISSUE | P0 | P1 | P2 | P3 | OK | AI | API | CI | ADR | PR | SHA | TTP)
      printf '%s\n' "$2"
      return 0
      ;;
  esac
  printf '%s\n' "$token"
}

derive_status() {
  scan_token "$1" RUN_UNSET
}

# owner/repo targets, deduped. Skips and headings are excluded so a record that
# lists a target twice agrees with one that names it once.
count_targets() {
  grep -ohE '[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+' "$1" 2>/dev/null |
    grep -vE '^(output|memory|scripts|skills|docs|apps|crates|services|tests|\.github|src|bin|lib|infra)/' |
    grep -vE '/'$'\t' | sort -u | wc -l | tr -d '[:space:]' || true
}

count_skips() {
  grep -cE '(_SKIP[: ]|SKIP[: ]|skipped)' "$1" 2>/dev/null || true
}

case "$cmd" in
append)
  case "$mode" in
    write | read-only) ;;
    *) echo "skill-log: mode must be write or read-only, got '$mode'" >&2; exit 2 ;;
  esac

  body=""
  body_mine=0
  if [ -n "$body_file" ] && [ "$body_file" != "-" ]; then
    [ -f "$body_file" ] || { echo "skill-log: no such body file: $body_file" >&2; exit 2; }
    body="$body_file"
  elif [ "$body_file" = "-" ]; then
    body="$(mktemp)"
    body_mine=1
    cat >"$body"
  else
    body="$(mktemp)"
    body_mine=1
    : >"$body"
  fi

  tmp="$(mktemp)"
  # One heading per entry: drop a body's own "### <skill>" heading line.
  grep -vE "^###[[:space:]]+${skill}[[:space:]]*\$" "$body" >"$tmp" || : >"$tmp"

  if [ -z "$status" ]; then
    status="$(derive_status "$tmp")"
  fi
  case "$status" in
    *[!A-Z0-9_]*) echo "skill-log: status must be an upper-case token, got '$status'" >&2; exit 2 ;;
  esac
  [ -n "$utc" ] || utc="$(date -u +%FT%TZ)"

  entry="$(mktemp)"
  {
    printf '\n### %s\n' "$skill"
    printf -- '- time: %s\n' "$utc"
    printf -- '- run: %s\n' "$run_id"
    printf -- '- mode: %s\n' "$mode"
    printf -- '- status: %s\n' "$status"
    if [ -s "$tmp" ]; then
      # Bullets and prose both survive; the envelope lines above are the fixed
      # part, the body stays the skill's own structure.
      cat "$tmp"
    else
      printf -- '- (no output recorded)\n'
    fi
    printf '\n'
  } >"$entry"

  # Only the files this call created. A --body-file the caller named stays on
  # disk: one body is often logged more than once, and deleting the caller's file
  # made the next call fail with "no such body file".
  cleanup() {
    if [ "$body_mine" -eq 1 ]; then rm -f "$body"; fi
    rm -f "$tmp" "$entry"
  }
  trap cleanup EXIT

  if [ "$to_stdout" -eq 1 ]; then
    cat "$entry"
    exit 0
  fi

  [ -n "$log_dir" ] || log_dir="memory/logs"
  if [ -n "$log_file" ]; then
    # --log wins: the caller resolved today's file, so the duplicate check below
    # and the write land on exactly the file it inspected.
    log="$log_file"
    mkdir -p "$(dirname "$log")"
  else
    mkdir -p "$log_dir"
    log="${log_dir}/$(date -u +%Y-%m-%d).md"
  fi
  if [ -f "$log" ] &&
    awk -v s="### $skill" -v r="- run: $run_id" '
      $0 == s { inblock = 1; next }
      /^###[[:space:]]/ { inblock = 0 }
      inblock && $0 == r { found = 1; exit }
      END { exit !found }
    ' "$log"; then
    echo "skill-log: $skill already logged for run $run_id; not appending a duplicate" >&2
    exit 0
  fi
  cat "$entry" >>"$log"
  echo "skill-log: appended $skill run=$run_id status=$status to $log"
  ;;

verify)
  [ -n "$log_file" ] || log_file="memory/logs/$(date -u +%Y-%m-%d).md"
  [ -n "$chain_file" ] || chain_file="output/.chains/${skill}.md"
  case "$field" in
    all | status | targets | skips | envelope) ;;
    *) usage ;;
  esac
  [ -f "$log_file" ] || { echo "verify: no log file at $log_file"; exit 0; }

  block="$(mktemp)"
  trap 'rm -f "$block"' EXIT
  # Only the run's latest entry for this skill, up to the next heading. Earlier
  # entries from other runs of the same day must not contribute status, targets
  # or skip lines; keeping them made grep -m1 read the oldest status instead.
  awk -v s="### $skill" '
    $0 == s { block = $0 "\n"; grab = 1; next }
    /^###[[:space:]]/ { grab = 0 }
    grab { block = block $0 "\n" }
    END { printf "%s", block }
  ' "$log_file" >"$block"
  if [ ! -s "$block" ]; then
    echo "verify: $skill has no '### $skill' entry in $log_file" >&2
    exit 1
  fi

  problems=0
  report() {
    printf 'verify: %s %s log=%s %s\n' "$1" "$2" "$3" "$4"
    problems=$((problems + 1))
  }

  if [ "$field" = all ] || [ "$field" = envelope ]; then
    for line in '- time:' '- run:' '- mode:' '- status:'; do
      grep -qF -- "$line" "$block" || report "$skill" "envelope" "missing '$line'" "required"
    done
  fi

  log_status="$(grep -m1 -E '^- status:' "$block" | sed 's/^- status:[[:space:]]*//' || true)"
  if [ "$field" = all ] || [ "$field" = status ]; then
    if [ -f "$chain_file" ]; then
      chain_status="$(scan_token "$chain_file" NONE)"
      if [ -n "$log_status" ] && [ "$chain_status" != "NONE" ] && [ "$log_status" != "$chain_status" ]; then
        report "$skill" "status token" "$log_status" "chain=$chain_status"
      fi
    fi
    if [ -n "$notify_file" ] && [ -f "$notify_file" ]; then
      notify_status="$(scan_token "$notify_file" NONE)"
      if [ -n "$log_status" ] && [ "$notify_status" != "NONE" ] && [ "$log_status" != "$notify_status" ]; then
        report "$skill" "status token" "$log_status" "notify=$notify_status"
      fi
    fi
  fi

  if [ "$field" = all ] || [ "$field" = targets ]; then
    if [ -f "$chain_file" ]; then
      log_targets="$(count_targets "$block")"
      chain_targets="$(count_targets "$chain_file")"
      if [ "$chain_targets" -gt 0 ] && [ "$log_targets" -lt "$chain_targets" ]; then
        report "$skill" "targets" "$log_targets" "chain=$chain_targets"
      fi
    fi
  fi

  if [ "$field" = all ] || [ "$field" = skips ]; then
    if [ -f "$chain_file" ]; then
      log_skips="$(count_skips "$block")"
      chain_skips="$(count_skips "$chain_file")"
      if [ "$chain_skips" -gt 0 ] && [ "$log_skips" -eq 0 ]; then
        report "$skill" "skip lines" "$log_skips" "chain=$chain_skips"
      fi
    fi
  fi

  if [ "$problems" -eq 0 ]; then
    echo "verify: $skill records agree"
    exit 0
  fi
  exit 1
  ;;

*)
  usage
  ;;
esac
