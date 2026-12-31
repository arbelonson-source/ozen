import io
import json
import unittest
from contextlib import redirect_stdout
from unittest.mock import patch

import retry_missing_macs as retry


RUN = dict(id=53003514244, path=".github/workflows/ci.yml", event="push",
           head_branch="feature/calls-iphone-042", head_sha="abc", run_attempt=1,
           status="completed", conclusion="failure", created_at="2026-12-31T16:54:43Z",
           head_repository={"id": 1}, repository={"id": 1})
MAC = dict(name="Ozen app (iOS Simulator)", conclusion="cancelled", labels=["xcode-27"],
           steps=[], runner_id=0, runner_name="", id=164115446840)
FAILED = dict(name="screenshots", conclusion="failure", labels=["xcode-27"],
              steps=[{"name": "Set up job"}], runner_id=1000034892, runner_name="GitHub Actions")
REPORT = dict(name="Report the nightly iPhone run", conclusion="cancelled",
              labels=["ubuntu-24.04"], steps=[], runner_id=None, runner_name=None, id=164086548455)
MESSAGE = "The job was not acquired by Runner of type hosted even after multiple attempts"


class RetryTests(unittest.TestCase):
    def setUp(self):
        self.runs = [RUN]
        self.jobs = [MAC, {"conclusion": "skipped"}, {"conclusion": "success"}]
        self.branches = [{"name": RUN["head_branch"], "commit": {"sha": "abc"}}]
        self.pulls = []
        self.tags = []
        self.annotations = [{"message": MESSAGE}]
        self.posts = []
        self.error = None

    def gh(self, args, **kwargs):
        path = args[2].split("?", 1)[0].split("/", 3)[-1]
        if path == self.error:
            raise OSError()
        if "POST" in args:
            self.posts.append(path)
            return
        if "--paginate" not in args:
            return json.dumps(next(r for r in self.runs if path == f"actions/runs/{r['id']}")).encode()
        self.assertIn("--slurp", args)
        if path == "actions/runs":
            self.assertIn("created=", args[2])
            self.assertIn("status=completed", args[2])
            pages = [{"workflow_runs": [r]} for r in self.runs]
        elif path.endswith("/jobs"):
            pages = [{"jobs": [j], "total_count": len(self.jobs)} for j in self.jobs]
        elif path.endswith("/annotations"):
            pages = [[], self.annotations if str(MAC["id"]) in path else []]
        else:
            pages = [getattr(self, path)]
        return json.dumps(pages).encode()

    def sweep(self, apply=True):
        output = io.StringIO()
        with patch("subprocess.check_output", self.gh), redirect_stdout(output):
            retry.sweep(apply)
        return output.getvalue()

    def test_missing_mac_and_dependent(self):
        self.jobs.append(REPORT)
        self.assertIn("would start again", self.sweep(False))
        self.assertEqual([], self.posts)
        self.assertIn("started again", self.sweep())
        self.assertEqual(["actions/runs/53003514244/rerun-failed-jobs"], self.posts)

    def test_real_failure_or_mixed_pages(self):
        for jobs in ([FAILED], [MAC, FAILED], [MAC, dict(REPORT, name="Other")]):
            self.jobs = jobs
            self.sweep()
            self.assertEqual([], self.posts)

    def test_requires_all_the_evidence(self):
        for change in (dict(steps=[{}]), dict(runner_id=5), dict(runner_name="assigned"),
                       dict(labels=["ubuntu-24.04"]), dict(steps=None)):
            self.jobs = [dict(MAC, **change)]
            self.sweep()
        self.jobs = [MAC]
        self.annotations = [{"message": "The run was canceled by @example."}]
        self.sweep()
        self.assertEqual([], self.posts)

    def test_replaced_push_and_attempt_limit(self):
        self.branches[0]["commit"]["sha"] = "new"
        self.runs = [dict(RUN, conclusion="cancelled")]
        self.sweep()
        self.runs = [dict(RUN, head_sha="new", run_attempt=8)]
        self.sweep()
        self.assertEqual([], self.posts)

    def test_branch_moves_during_sweep(self):
        with patch.object(retry, "current_heads", side_effect=[[RUN["id"]], []]):
            self.assertIn("changed during sweep", self.sweep())
        self.assertEqual([], self.posts)

    def test_cancelled_run_on_attempt_seven(self):
        self.runs = [dict(RUN, conclusion="cancelled", run_attempt=7)]
        self.sweep()
        self.assertEqual(1, len(self.posts))

    def test_open_pull_head(self):
        self.branches = []
        self.runs = [dict(RUN, event="pull_request")]
        self.pulls = [{"head": {"ref": RUN["head_branch"], "sha": "abc", "repo": {"id": 1}}}]
        self.sweep()
        self.assertEqual(1, len(self.posts))

    def test_newest_release_first_across_pages(self):
        release = dict(RUN, path=".github/workflows/release.yml", event="workflow_dispatch",
                       head_branch="v1")
        self.tags = [{"name": "v1", "commit": {"sha": "abc"}}]
        self.runs = [dict(RUN, id=i) for i in range(3)] + [
            dict(release, id=4, created_at="2026-12-31T15:00:00Z"), dict(release, id=5)]
        self.assertEqual(5, len(self.sweep().splitlines()))
        self.assertEqual(["actions/runs/%d/rerun-failed-jobs" % i for i in (5, 4, 2)], self.posts)

    def test_api_error_after_a_match_aborts_before_writing(self):
        self.runs.append(dict(RUN, id=1))
        self.error = "actions/runs/1/jobs"
        self.assertIn("API error", self.sweep())
        self.assertEqual([], self.posts)


if __name__ == "__main__":
    unittest.main()
