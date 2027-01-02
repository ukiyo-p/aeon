#!/usr/bin/env bash
# Runs the certify script inside .github/workflows/okf-review-metadata.yml
# against stubbed GitHub API responses, in a temporary directory. A pushed commit
# certifies a PR's documents only when it is that PR's merge result into main and
# the designated reviewer merged it. SKIPs without python3+PyYAML.
# Run:  bash scripts/tests/test_okf_certify.sh
set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WF="$REPO/.github/workflows/okf-review-metadata.yml"

[ -f "$WF" ] || { echo "SKIP - no OKF certify workflow"; exit 0; }
if ! python3 -c 'import yaml' 2>/dev/null; then
  echo "SKIP - needs python3+PyYAML"; exit 0
fi

python3 - "$WF" <<'PY'
import io, json, os, subprocess, sys, tempfile, urllib.request, yaml

wf = yaml.safe_load(open(sys.argv[1], encoding="utf-8"))
run = wf["jobs"]["certify"]["steps"][-1]["run"]
code = compile(run.split("<<'PY'\n", 1)[1].rsplit("PY", 1)[0], "certify", "exec")

DOC = ("---\nformat: OKF-1\nstatus: proposed\nhuman_reviewed: false\n"
       "reviewer: null\nreview_date: null\n---\nbody\n")

def certify(pushed, pulls, merged_by="macmiranda"):
    """pulls maps a pushed sha to the PRs the commits/{sha}/pulls call returns."""
    os.chdir(tempfile.mkdtemp())
    os.makedirs("docs")
    with open("docs/a.md", "w", encoding="utf-8") as doc:
        doc.write(DOC)

    def urlopen(request):
        url = request.full_url
        if "/commits/" in url:
            reply = pulls.get(url.split("/commits/")[1].split("/")[0], [])
        elif url.endswith("/pulls/7"):
            reply = {"merged_by": {"login": merged_by}}
        elif "/pulls/7/files" in url:
            reply = [{"filename": "docs/a.md", "status": "modified"}]
        else:
            raise AssertionError(f"unexpected request {url}")
        return io.BytesIO(json.dumps(reply).encode())

    git = []
    urllib.request.urlopen = urlopen
    subprocess.run = lambda command, **_: git.append(command)
    os.environ.update(GH_REPOSITORY="o/r", GH_TOKEN="t",
                      PUSHED_SHAS=json.dumps(pushed), APP_SLUG="signer")
    try:
        exec(code, {"__name__": "__main__"})
    except SystemExit as stop:
        assert not stop.code, stop.code
    text = open("docs/a.md", encoding="utf-8").read()
    done = "human_reviewed: true" in text and "review_date: 2027-01-02" in text
    pushed_back = any(command[1] == "push" for command in git)
    assert done == pushed_back, f"file and push disagree: {git}"
    # Its own docs/ commit must not start the workflow again.
    assert all("[skip ci]" in c[-1] for c in git if c[1] == "commit"), git
    return done

def pull(merge_sha, base="main", merged_at="2027-01-02T09:00:00Z"):
    return {"number": 7, "merged_at": merged_at, "merge_commit_sha": merge_sha,
            "base": {"ref": base}}

failed = 0
def check(label, got, want):
    global failed
    failed += got != want
    print(("ok   - " if got == want else "FAIL - ") + label)

check("a squash merge certifies",
      certify(["s"], {"s": [pull("s")]}), True)
check("a rebase merge certifies from its last commit",
      certify(["r1", "r2"], {"r1": [pull("r2")], "r2": [pull("r2")]}), True)
check("a merge commit certifies, its branch commits do not count twice",
      certify(["b", "m"], {"b": [pull("m")], "m": [pull("m")]}), True)
check("a direct push certifies nothing",
      certify(["d"], {}), False)
check("a commit that is not the merge result certifies nothing",
      certify(["b"], {"b": [pull("m")]}), False)
check("a PR merged into another branch certifies nothing",
      certify(["s"], {"s": [pull("s", base="release")]}), False)
check("an unmerged PR certifies nothing",
      certify(["s"], {"s": [pull("s", merged_at=None)]}), False)
check("a merge by anyone but the reviewer certifies nothing",
      certify(["s"], {"s": [pull("s")]}, merged_by="someone"), False)
sys.exit(1 if failed else 0)
PY
