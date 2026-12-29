"""Which run of CI passed every test on a commit's files. ci.yml asks it what is left to do for a push,
frame_build.py whether a build of CI's may go to the headset. Both by the one rule below, so where
the tests were left out, the build installs only by the run that did pass them.

main does not repeat the tests: the pull request passed them on the very same files. Its last run is
the proof, if nothing about it is in doubt:
- its commit has the same Git tree as main's: the game, the tests, ci.yml, flake.nix, every byte;
- it succeeded, and every one of its jobs ran in that very attempt and passed. A skipped job (of a
  change to the documents alone) and one kept from an earlier attempt prove nothing.
Whatever is missing or unclear, GitHub's silence too, means that main runs everything itself.

It needs no more than Python and gh, as frame_build.py on the Frame and a bare machine of GitHub's.
"""
import argparse
import json
from pathlib import Path
import re
import subprocess
import sys
import time
from urllib.parse import quote

ROOT = Path(__file__).resolve().parents[1]
WORKFLOW = ".github/workflows/ci.yml"
PAUSES = (1, 3)     # before asking GitHub again, seconds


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
        # An answer takes a second. Without a limit a silent GitHub would end ci.yml's job, not the wait.
        try:
            result = subprocess.run(["gh", "api", "repos/{owner}/{repo}/" + path], cwd=ROOT,
                                    stdout=stream or subprocess.PIPE, timeout=None if stream else 20)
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


def complete(run):
    """Whether every job of a finished run ran in this attempt and passed. GitHub lists the jobs a
    partial retry kept as this attempt's too, only their start is still the old one."""
    jobs = listed(f"actions/runs/{run['id']}/attempts/{run['run_attempt']}/jobs", "jobs")
    return bool(jobs) and all(job["conclusion"] == "success" and job["started_at"] >= run["run_started_at"]
                              for job in jobs)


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
    require(complete(run), f"{title(run)} of {origin} did not pass every test in one go")
    return run


def tested_by(run, commit):
    """The run that passed every test on the files of a successful run: itself, or the one that let it
    leave them out."""
    return run if complete(run) else merged_run(commit)


def changed(commit):
    """The branch's own changes: since it left main. A moved file is its old path and the new one (moved
    into docs/, it left its old place)."""
    def git(*command):
        return subprocess.run(["git", *command], cwd=ROOT, stdout=subprocess.PIPE, text=True, check=True).stdout
    base = git("merge-base", "origin/main", commit).strip()
    return [name for name in git("diff", "--no-renames", "--name-only", "-z", base, commit).split("\0") if name]


def scope(event, kind, name, commit):
    """What CI does and why: all, only the builds, or only the documents' links. No test reads those."""
    if event != "push" or kind != "branch":
        return "all", "a version, a tag, a release or a run by hand"
    if name != "main":
        files = changed(commit)
        print("since main:", *files, sep="\n", file=sys.stderr)
        if all(file.endswith(".md") or file.startswith("docs/") for file in files):
            return "links", "only Markdown and docs/ differ from main: nothing to build or test"
        return "all", "the branch differs from main"
    try:
        run = merged_run(commit)
        return "builds", f"{run['html_url']}/attempts/{run['run_attempt']} passed every test on these very files"
    except (SystemExit, Exception) as doubt:
        return "all", f"no proof that these files are tested: {doubt or type(doubt).__name__}"


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="What ci.yml does for an event, and why.",
                                     epilog="example: python3 tools/ci_proof.py push branch main <full commit>")
    parser.add_argument("event", help="push, release or workflow_dispatch")
    parser.add_argument("kind", help="branch or tag")
    parser.add_argument("name")
    parser.add_argument("commit")
    args = parser.parse_args()
    print(*scope(args.event, args.kind, args.name, args.commit), sep=": ")
