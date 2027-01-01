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
#   skill-log.sh header --skill <name> [--mode write|read-only] [--status TOKEN]
#                       [--run-id ID] [--utc TS] [--body-file PATH|-]
#     Prints the same fixed envelope as append, followed by the body, for the
#     two other records of a run (output/.chains/<skill>.md and
#     output/.chains/<skill>.notify.md). Status is derived from the body if not
#     given. #90.2 requires all three records to carry one envelope.
#
#   skill-log.sh verify --skill <name> [--log FILE] [--chain FILE]
#                       [--notify FILE] [--field status|targets|skips|facts|envelope|all]
#     Compares one run's records on the facts that must not disagree: the status
#     token, the set of owner/repo targets, skip lines and specific skip claims
#     (the notify message may use shorter wording, but must not introduce a skip
#     claim the log entry does not back). A numeric count the log does not back
#     is printed as a warning only. exit 0 when they agree (or when a
#     record does not exist yet, which is an unmigrated run, not a
#     disagreement); exit 1 with one line per mismatch; exit 2 on bad arguments.
#
#   skill-log.sh gate [--root DIR] [--config FILE] [--log-dir DIR] [--chains DIR]
#                     [--skill NAME] [--strict-adoption]
#     The three-record contract as a build gate (#90.6): runs verify over every
#     ENABLED skill in diel-cloud.yml, so a core skill cannot leave a run with a
#     captured output and no log entry, or with a log entry, chain artifact and
#     notify message that disagree. An entry the writer never produced (no
#     '- run:' line - it predates the writer) is reported as grandfathered and
#     does not fail the gate, so the gate is engaged today and tightens itself as
#     each skill's next run lands. --strict-adoption additionally fails while any
#     enabled skill is still grandfathered, for tracking #90.1-#90.6 adoption.
#     exit 0 when nothing disagrees, 1 on any failure, 2 when the config or the
#     log directory cannot be read.
#
# Both modes call this same script, which is the point: a write-mode skill calls
# it, and diel-cloud.yml's read-only guard calls it for a run that cannot write.
set -euo pipefail

usage() {
  echo "usage: $0 append --skill NAME [--mode M] [--status TOKEN] [--run-id ID] [--utc TS] [--body-file PATH|-] [--log-dir DIR] [--log FILE] [--stdout]" >&2
  echo "usage: $0 header --skill NAME [--mode M] [--status TOKEN] [--run-id ID] [--utc TS] [--body-file PATH|-]" >&2
  echo "       $0 verify --skill NAME [--log FILE] [--chain FILE] [--notify FILE] [--field F]" >&2
  echo "       $0 gate [--root DIR] [--config FILE] [--log-dir DIR] [--chains DIR] [--skill NAME] [--strict-adoption]" >&2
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
log_dir_given=0
to_stdout=0
log_file=""
chain_file=""
notify_file=""
field="all"
root=""
config_file=""
chains_dir=""
strict_adoption=0

while [ $# -gt 0 ]; do
  case "$1" in
    --skill) skill="${2:-}"; shift 2 ;;
    --mode) mode="${2:-}"; shift 2 ;;
    --status) status="${2:-}"; shift 2 ;;
    --run-id) run_id="${2:-}"; shift 2 ;;
    --utc) utc="${2:-}"; shift 2 ;;
    --body-file) body_file="${2:-}"; shift 2 ;;
    --log-dir) log_dir="${2:-}"; log_dir_given=1; shift 2 ;;
    --log) log_file="${2:-}"; shift 2 ;;
    --root) root="${2:-}"; shift 2 ;;
    --config) config_file="${2:-}"; shift 2 ;;
    --chains) chains_dir="${2:-}"; shift 2 ;;
    --chain) chain_file="${2:-}"; shift 2 ;;
    --notify) notify_file="${2:-}"; shift 2 ;;
    --field) field="${2:-}"; shift 2 ;;
    --strict-adoption) strict_adoption=1; shift ;;
    --stdout) to_stdout=1; shift ;;
    *) usage ;;
  esac
done

# append and verify name one run; gate sweeps the enabled set and takes
# --skill only to narrow itself to a single skill.
if [ "$cmd" != gate ] && [ -z "$skill" ]; then usage; fi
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

# The owner/repo set a record names, lower-cased and deduped. A target counts
# only when the record ties it to an issue or a pull request - "owner/repo#7",
# "owner/repo !7", or a "github.com/owner/repo/pull/7" URL - because that shape
# does not arise from prose. Counting every "a/b" instead made "auth/identity",
# "commits/pushes" and "created/modified" look like repositories, and a PR URL
# contributed both "github.com/ukiyo-p" and "ukiyo/pull": the count measured
# prose rather than repositories, so records that agreed could fail the gate and
# a real disagreement could hide in the noise (#90.6).
target_set() {
  grep -ohE '(github\.com/)?[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/(pull|issues)/[0-9]+|[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+[ \t]*[#!][0-9]+' "$1" 2>/dev/null |
    sed -E 's#^github\.com/##; s#/(pull|issues)/[0-9]+$##; s#[ \t]*[#!][0-9]+$##' |
    tr '[:upper:]' '[:lower:]' | sort -u || true
}

count_targets() {
  target_set "$1" | grep -c . || true
}

# True when the log entry evidences a repo the run reported, in any form a skill
# actually writes: the full "owner/repo", or the bare repo name tied to an issue
# ("aeon #102"), which is how a record abbreviates once the org is constant. The
# claim side stays exact, so prose can never become a target to match; widening
# only the evidence side can turn a failure into a pass, never the reverse.
evidences_target() {
  local block="$1" t="$2" short
  grep -qF -- "$t" "$block" && return 0
  short=$(printf '%s' "${t##*/}" | sed 's/[.]/[.]/g')
  grep -qE "(^|[^A-Za-z0-9._-])${short}[ ]*[#!][0-9]" "$block" && return 0
  return 1
}

# Targets $2 claims that $1 does not evidence, space separated. The log entry is
# the record the next run greps to dedupe against, so a chain artifact or a
# notify message may name fewer repos than it - never one more.
extra_targets() {
  local t out=""
  while IFS= read -r t; do
    [ -n "$t" ] || continue
    evidences_target "$1" "$t" || out="$out $t"
  done < <(target_set "$2")
  printf '%s' "${out# }"
}

count_skips() {
  # Structured skip lines only: '- Skipped: 5 ...' or '<SKILL>_SKIP: ...'.
  # Prose mentions like 'Nothing was skipped as draft' or '`gh pr checkout`
  # skipped again' are not skip records and must not fail skip parity
  # (pr-rework run 52979896084).
  grep -cE '^[*#[:space:]>_-]*([A-Z][A-Z0-9_]*SKIP[: ]|Skipped:)' "$1" 2>/dev/null || true
}

# #90.1 fact parity: a "<N> <unit>" claim in a chain artifact or notify message
# is warned about when the log entry counts the same unit and none of its numbers
# is N. It never fails a run: one run truthfully counts several groups with the
# same unit (PRs scanned, PRs blocked, PRs cleaned up), and text cannot tell
# them apart.
fact_counts() {
  grep -ohE '(^|[^#[:alnum:]_/-])[0-9]+ (repos|repository|repositories|PRs|pull requests|issues|suites|checks|passed|failed|skipped|grandfathered|compared|enabled|skills)' "$1" 2>/dev/null |
    sed -E 's/^[^0-9]*//' | tr '[:upper:]' '[:lower:]' | LC_ALL=C sort -u || true
}

# The specific targets named on SKIP lines (e.g. "FEATURE_SKIP: ukiyo-p/ukiyo
# #103 - already covered"). Comparing these sets catches a chain or notify
# message that swaps one skipped item for another while keeping the line count
# identical - the blind spot of count_skips.
SKIP_LINE_RE='^[*#[:space:]>_-]*[A-Z][A-Z0-9_]*SKIP[: ]'
skip_claims() {
  grep -E "$SKIP_LINE_RE" "$1" 2>/dev/null |
    grep -ohE '[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+|[#!][0-9]+' || true
}

# Claims in $2 (a chain or notify record) that $1 (the log block) does not back.
extra_claims() {
  local claim out=""
  while IFS= read -r claim; do
    [ -n "$claim" ] || continue
    grep -qF -- "$claim" "$1" || out="$out $claim"
  done < <(skip_claims "$2" | sort -u)
  printf '%s' "${out# }"
}

# The run's latest "### <skill>" entry, up to the next heading, from a log file.
# Shared by verify and gate so both read the same record of a run.
skill_block() {
  awk -v s="### $1" '
    $0 == s { block = $0 "\n"; grab = 1; next }
    /^###[[:space:]]/ { grab = 0 }
    grab { block = block $0 "\n" }
    END { printf "%s", block }
  ' "$2"
}

# The fixed envelope shared by every record of one run (log entry, captured
# chain artifact, notify copy). append adds a leading blank line for the log;
# header prints it at the top of a chain/notify artifact.
emit_envelope() {
  printf '### %s\n' "$skill"
  printf -- '- time: %s\n' "$utc"
  printf -- '- run: %s\n' "$run_id"
  printf -- '- mode: %s\n' "$mode"
  printf -- '- status: %s\n' "$status"
}

# Resolve the body (+ derived status and utc) for append and header alike.
prepare_record() {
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
}

case "$cmd" in
append)
  case "$mode" in
    write | read-only) ;;
    *) echo "skill-log: mode must be write or read-only, got '$mode'" >&2; exit 2 ;;
  esac

  prepare_record

  entry="$(mktemp)"
  {
    printf '\n'
    emit_envelope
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

header)
  case "$mode" in
    write | read-only) ;;
    *) echo "skill-log: mode must be write or read-only, got '$mode'" >&2; exit 2 ;;
  esac
  prepare_record
  cleanup() {
    if [ "$body_mine" -eq 1 ]; then rm -f "$body"; fi
    rm -f "$tmp"
  }
  trap cleanup EXIT
  emit_envelope
  cat "$tmp"
  ;;

verify)
  [ -n "$log_file" ] || log_file="memory/logs/$(date -u +%Y-%m-%d).md"
  [ -n "$chain_file" ] || chain_file="output/.chains/${skill}.md"
  case "$field" in
    all | status | targets | skips | facts | envelope) ;;
    *) usage ;;
  esac
  [ -f "$log_file" ] || { echo "verify: no log file at $log_file"; exit 0; }

  block="$(mktemp)"
  trap 'rm -f "$block"' EXIT
  # Only the run's latest entry for this skill: earlier entries from other runs
  # of the same day must not contribute status, targets or skip lines, or
  # grep -m1 reads the oldest status instead.
  skill_block "$skill" "$log_file" >"$block"
  if [ ! -s "$block" ]; then
    echo "verify: $skill has no '### $skill' entry in $log_file" >&2
    exit 1
  fi

  problems=0
  report() {
    printf 'verify: %s %s log=%s %s\n' "$1" "$2" "$3" "$4"
    problems=$((problems + 1))
  }

  # #90.2: every record of a run carries the same fixed envelope.
  check_envelope() {
    local rec="$1" label="$2" line
    for line in '### '"$skill" '- time:' '- run:' '- mode:' '- status:'; do
      grep -qF -- "$line" "$rec" ||
        report "$skill" "envelope" "$label missing '$line'" "required"
    done
  }

  if [ "$field" = all ] || [ "$field" = envelope ]; then
    check_envelope "$block" "log"
    if [ -f "$chain_file" ]; then check_envelope "$chain_file" "chain"; fi
    if [ -n "$notify_file" ] && [ -f "$notify_file" ]; then
      check_envelope "$notify_file" "notify"
    fi
  fi

  # #90.6: all three records must belong to the same run. When capture was
  # skipped after a failed Run step, the checkout still holds the previous run's
  # chain/notify; comparing those against a new log entry yields bogus count
  # mismatches instead of naming the stale records. Opt-in so local/synthetic
  # fixtures that deliberately pair different run ids stay usable.
  log_run="$(grep -m1 -E '^- run:' "$block" | sed 's/^- run:[[:space:]]*//' || true)"
  if [ "${SKILL_LOG_REQUIRE_SAME_RUN:-0}" = 1 ] &&
     { [ "$field" = all ] || [ "$field" = envelope ] || [ "$field" = facts ]; }; then
    for pair in "chain:$chain_file" "notify:$notify_file"; do
      label="${pair%%:*}"
      rec="${pair#*:}"
      [ -n "$rec" ] && [ -f "$rec" ] || continue
      rec_run="$(grep -m1 -E '^- run:' "$rec" | sed 's/^- run:[[:space:]]*//' || true)"
      if [ -n "$log_run" ] && [ -n "$rec_run" ] && [ "$log_run" != "$rec_run" ]; then
        report "$skill" "run id" "$log_run" "$label=$rec_run"
      fi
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

  log_skips="$(count_skips "$block")"

  if [ "$field" = all ] || [ "$field" = targets ]; then
    if [ -f "$chain_file" ]; then
      extra="$(extra_targets "$block" "$chain_file")"
      if [ -n "$extra" ]; then
        report "$skill" "targets" "$(count_targets "$block")" "chain names $extra"
      fi
    fi
    # The notify message is the shortened record: #90.1 lets its wording be
    # briefer, not its facts be bigger. A message naming a repo the log entry
    # does not tells the operator about work no record shows.
    if [ -n "$notify_file" ] && [ -f "$notify_file" ]; then
      extra="$(extra_targets "$block" "$notify_file")"
      if [ -n "$extra" ]; then
        report "$skill" "targets" "$(count_targets "$block")" "notify names $extra"
      fi
    fi
  fi

  if [ "$field" = all ] || [ "$field" = skips ]; then
    if [ -f "$chain_file" ]; then
      chain_skips="$(count_skips "$chain_file")"
      if [ "$log_skips" -eq 0 ] && [ "$chain_skips" -gt 0 ]; then
        report "$skill" "skip lines" "$log_skips" "chain=$chain_skips"
      fi
    fi
    if [ -n "$notify_file" ] && [ -f "$notify_file" ]; then
      notify_skips="$(count_skips "$notify_file")"
      if [ "$log_skips" -eq 0 ] && [ "$notify_skips" -gt 0 ]; then
        report "$skill" "notify skip lines" "$notify_skips" "log=$log_skips"
      fi
    fi
  fi

  # #90.1: fact parity beyond status tokens - numeric counts and the specific
  # items named on SKIP lines must be backed by the log entry.
  if [ "$field" = all ] || [ "$field" = facts ]; then
    fact_block="$(mktemp)"
    skill_block "$skill" "$log_file" >"$fact_block"
    for rec in "$chain_file" "$notify_file"; do
      [ -n "$rec" ] && [ -f "$rec" ] || continue
      label=chain
      [ "$rec" = "$notify_file" ] && label=notify
      while IFS= read -r fact; do
        [ -n "$fact" ] || continue
        fact_counts "$fact_block" | grep -E "^[0-9]+ ${fact#* }\$" >/dev/null || continue
        printf 'verify: warning %s count fact log=%s=%s not in log\n' "$skill" "$label" "$fact"
      done < <(fact_counts "$rec" | LC_ALL=C comm -13 <(fact_counts "$fact_block") -)
      extra="$(extra_claims "$fact_block" "$rec")"
      if [ -n "$extra" ]; then
        report "$skill" "skip claims" "$label names $extra" "not in log"
      fi
    done
    rm -f "$fact_block"
  fi

  if [ "$problems" -eq 0 ]; then
    echo "verify: $skill records agree"
    exit 0
  fi
  exit 1
  ;;

gate)
  [ -n "$root" ] || root="."
  [ -n "$config_file" ] || config_file="$root/diel-cloud.yml"
  if [ "$log_dir_given" -eq 0 ]; then log_dir="$root/memory/logs"; fi
  [ -n "$chains_dir" ] || chains_dir="$root/output/.chains"
  [ -f "$config_file" ] || { echo "gate: cannot read $config_file" >&2; exit 2; }
  [ -d "$log_dir" ] || { echo "gate: no log directory at $log_dir" >&2; exit 2; }

  # The core set is the operator's own config, not a list copied into a test:
  # a skill enabled or retired in diel-cloud.yml changes what is gated the
  # moment it is committed, and the gate never drifts from what actually runs.
  core=""
  if [ -n "$skill" ]; then
    core="$skill"
  else
    core=$(grep -E '^  [A-Za-z0-9._-]+: \{[^}]*enabled: true' "$config_file" |
      sed -E 's/^  ([A-Za-z0-9._-]+):.*/\1/')
  fi
  [ -n "$core" ] || { echo "gate: no enabled skills in $config_file" >&2; exit 2; }

  gblock="$(mktemp)"
  trap 'rm -f "$gblock"' EXIT
  compared=0
  grandfathered=""
  silent=""
  failed=""
  for name in $core; do
    chain="$chains_dir/$name.md"
    notify="$chains_dir/$name.notify.md"
    latest=""
    for day in $(ls "$log_dir" 2>/dev/null | sort -r); do
      if grep -q "^### ${name}\$" "$log_dir/$day" 2>/dev/null; then
        latest="$log_dir/$day"
        break
      fi
    done
    if [ ! -f "$chain" ] && [ -z "$latest" ]; then
      silent="$silent $name"
      continue
    fi
    # #90.5 says a quiet run still writes the log entry and the captured output.
    # A chain artifact with no entry is that contract broken, and it is exactly
    # the drift the three records exist to catch: the run happened, and nothing
    # says so. The old loop skipped this case in silence.
    if [ -f "$chain" ] && [ -z "$latest" ]; then
      echo "gate: $name FAIL a captured run left no log entry (chain $chain)"
      failed="$failed $name"
      continue
    fi
    skill_block "$name" "$latest" >"$gblock"
    if ! grep -qF -- '- run:' "$gblock"; then
      echo "gate: $name grandfathered - the $(basename "$latest") entry predates the writer"
      grandfathered="$grandfathered $name"
      continue
    fi
    args=(--skill "$name" --log "$latest" --chain "$chain")
    records="log + chain"
    if [ -f "$notify" ]; then
      args+=(--notify "$notify")
      records="log + chain + notify"
    fi
    if ! [ -f "$chain" ]; then records="log only"; fi
    if out=$(bash "$0" verify "${args[@]}" 2>&1); then
      echo "gate: $name ok - $records from $(basename "$latest")"
      printf '%s\n' "$out" | grep '^verify: warning ' | sed 's/^/       /' || true
      compared=$((compared + 1))
    else
      echo "gate: $name FAIL - $records from $(basename "$latest")"
      printf '%s\n' "$out" | sed 's/^/       /'
      failed="$failed $name"
    fi
  done

  echo "gate: $compared compared, $(printf '%s' "$grandfathered" | wc -w | tr -d ' ') grandfathered, $(printf '%s' "$silent" | wc -w | tr -d ' ') with no records"
  echo "GATE_ADOPTION compared=$compared enabled=$(printf '%s' "$core" | wc -w | tr -d ' ') grandfathered=$(printf '%s' "$grandfathered" | wc -w | tr -d ' ')"
  if [ "$strict_adoption" -eq 1 ] && [ -n "$grandfathered" ]; then
    echo "GATE_ADOPTION_FAIL:$grandfathered"
    exit 1
  fi
  if [ -n "$failed" ]; then
    echo "GATE_FAIL:$failed"
    exit 1
  fi
  echo "GATE_ENGAGED compared=$compared"
  exit 0
  ;;

*)
  usage
  ;;
esac
