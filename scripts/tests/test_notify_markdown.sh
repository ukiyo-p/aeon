#!/usr/bin/env bash
# Notification formatting stays on one path: messages.yml queues through
# scripts/notify.sh and delivers through notify-deliver.sh (Slack Block Kit),
# and skill notification templates use Markdown bold rather than Telegram
# single-star bold.
#   Run: bash scripts/tests/test_notify_markdown.sh
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 1

fail=0
pass() { echo "ok   - $1"; }
bad()  { echo "FAIL - $1"; fail=1; }

python3 - <<'PY' || fail=1
import pathlib, re, sys

try:
    import yaml
except ImportError:
    print("FAIL - PyYAML is required to read messages.yml")
    sys.exit(1)

wf = yaml.safe_load(pathlib.Path(".github/workflows/messages.yml").read_text())
steps = wf["jobs"]["handle"]["steps"] if "handle" in wf.get("jobs", {}) else None
if steps is None:
    # Job name can differ; take the job that runs the message.
    for job in wf.get("jobs", {}).values():
        names = [s.get("name") for s in job.get("steps", []) if isinstance(s, dict)]
        if "Send pending notifications" in names:
            steps = job["steps"]
            break
if not steps:
    print("FAIL - messages.yml has a Send pending notifications step")
    sys.exit(1)

by_name = {s.get("name"): s for s in steps if isinstance(s, dict)}
run = by_name.get("Run")
deliver = by_name.get("Send pending notifications")
errors = []
if not run or not deliver:
    errors.append("Run and Send pending notifications steps exist")
else:
    run_env = run.get("env") or {}
    deliver_env = deliver.get("env") or {}
    run_script = run.get("run") or ""
    deliver_script = deliver.get("run") or ""
    for key in ("SLACK_WEBHOOK_URL", "TELEGRAM_BOT_TOKEN", "DISCORD_WEBHOOK_URL", "BUZZ_PRIVATE_KEY"):
        if key in run_env:
            errors.append(f"Run step does not bind {key}")
        if key not in deliver_env:
            errors.append(f"delivery step binds {key}")
    if run_env.get("NOTIFY_PROBE_FILTER") != "0":
        errors.append("message replies disable the probe filter")
    if "cp scripts/notify.sh ./notify" not in run_script:
        errors.append("Run step installs scripts/notify.sh")
    if "DIELCLOUD_PENDING_DIR" not in run_script or "GITHUB_ENV" not in run_script:
        errors.append("Run step exports the pending queue directory")
    if "cat > ./notify" in run_script or "hooks.slack.com" in run_script:
        errors.append("Run step does not post raw Slack text")
    if "scripts/notify-deliver.sh" not in deliver_script:
        errors.append("delivery step calls notify-deliver.sh")
    if "!cancelled()" not in str(deliver.get("if", "")):
        errors.append("delivery still runs after a failed harness")

# Skills that tell the operator to notify must name ./notify, except the
# intentionally silent skills.
silent = {"create-prove", "memory-flush", "github-filing-registry"}
for skill in sorted(pathlib.Path("skills").glob("*/SKILL.md")):
    text = skill.read_text()
    name = skill.parent.name
    if name in silent:
        continue
    if re.search(r"\bnotify\b", text, re.I) and "./notify" not in text:
        errors.append(f"{name} names ./notify")

# Untyped notification templates should not still open with Telegram *bold*.
title = re.compile(r"^\s*\*[^*\s].*\*")
for skill in sorted(pathlib.Path("skills").glob("*/SKILL.md")):
    lines = skill.read_text().splitlines()
    i = 0
    while i < len(lines):
        opener = lines[i].lstrip()
        if opener.startswith("```") and opener.strip() == "```":
            end = i + 1
            while end < len(lines) and not lines[end].lstrip().startswith("```"):
                end += 1
            body = lines[i + 1:end]
            first = next((b for b in body if b.strip()), "")
            preamble = "\n".join(lines[max(0, i - 12):i])
            if title.search(first) and re.search(r"notify|notification|template|format", preamble, re.I):
                errors.append(f"{skill.parent.name}:{i+2} still uses Telegram *bold* in a notify template")
            i = end + 1
            continue
        i += 1

if errors:
    for e in errors:
        print("FAIL -", e)
    sys.exit(1)
print("ok   - messages.yml delivers through notify-deliver.sh")
print("ok   - notifying skills name ./notify")
print("ok   - notify templates use Markdown bold")
PY

[ "$fail" -eq 0 ] && exit 0
exit 1
