"""Which run of CI passed every test on a commit's files. ci.yml asks it what is left to do for a push,
frame_build.py whether a build of CI's may go to the headset. Both by the one rule below, so where
the tests were left out, the build installs only by the run that did pass them.

main does not repeat the tests: the pull request passed them on the very same files. Its last run is
the proof, if nothing about it is in doubt:
- its commit has the same Git tree as main's: the game, the tests, ci.yml, flake.nix, every byte;
- it succeeded, and every one of its jobs ran in that very attempt and passed. A skipped job (of a
  change to the documents alone) and one kept from an earlier attempt prove nothing;
- the whole stereo test is among them, every line of tools/stereo_parts.txt. A branch may have cut
  ci.yml down for a trial, and what is left of it passes too.
Whatever is missing or unclear, GitHub's silence too, means that main runs everything itself. So does
"Re-run all jobs" on main: the attempt before it may have failed the very tests the proof leaves out.

It needs no more than Python and gh, as frame_build.py on the Frame and a bare machine of GitHub's.
"""
import argparse
import base64
import json
from pathlib import Path
import re
import subprocess
import sys
import time
from urllib.parse import quote

ROOT = Path(__file__).resolve().parents[1]
WORKFLOW = ".github/workflows/ci.yml"
# Seconds. An answer takes one. All the questions together, each at its worst, must fit into the five
# minutes of ci.yml's job: a run it ends is red, not full.
PATIENCE = 10
PAUSES = (1, 3)     # before asking again


def require(ok, message):
    if not ok:
        raise SystemExit(message)


def api(path, stream=None):
    """GitHub's answer, or the file it sends, written to the stream. A connection often breaks once,
    so it is asked again before that counts."""
    for pause in (*PAUSES, None):
        if stream:
            stream.seek(0)
            stream.truncate()
        try:
            result = subprocess.run(["gh", "api", "repos/{owner}/{repo}/" + path], cwd=ROOT,
                                    stdout=stream or subprocess.PIPE, timeout=None if stream else PATIENCE)
        except subprocess.TimeoutExpired:
            result = None
        if result and not result.returncode:
            return None if stream else json.loads(result.stdout)
        if pause:
            time.sleep(pause)
    raise SystemExit("GitHub unavailable: cannot verify CI for " + path)


def listed(path, key):
    """A whole list, which GitHub gives in pages."""
    found = []
    while True:
        answer = api(f"{path}?per_page=100&page={len(found) // 100 + 1}")
        found += answer[key]
        if len(answer[key]) < 100:
            require(len(found) == answer["total_count"], f"{path}: {len(found)} of {answer['total_count']} listed")
            return found


def title(run):
    return f"ci-{run['id']}-{run['run_attempt']}"


def push_run(commit, branch=None):
    """The last run for a push of this commit, to this branch if it is given. One run, not the commit's
    check-runs: those can mix several pushes."""
    query = f"event=push&head_sha={commit}&per_page=1"
    if branch:
        query += "&branch=" + quote(branch, safe="")
    runs = api("actions/workflows/ci.yml/runs?" + query)["workflow_runs"]
    require(runs, f"no CI push run for {branch or 'the commit'} ({commit})")
    return runs[0]


def succeeded(run, commit, branch):
    """False while it goes on. Any end but success, or another commit's run, is refused."""
    require(run["head_sha"] == commit and run["head_branch"] == branch and run["event"] == "push"
            and run["path"] == WORKFLOW, f"{title(run)}: different CI run, attempt or commit")
    if run["status"] != "completed":
        return False
    require(run["conclusion"] == "success", f"{title(run)}: CI ended with {run['conclusion']}")
    return True


def text(name, commit):
    return base64.b64decode(api(f"contents/{name}?ref={commit}")["content"]).decode()


def doubt(run):
    """Why a finished run does not prove that its commit passed every test, or None if it does."""
    steps = set()
    for job in listed(f"actions/runs/{run['id']}/attempts/{run['run_attempt']}/jobs", "jobs"):
        if job["conclusion"] != "success":
            return f"«{job['name']}» in {title(run)} is {job['conclusion']}"
        # GitHub lists the jobs a partial retry kept as this attempt's too. Only their start is still the old one.
        if job["started_at"] < run["run_started_at"]:
            return f"«{job['name']}» in {title(run)} is of an earlier attempt"
        steps.update(step["name"] for step in job["steps"] if step["conclusion"] == "success")
    # GitHub names a step by its command. A share counts by that: a job's name says nothing of what it runs.
    parts = text("tools/stereo_parts.txt", run["head_sha"]).splitlines()
    shares = len([line for line in parts if not line.startswith("#")])
    missing = [n for n in range(1, shares + 1) if f'Run PART={n} OUT="$PWD/stereo" tools/test_stereo.sh' not in steps]
    if missing or not shares:
        return f"{title(run)} did not run the whole stereo test, no shares {missing}"
    # What is seen of the bodies in the zone is shared out too, among as many as the commit's own workflow names
    workflow = text(WORKFLOW, run["head_sha"])
    for command, shares in re.findall(r"- run: (python3 ref/test_bodies\.py --part )\$\{\{ matrix\.part \}\}/(\d+)\n", workflow):
        missing = [n for n in range(1, int(shares) + 1) if f"Run {command}{n}/{shares}" not in steps]
        if missing or not int(shares):
            return f"{title(run)} did not run the whole test of the bodies in the zone, no parts {missing}"
    # A step allowed to fail is a success in GitHub's list even after it did (tried: run 52598778796).
    if "continue-on-error" in workflow:
        return f"{title(run)} may hide a failure: its ci.yml has continue-on-error"
    return None


def tree(commit):
    sha = api("git/commits/" + commit)["tree"]["sha"]
    require(re.fullmatch("[0-9a-f]{40}", sha), "expected a full tree from GitHub")
    return sha


def merged_run(commit):
    """The run that passed every test on this commit's files before they came to main."""
    pulls = [pull for pull in api(f"commits/{commit}/pulls")
             if pull["merged_at"] and pull["merge_commit_sha"] == commit and pull["base"]["ref"] == "main"]
    require(len(pulls) == 1, f"{commit} is not a merged pull request")
    head = pulls[0]["head"]
    origin = f"#{pulls[0]['number']} ({head['sha']})"
    require(tree(head["sha"]) == tree(commit), f"{origin} has other files than {commit}")
    run = push_run(head["sha"], head["ref"])
    require(succeeded(run, head["sha"], head["ref"]), f"{title(run)} of {origin} has not ended")
    why = doubt(run)
    require(not why, f"{why}, {origin}")
    return run


def tested_by(run, commit):
    """The run that passed every test on the files of a successful run: itself, or the one that let it
    leave them out."""
    why = doubt(run)
    if not why:
        return run
    try:
        return merged_run(commit)
    except SystemExit as reason:
        raise SystemExit(f"{why}, and no other run counts: {reason}") from None


def changed(commit):
    """The branch's own changes: since it left main. A moved file is its old path and the new one (moved
    into docs/, it left its old place)."""
    def git(*command):
        return subprocess.run(["git", *command], cwd=ROOT, stdout=subprocess.PIPE, text=True, check=True).stdout
    base = git("merge-base", "origin/main", commit).strip()
    return [name for name in git("diff", "--no-renames", "--name-only", "-z", base, commit).split("\0") if name]


def scope(event, kind, name, commit, attempt):
    """What CI does and why: all, only the builds, or only the documents' links. No test reads those."""
    if event != "push" or kind != "branch":
        return "all", "a version, a tag, a release or a run by hand"
    if name != "main":
        files = changed(commit)
        print("since main:", *files, sep="\n", file=sys.stderr)
        if all(file.endswith(".md") or file.startswith("docs/") for file in files):
            return "links", "only Markdown and docs/ differ from main: nothing to build or test"
        return "all", "the branch differs from main"
    if attempt > 1:
        return "all", "started again by hand"
    try:
        run = merged_run(commit)
        return "builds", f"{run['html_url']}/attempts/{run['run_attempt']} passed every test on these very files"
    except (SystemExit, Exception) as reason:
        return "all", f"no proof that these files are tested: {reason or type(reason).__name__}"


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="What ci.yml does for an event, and why.",
                                     epilog="example: python3 tools/ci_proof.py push branch main <full commit> 1")
    parser.add_argument("event", help="push, release or workflow_dispatch")
    parser.add_argument("kind", help="branch or tag")
    parser.add_argument("name")
    parser.add_argument("commit")
    # Required: a call that forgot it would take a repeated run for the first.
    parser.add_argument("attempt", type=int, help="of the run, 1 for the first")
    print(*scope(**vars(parser.parse_args())), sep=": ")
