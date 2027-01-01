import argparse
import json
import subprocess
from datetime import datetime, timedelta, timezone

MISSING = "The job was not acquired by Runner of type hosted even after multiple attempts"
ERRORS = (OSError, subprocess.SubprocessError, ValueError, KeyError, TypeError)
RELEASE = ".github/workflows/release.yml"
# The jobs API omits needs. Only accept unstarted cancellations on known edges.
DEPENDENCIES = {
    (RELEASE, "Publish both as one GitHub Release"): "Build unsigned device IPA",
    (".github/workflows/ci.yml", "Report the nightly iPhone run"): "Ozen app (iOS Simulator)",
    **{(".github/workflows/android-wer-nightly.yml", f"Report the nightly {test} tests"):
       "Smoke alarm alert, iPhone classifier"
       for test in ("Hebrew accuracy", "Android smoke alarm", "iPhone smoke alarm")},
}


def api(path, *flags):
    return subprocess.check_output(["gh", "api", "repos/{owner}/{repo}/" + path, *flags],
                                   stderr=subprocess.PIPE, timeout=30)


def items(path, key=None):
    path += ("&" if "?" in path else "?") + "per_page=100"
    pages = json.loads(api(path, "--paginate", "--slurp"))
    rows = [row for page in pages for row in (page[key] if key else page)]
    if key == "jobs" and len(rows) != pages[0]["total_count"]:
        raise ValueError("Incomplete jobs")
    return rows


def job_reason(run):
    missing = set()
    needed = set()
    for job in items(f"actions/runs/{run['id']}/jobs", "jobs"):
        result = job["conclusion"]
        if result in ("success", "skipped"):
            continue
        if (result not in ("failure", "cancelled") or job["steps"] != []
                or job["runner_id"] not in (0, None) or job["runner_name"]):
            return "a job ran or failed for another reason"
        notes = items(f"check-runs/{job['id']}/annotations")
        mac = any(label.startswith(("macos-", "xcode-")) for label in job["labels"])
        if mac and notes and all(note["message"] == MISSING for note in notes):
            missing.add(job["name"])
        elif result == "cancelled" and not notes:
            needed.add(DEPENDENCIES.get((run["path"], job["name"])))
        else:
            return "no matching hosted Mac annotation"
    if not missing or not needed <= missing:
        return "no missing Mac or unrelated cancellation"
    return None


def release(run):
    return run["path"] == RELEASE or run["event"] == "release"


def current_heads(runs):
    branches = {(b["name"], b["commit"]["sha"]) for b in items("branches")}
    pulls = {(h["repo"]["id"], h["ref"], h["sha"]) for pr in items("pulls")
             for h in [pr["head"]] if h["repo"]}
    tags = set()
    if any(map(release, runs)):
        tags = {(t["name"], t["commit"]["sha"]) for t in items("tags")}
    for run in runs:
        ref = run["head_branch"], run["head_sha"]
        origin = (run["head_repository"] or {}).get("id")
        branch = origin == run["repository"]["id"] and ref in branches
        pull = (origin, *ref) in pulls
        if pull or (not run["event"].startswith("pull_request") and
                    (branch or (release(run) and ref in tags))):
            yield run["id"]


def plan(runs):
    heads = set(current_heads(runs))
    reasons = {}
    selected = []
    for run in runs:
        number = run["id"]
        if run["run_attempt"] >= 8:
            reason = "attempt limit reached"
        elif number not in heads:
            reason = "no current branch, open pull request or release tag for this run"
        elif len(selected) >= 3:
            reason = "sweep limit reached"
        else:
            reason = job_reason(run)
            if not reason:
                selected.append(run)
        reasons[number] = reason
    if selected:
        heads = set(current_heads(selected))
    for run in selected:
        current = json.loads(api(f"actions/runs/{run['id']}"))
        if run["id"] not in heads or any(current[k] != run[k] for k in (
                "status", "conclusion", "run_attempt")):
            reasons[run["id"]] = "run changed during sweep"
    return reasons


def sweep(apply=False):
    since = (datetime.now(timezone.utc) - timedelta(hours=12)).strftime("%Y-%m-%dT%H:%M:%SZ")
    runs = []
    try:
        recent = items(f"actions/runs?status=completed&created=%3E%3D{since}", "workflow_runs")
        unique = {r["id"]: r for r in recent if r["status"] == "completed"
                  and r["conclusion"] in ("failure", "cancelled")}
        runs = sorted(unique.values(), key=lambda r: (release(r), r["created_at"], r["id"]),
                      reverse=True)
        reasons = plan(runs) if runs else {}
    except ERRORS:
        for run in runs:
            print(f"Run {run['id']} skipped, API error during sweep")
        if not runs:
            print("API error listing runs, nothing started")
        return 1

    failed = False
    for number, reason in reasons.items():
        if not reason:
            if not apply:
                reason = "would start again"
            elif failed:
                reason = "skipped after API error"
            else:
                try:
                    api(f"actions/runs/{number}/rerun-failed-jobs", "--method", "POST")
                    reason = "started again"
                except ERRORS:
                    failed = True
                    reason = "API error requesting retry"
        print(f"Run {number} {reason}")
    return int(failed)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--apply", action="store_true")
    raise SystemExit(sweep(parser.parse_args().apply))
