"""ci_proof.py against a made-up GitHub: main leaves the tests out after a merged pull request that
passed them all on the same files, and each thing wrong with that proof brings them back. The
installer refuses a build on the same doubts. On real commits: python3 tools/ci_proof.py --help."""
import copy
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest import mock
from urllib.parse import parse_qs, urlsplit

import ci_proof

MAIN, HEAD, OTHER = "a" * 40, "b" * 40, "c" * 40
BRANCH = "fix/1-тест"
STARTED = "2026-12-29T18:00:00Z"
JOBS = ["Что изменилось", "Стерео-тест 1", "Стерео-тест 2", "Тесты в Godot", "Публикация", "Все проверки"]


def job(name, conclusion="success", started_at="2026-12-29T18:00:05Z"):
    return dict(name=name, conclusion=conclusion, started_at=started_at)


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
        self.missing = 0        # how many jobs GitHub counts but does not list
        self.asked = []

    def api(self, path):
        self.asked.append(path)
        url = urlsplit(path)
        query = {k: v[0] for k, v in parse_qs(url.query).items()}
        parts = url.path.split("/")
        if parts[0] == "commits":
            return copy.deepcopy(self.pulls)
        if parts[:2] == ["git", "commits"]:
            return dict(tree=dict(sha=self.trees[parts[2]]))
        if parts[1] == "workflows":
            found = [r for r in self.runs if r["head_sha"] == query["head_sha"] and (not self.filters or
                     r["event"] == query["event"] and query.get("branch", r["head_branch"]) == r["head_branch"])]
            return dict(workflow_runs=found[:int(query["per_page"])])
        assert parts[:2] == ["actions", "runs"] and parts[3] == "attempts" and parts[5] == "jobs", path
        run = next(r for r in self.runs if r["id"] == int(parts[2]))
        assert run["run_attempt"] == int(parts[4]), path
        size, page = int(query["per_page"]), int(query["page"])
        jobs = self.jobs[run["id"]]
        return dict(total_count=len(jobs) + self.missing, jobs=jobs[size * (page - 1):size * page])


# What can be wrong with the proof.
def other_files(g): g.trees[HEAD] = "2" * 40
def skipped_job(g): g.jobs[7][1]["conclusion"] = "skipped"
def documents_only(g): g.jobs[7][1:4] = [job(name, "skipped") for name in JOBS[1:4]]
def failed_job(g): g.jobs[7][2]["conclusion"] = "failure"
def cancelled_job(g): g.jobs[7][3]["conclusion"] = "cancelled"
def unfinished_job(g): g.jobs[7][3]["conclusion"] = None
def failed_run(g): g.run["conclusion"] = "failure"
def cancelled_run(g): g.run["conclusion"] = "cancelled"
def running(g): g.run.update(status="in_progress", conclusion=None)
def no_jobs(g): g.jobs[7] = []
def unlisted_job(g): g.missing = 1
def late_page(g): g.jobs[7] = [job(f"{i}") for i in range(100)] + [job("last", "failure")]
def no_pull_request(g): g.pulls = []
def unmerged(g): g.pulls[0]["merged_at"] = None
def merged_as_another(g): g.pulls[0]["merge_commit_sha"] = OTHER
def merged_elsewhere(g): g.pulls[0]["base"]["ref"] = "feat/2-other"
def two_pull_requests(g): g.pulls *= 2
def no_run(g): g.runs = [g.main]
def run_by_hand(g): g.run["event"] = "workflow_dispatch"
def another_branch(g): g.run["head_branch"] = "fix/3-same-commit"
def another_workflow(g): g.run["path"] = ".github/workflows/labels.yml"
def by_hand_unfiltered(g): run_by_hand(g); g.filters = False
def another_branch_unfiltered(g): another_branch(g); g.filters = False
def newer_push_failed(g): g.runs.insert(1, dict(g.run, id=8, conclusion="failure"))


def retried_part(g):
    """As GitHub shows a retry of one job: all are listed as the new attempt's, the others with their old start."""
    g.run.update(run_attempt=2, run_started_at="2026-12-29T18:30:00Z")
    g.jobs[7][3]["started_at"] = "2026-12-29T18:30:04Z"


DOUBTS = [other_files, skipped_job, documents_only, failed_job, cancelled_job, unfinished_job, failed_run,
          cancelled_run, running, no_jobs, unlisted_job, late_page, no_pull_request, unmerged, merged_as_another,
          merged_elsewhere, two_pull_requests, no_run, run_by_hand, another_branch, another_workflow,
          by_hand_unfiltered, another_branch_unfiltered, newer_push_failed, retried_part]


class Proof(unittest.TestCase):
    def setUp(self):
        self.github = GitHub()
        patch = mock.patch.object(ci_proof, "api", lambda path: self.github.api(path))
        patch.start()
        self.addCleanup(patch.stop)

    def main(self):
        return ci_proof.scope("push", "branch", "main", MAIN)

    def test_merged_pull_request(self):
        self.assertEqual(self.main(), ("builds", "https://7/attempts/1 passed every test on these very files"))
        self.assertEqual(ci_proof.tested_by(self.github.main, MAIN)["id"], 7)

    def test_whole_retry(self):
        self.github.run.update(run_attempt=2, run_started_at="2026-12-29T18:00:01Z")
        self.assertEqual(self.main()[0], "builds")

    def test_same_commit_on_another_branch(self):
        self.github.runs.insert(0, dict(self.github.run, id=8, head_branch="fix/3-same-commit", conclusion="failure"))
        self.assertEqual(self.main()[0], "builds")

    def test_doubts(self):
        for spoil in DOUBTS:
            with self.subTest(spoil.__name__):
                self.github = GitHub()
                self.assertEqual(self.main()[0], "builds")
                spoil(self.github)
                what, why = self.main()
                self.assertEqual(what, "all", why)
                # The installer has only this proof for main's build without tests.
                with self.assertRaises(SystemExit):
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

    def test_always_everything(self):
        for event, kind, name in (("workflow_dispatch", "branch", "main"), ("push", "tag", "v1.2.3"),
                                  ("push", "tag", "main"), ("release", "tag", "v1.2.3")):
            self.assertEqual(ci_proof.scope(event, kind, name, MAIN)[0], "all")
        self.assertEqual(self.github.asked, [])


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
            return ci_proof.scope("push", "branch", "docs/1-text", self.git("rev-parse", "HEAD").strip())[0]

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
        gh.write_text('#!/bin/sh\ncd "${0%/*}"\necho >> asked\n'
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

    def test_gives_up(self):
        self.broken(3)
        with self.assertRaisesRegex(SystemExit, "GitHub unavailable"):
            ci_proof.api("x")


if __name__ == "__main__":
    unittest.main()
