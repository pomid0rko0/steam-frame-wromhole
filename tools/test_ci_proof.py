"""ci_proof.py against a made-up GitHub: main leaves the tests out after a merged pull request that
passed them all on the same files, and each thing wrong with that proof brings them back. The
installer refuses a build on the same doubts. On real commits: python3 tools/ci_proof.py --help."""
import base64
import copy
from itertools import product
import os
from pathlib import Path
import re
import subprocess
import tempfile
import unittest
from unittest import mock
from urllib.parse import parse_qs, urlsplit

import ci_proof

MAIN, HEAD, OTHER = "a" * 40, "b" * 40, "c" * 40
BRANCH = "fix/1-тест&a+b"
STARTED = "2026-12-29T18:00:00Z"
JOBS = ["Что изменилось", "Стерео-тест 1", "Стерео-тест 2", "Тесты в Godot", "Публикация", "Все проверки"]


def job(name, conclusion="success", started_at="2026-12-29T18:00:05Z"):
    share = name.removeprefix("Стерео-тест ")
    command = "true" if share == name else f'PART={share} OUT="$PWD/stereo" tools/test_stereo.sh'
    return dict(name=name, conclusion=conclusion, started_at=started_at,
                steps=[dict(name=step, conclusion=conclusion) for step in ("Set up job", f"Run {command}")])


class GitHub:
    """What GitHub answers about main's commit, merged from the branch, and the two runs."""

    def __init__(self):
        self.trees = {MAIN: "1" * 40, HEAD: "1" * 40, OTHER: "2" * 40}
        self.pulls = [dict(number=1, merged_at="2026-12-29T19:00:00Z", merge_commit_sha=MAIN,
                           base=dict(ref="main"), head=dict(ref=BRANCH, sha=HEAD))]
        self.run = dict(id=7, run_attempt=1, run_started_at=STARTED, head_sha=HEAD, head_branch=BRANCH, event="push",
                        path=".github/workflows/ci.yml", status="completed", conclusion="success", html_url="https://7")
        self.main = dict(self.run, id=9, head_sha=MAIN, head_branch="main", html_url="https://9")
        # The newest first. The branch's is its last push.
        self.runs = [self.main, self.run]
        self.jobs = {7: [job(name) for name in JOBS],
                     9: [job(name, "skipped" if "тест" in name.lower() else "success") for name in JOBS]}
        self.filters = True     # GitHub heeds what the runs are asked for by
        self.shares = "# of the stereo test\nplace0 check1\ndesktop\n"
        self.workflow = "name: CI\n"
        self.missing = 0        # how many jobs GitHub counts but does not list
        self.asked = []

    def api(self, path):
        self.asked.append(path)
        url = urlsplit(path)
        query = {k: v[0] for k, v in parse_qs(url.query).items()}
        parts = url.path.split("/")
        if parts[0] == "contents":
            assert query["ref"] in self.trees, path
            files = {"tools/stereo_parts.txt": self.shares, ".github/workflows/ci.yml": self.workflow}
            return dict(content=base64.encodebytes(files["/".join(parts[1:])].encode()).decode())
        if parts[0] == "commits":
            return copy.deepcopy(self.pulls)
        if parts[:2] == ["git", "commits"]:
            return dict(tree=dict(sha=self.trees[parts[2]]))
        if parts[1] == "workflows":
            found = [r for r in self.runs if not self.filters or r["head_sha"] == query["head_sha"]
                     and r["event"] == query["event"] and query.get("branch", r["head_branch"]) == r["head_branch"]]
            return dict(workflow_runs=found[:int(query["per_page"])])
        assert parts[:2] == ["actions", "runs"] and parts[3] == "attempts" and parts[5] == "jobs", path
        run = next(r for r in self.runs if r["id"] == int(parts[2]))
        assert run["run_attempt"] == int(parts[4]), path
        size, page = int(query["per_page"]), int(query["page"])
        jobs = self.jobs[run["id"]]
        return dict(total_count=len(jobs) + self.missing, jobs=jobs[size * (page - 1):size * page])


# What can be wrong with the proof, and what must be said of it.
DOUBTS = []


def wrong(saying):
    def add(spoil):
        DOUBTS.append((saying, spoil))
        return spoil
    return add


@wrong("has other files")
def other_files(g): g.trees[HEAD] = "2" * 40
@wrong("«Стерео-тест 1» in ci-7-1 is skipped")
def skipped_job(g): g.jobs[7][1]["conclusion"] = "skipped"
@wrong("«Стерео-тест 1» in ci-7-1 is skipped")
def documents_only(g): g.jobs[7][1:4] = [job(name, "skipped") for name in JOBS[1:4]]
@wrong("«Стерео-тест 2» in ci-7-1 is failure")
def failed_job(g): g.jobs[7][2]["conclusion"] = "failure"
@wrong("«Тесты в Godot» in ci-7-1 is cancelled")
def cancelled_job(g): g.jobs[7][3]["conclusion"] = "cancelled"
@wrong("«Тесты в Godot» in ci-7-1 is None")
def unfinished_job(g): g.jobs[7][3]["conclusion"] = None
@wrong("no shares [1, 2]")
def no_jobs(g): g.jobs[7] = []
@wrong("no shares [1, 2]")
def trial_without_stereo(g): del g.jobs[7][1:3]
@wrong("no shares [3]")
def share_never_run(g): g.shares += "place1\n"
@wrong("no shares [2]")
def trial_of_other_steps(g): g.jobs[7][2]["steps"][1]["name"] = 'Run for i in 1 2 3; do tools/test_stereo.sh; done'
@wrong("no shares [2]")
def skipped_step(g): g.jobs[7][2]["steps"][1]["conclusion"] = "skipped"
@wrong("no shares []")
def no_shares(g): g.shares = "# none\n"
BODIES = "      - run: python3 ref/test_bodies.py --part ${{ matrix.part }}/3\n"
def bodies(g, *parts):
    g.workflow += BODIES
    for n in parts:
        g.jobs[7].append(job(f"Тела {n}"))
        g.jobs[7][-1]["steps"][1]["name"] = f"Run python3 ref/test_bodies.py --part {n}/3"
@wrong("no parts [2]")
def part_of_bodies_never_run(g): bodies(g, 1, 3)
@wrong("no parts [1, 2, 3]")
def no_part_of_bodies(g): bodies(g)
@wrong("no parts [3]")
def part_of_bodies_skipped(g):
    bodies(g, 1, 2, 3)
    g.jobs[7][-1]["steps"][1]["conclusion"] = "skipped"
@wrong("may hide a failure")
def allowed_to_fail(g): g.workflow += "        continue-on-error: true\n"
@wrong("6 of 7 listed")
def unlisted_job(g): g.missing = 1
@wrong("«last» in ci-7-1 is failure")
def late_page(g): g.jobs[7] = [job(f"{i}") for i in range(100)] + [job("last", "failure")]
@wrong("ended with failure")
def failed_run(g): g.run["conclusion"] = "failure"
@wrong("ended with cancelled")
def cancelled_run(g): g.run["conclusion"] = "cancelled"
@wrong("has not ended")
def running(g): g.run.update(status="in_progress", conclusion=None)
@wrong("not a merged pull request")
def no_pull_request(g): g.pulls = []
@wrong("not a merged pull request")
def unmerged(g): g.pulls[0]["merged_at"] = None
@wrong("not a merged pull request")
def merged_as_another(g): g.pulls[0]["merge_commit_sha"] = OTHER
@wrong("not a merged pull request")
def merged_elsewhere(g): g.pulls[0]["base"]["ref"] = "feat/2-other"
@wrong("not a merged pull request")
def two_pull_requests(g): g.pulls *= 2
@wrong("no CI push run")
def no_run(g): g.runs = [g.main]
@wrong("no CI push run")
def run_by_hand(g): g.run["event"] = "workflow_dispatch"
@wrong("no CI push run")
def another_branch(g): g.run["head_branch"] = "fix/3-same-commit"
@wrong("different CI run")
def another_workflow(g): g.run["path"] = ".github/workflows/labels.yml"
@wrong("ended with failure")
def newer_push_failed(g): g.runs.insert(1, dict(g.run, id=8, conclusion="failure"))


# GitHub answers with a run it was not asked for.
@wrong("different CI run")
def unfiltered_by_hand(g): run_by_hand(g); g.filters = False; g.runs.reverse()
@wrong("different CI run")
def unfiltered_branch(g): another_branch(g); g.filters = False; g.runs.reverse()
@wrong("different CI run")
def unfiltered_commit(g): g.run["head_sha"] = OTHER; g.filters = False; g.runs.reverse()


@wrong("«Что изменилось» in ci-7-2 is of an earlier attempt")
def retried_part(g):
    """As GitHub shows a retry of one job: all are listed as the new attempt's, the others with their old start."""
    g.run.update(run_attempt=2, run_started_at="2026-12-29T18:30:00Z")
    g.jobs[7][3]["started_at"] = "2026-12-29T18:30:04Z"


class Proof(unittest.TestCase):
    def setUp(self):
        self.github = GitHub()
        patch = mock.patch.object(ci_proof, "api", lambda path: self.github.api(path))
        patch.start()
        self.addCleanup(patch.stop)

    def main(self):
        return ci_proof.scope("push", "branch", "main", MAIN, 1)

    def test_merged_pull_request(self):
        self.assertEqual(self.main(), ("builds", "https://7/attempts/1 passed every test on these very files"))
        self.assertEqual(ci_proof.tested_by(self.github.main, MAIN)["id"], 7)

    def test_whole_retry(self):
        self.github.run.update(run_attempt=2, run_started_at="2026-12-29T18:00:01Z")
        self.assertEqual(self.main()[0], "builds")

    def test_same_commit_on_another_branch(self):
        self.github.runs.insert(0, dict(self.github.run, id=8, head_branch="fix/3-same-commit", conclusion="failure"))
        self.assertEqual(self.main()[0], "builds")

    def test_bodies_in_parts(self):
        bodies(self.github, 1, 2, 3)
        self.assertEqual(self.main()[0], "builds")

    def test_doubts(self):
        for saying, spoil in DOUBTS:
            with self.subTest(spoil.__name__):
                self.github = GitHub()
                self.assertEqual(self.main()[0], "builds")
                spoil(self.github)
                what, why = self.main()
                self.assertEqual(what, "all", why)
                self.assertIn(saying, why)
                # The installer has only this proof for main's build without tests.
                with self.assertRaisesRegex(SystemExit, re.escape(saying)):
                    ci_proof.tested_by(self.github.main, MAIN)

    def test_silence(self):
        """GitHub fails or answers with something else at each of the questions."""
        self.main()
        for i in range(len(self.github.asked)):
            for answer in (SystemExit("GitHub unavailable"), subprocess.TimeoutExpired("gh", 1), OSError("no gh"),
                           {}, None):
                with self.subTest(question=self.github.asked[i], answer=answer):
                    answers = iter(range(i))
                    def api(path):
                        if next(answers, None) is not None:
                            return self.github.api(path)
                        if isinstance(answer, BaseException):
                            raise answer
                        return answer
                    with mock.patch.object(ci_proof, "api", api):
                        self.assertEqual(self.main()[0], "all")

    def test_own_tests(self):
        """A run that passed the tests itself needs no other: a branch's, or main's after a doubt."""
        self.github.pulls = []
        self.assertEqual(ci_proof.tested_by(self.github.run, HEAD)["id"], 7)
        self.github.jobs[9] = self.github.jobs[7]
        self.assertEqual(ci_proof.tested_by(self.github.main, MAIN)["id"], 9)

    def test_cut_down_branch(self):
        """A trial branch without the stereo test: green, with builds, and never installed."""
        self.github.pulls = []
        trial_without_stereo(self.github)
        with self.assertRaisesRegex(SystemExit, "did not run the whole stereo test.*not a merged pull request"):
            ci_proof.tested_by(self.github.run, HEAD)

    def test_started_again(self):
        """The first attempt may have failed the tests the proof would leave out."""
        self.assertEqual(ci_proof.scope("push", "branch", "main", MAIN, 2), ("all", "started again by hand"))

    def test_always_everything(self):
        for event, kind, name in (("workflow_dispatch", "branch", "main"), ("push", "tag", "v1.2.3"),
                                  ("push", "tag", "main"), ("release", "tag", "v1.2.3")):
            self.assertEqual(ci_proof.scope(event, kind, name, MAIN, 1)[0], "all")
        self.assertEqual(self.github.asked, [])


class Workflow(unittest.TestCase):
    """What ci.yml does with the answer. Its conditions say in GitHub's language when there are builds."""

    def setUp(self):
        text = (ci_proof.ROOT / ci_proof.WORKFLOW).read_text()
        text = re.sub(r"(?m)^ *#.*\n", "", text.split("\njobs:\n")[1])
        self.jobs = dict(re.findall(r"(?ms)^  ([a-z-]+):\n(.*?)(?=^  [a-z-]+:\n|\Z)", text))
        self.needs = {name: re.findall(r"[a-z-]+", (re.findall(r"(?m)^    needs: (.*)", body) or [""])[0])
                      for name, body in self.jobs.items()}
        self.tests = {name for name, body in self.jobs.items()
                      if "    if: needs.changes.outputs.scope == 'all'\n" in body}

    def runs(self, name, scope, results, attempt="1"):
        """Whether the job starts when those it needs ended so."""
        condition = re.search(r"(?ms)^    if: (?:>-\n)?(.*?)(?=^    [a-z])", self.jobs[name])[1]
        condition = condition.replace("${{", "").replace("}}", "")
        # With no status function of its own a condition also asks for success(). All here have one.
        self.assertIn("!cancelled()", condition)
        for old, new in ((r"needs\.changes\.outputs\.scope", repr(scope)),
                         (r"needs\.changes\.outputs\.attempt", "'1'"),
                         (r"github\.run_attempt", repr(attempt)), (r"cancelled\(\)", "False"),
                         (r"contains\(needs\.\*\.result, ('\w+')\)", r"(\1 in results.values())"),
                         (r"needs\.([a-z-]+)\.result", r"results['\1']"),
                         ("&&", "and"), (r"\|\|", "or"), ("!(?!=)", "not ")):
            condition = re.sub(old, new, condition)
        return eval(" ".join(condition.split()), {"results": {need: results[need] for need in self.needs[name]}})

    def ended(self, scope):
        return {name: "skipped" if scope == "builds" and name in self.tests else "success" for name in self.jobs}

    def test_stereo_shares(self):
        """The proof knows the stereo test by these commands, and takes no run that may hide a failure."""
        self.assertNotIn("continue-on-error", (ci_proof.ROOT / ci_proof.WORKFLOW).read_text())
        parts = (ci_proof.ROOT / "tools/stereo_parts.txt").read_text().splitlines()
        shares = [line for line in parts if not line.startswith("#")]
        self.assertIn(f"        part: {list(range(1, len(shares) + 1))}\n", self.jobs["stereo"])
        command = 'PART=${{ matrix.part }} OUT="$PWD/stereo" tools/test_stereo.sh'
        self.assertIn(f"      - run: {command}\n", self.jobs["stereo"])

    def test_bodies_shares(self):
        """Every part of the test of the bodies in the zone is run, and the proof knows them by this command."""
        command, shares = re.search(r"- run: (python3 ref/test_bodies\.py --part \$\{\{ matrix\.part \}\}/(\d+))\n", self.jobs["ref-zone"]).groups()
        self.assertIn(f"        part: {list(range(1, int(shares) + 1))}\n", self.jobs["ref-zone"])

    def test_publish_waits_for_all(self):
        self.assertEqual(set(self.needs["publish"]), set(self.jobs) - {"publish", "release", "all"})
        self.assertEqual(self.tests, set(self.jobs) - {"changes", "docs", "environment", "builds", "publish", "release",
                                                       "all"})

    def test_builds_and_publish(self):
        for scope in ("all", "builds"):
            whole = self.ended(scope)
            self.assertTrue(all(self.runs(name, scope, whole) for name in ("builds", "publish", "release")))
            for name, result in product(self.needs["publish"], ("failure", "cancelled", "skipped")):
                # One without a condition is skipped only after another that did not pass.
                if whole[name] == result or result == "skipped" and "\n    if: " not in self.jobs[name]:
                    continue
                with self.subTest(scope=scope, name=name, result=result):
                    ended = {**whole, name: result}
                    self.assertFalse(self.runs("publish", scope, ended))
                    if name in ("environment", "stereo") and scope == "all":
                        self.assertFalse(self.runs("builds", scope, ended))
            self.assertFalse(self.runs("publish", scope, whole, attempt="2"))
            self.assertFalse(self.runs("release", scope, {**whole, "publish": "skipped"}))
        nothing = {name: "success" if name in ("changes", "docs", "environment") else "skipped" for name in self.jobs}
        for scope in ("links", ""):
            self.assertFalse(any(self.runs(name, scope, nothing) for name in ("builds", "publish", "release")))


class Branch(unittest.TestCase):
    """What a branch changed, in a repository of its own."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        patch = mock.patch.object(ci_proof, "ROOT", Path(self.tmp.name))
        patch.start()
        self.addCleanup(patch.stop)
        self.git("init", "-q", "-b", "main")
        self.commit({"godot/main.gd": "game", "README.md": "text", "docs/a.svg": "picture"})
        self.git("update-ref", "refs/remotes/origin/main", "HEAD")

    def git(self, *command):
        settings = ["-c", "user.name=t", "-c", "user.email=t@example.com", "-c", "commit.gpgSign=false"]
        return subprocess.run(["git", *settings, *command], cwd=self.tmp.name, check=True,
                              stdout=subprocess.PIPE, text=True).stdout

    def commit(self, files):
        for name, text in files.items():
            path = Path(self.tmp.name, name)
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(text)
        self.git("add", "-A")
        self.git("commit", "-q", "--allow-empty", "-m", "change")

    def scope(self):
        with mock.patch("sys.stderr"):
            return ci_proof.scope("push", "branch", "docs/1-text", self.git("rev-parse", "HEAD").strip(), 1)[0]

    def test_documents(self):
        self.commit({})
        self.assertEqual(self.scope(), "links")
        self.commit({"README.md": "other", "docs/a.svg": "other", "docs/новый файл": "", "AGENTS.md": ""})
        self.assertEqual(self.scope(), "links")

    def test_code(self):
        for name in ("godot/main.gd", "ref/новый файл.py", "tools/docs/a.py", "README.md.py", "docs.py"):
            with self.subTest(name):
                self.commit({"docs/geometry.md": name, name: "other"})
                self.assertEqual(self.scope(), "all")
                self.git("reset", "-q", "--hard", "origin/main")

    def test_moved_into_documents(self):
        self.git("mv", "godot/main.gd", "docs/main.gd")
        self.commit({})
        self.assertEqual(self.scope(), "all")

    def test_main_went_on(self):
        self.git("checkout", "-q", "-b", "ahead")
        self.commit({"godot/main.gd": "newer"})
        self.git("update-ref", "refs/remotes/origin/main", "HEAD")
        self.git("checkout", "-q", "main")
        self.commit({"README.md": "other"})
        self.assertEqual(self.scope(), "links")


class Connection(unittest.TestCase):
    """api with a stand-in for gh that fails as often as it is told to."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        gh = Path(self.tmp.name, "gh")
        gh.write_text('#!/bin/sh\ncd "${0%/*}"\necho >> asked\n[ ! -e silent ] || exec sleep 20\n'
                      'if [ "$(wc -l < asked)" -le "$(cat broken)" ]; then echo a longer answer, cut; exit 1; fi\n'
                      'echo \'{"a": "whole"}\'\n')
        gh.chmod(0o755)
        for patch in (mock.patch.dict(os.environ, PATH=f"{self.tmp.name}:{os.environ['PATH']}"),
                      mock.patch.object(ci_proof, "PAUSES", (0.01, 0.01))):
            patch.start()
            self.addCleanup(patch.stop)

    def broken(self, times):
        Path(self.tmp.name, "broken").write_text(str(times))
        Path(self.tmp.name, "asked").write_text("")

    def test_asks_again(self):
        self.broken(2)
        self.assertEqual(ci_proof.api("x"), {"a": "whole"})
        self.broken(2)
        with tempfile.TemporaryFile() as stream:    # nothing is left of the broken ones
            ci_proof.api("x", stream)
            stream.seek(0)
            self.assertEqual(stream.read(), b'{"a": "whole"}\n')

    def test_silent(self):
        Path(self.tmp.name, "silent").touch()
        with mock.patch.object(ci_proof, "PATIENCE", 0.05), self.assertRaisesRegex(SystemExit, "GitHub unavailable"):
            ci_proof.api("x")

    def test_gives_up(self):
        self.broken(3)
        with self.assertRaisesRegex(SystemExit, "GitHub unavailable"):
            ci_proof.api("x")


if __name__ == "__main__":
    unittest.main()
