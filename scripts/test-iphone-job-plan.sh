#!/usr/bin/env bash
set -u
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
trap 'rm -r -f "$tmp"' EXIT
fail() { echo "FAIL: $1" >&2; echo "--- output:" >&2; cat "$tmp/log" >&2; exit 1; }

mkdir "$tmp/bin" "$tmp/repo"
cat > "$tmp/bin/gh" <<'G'
#!/bin/bash
echo "$*" >> "$PLAN_TEST_DIR/calls"
cat "$PLAN_TEST_DIR/answer"
exit "${FAKE_GH_EXIT:-0}"
G
chmod +x "$tmp/bin/gh"

g() { git -C "$tmp/repo" -c user.name=test -c user.email=test@example.invalid -c commit.gpgsign=false "$@"; }
commit() {
  mkdir -p "$tmp/repo/$(dirname "$1")"
  echo "$RANDOM $RANDOM" >> "$tmp/repo/$1"
  g add -A && g commit -q -m "$1"
}
g init -q -b master
commit README.md
base=$(g rev-parse HEAD)
g update-ref refs/remotes/origin/master "$base"
branch() {
  g checkout -q -f --detach "$base"
  local f
  for f in "$@"; do commit "$f"; done
}

plan() {
  : > "$tmp/output"; : > "$tmp/calls"
  sha=$(g rev-parse HEAD)
  (cd "$tmp/repo" && env PATH="$tmp/bin:$PATH" PLAN_TEST_DIR="$tmp" GITHUB_REPOSITORY=o/r GITHUB_SHA="$sha" \
    GITHUB_RUN_ID=900 GITHUB_RUN_ATTEMPT=1 GITHUB_OUTPUT="$tmp/output" "$@" \
    bash "$here/iphone-job-plan.sh") > "$tmp/log" 2>&1
  ios=$(sed -n 's/^ios=//p' "$tmp/output")
  watchdog=$(sed -n 's/^watchdog=//p' "$tmp/output")
}
on_branch() { plan GITHUB_EVENT_NAME=push GITHUB_REF=refs/heads/some-branch "$@"; }
on_master() { plan GITHUB_EVENT_NAME=push GITHUB_REF=refs/heads/master BEFORE="$base" "$@"; }
want() { [ "$ios $watchdog" = "$1 $2" ] || fail "$3: iPhone job $ios, self-test $watchdog; wanted $1, $2"; }

# One earlier job per argument: conclusion, start time, run, and what else to change in it.
# No conclusion means the job has not finished.
answer() {
  local a c t r more list=""
  for a in "$@"; do
    IFS='|' read -r c t r more <<< "$a"
    list+=$(jq -nc --arg c "$c" --arg t "$t" --arg r "$r" --arg sha "$(g rev-parse HEAD)" "{
      name: \"Ozen app (iOS Simulator)\", head_sha: \$sha, app: {slug: \"github-actions\"},
      status: (if \$c == \"\" then \"queued\" else \"completed\" end),
      conclusion: (if \$c == \"\" then null else \$c end),
      started_at: \"2026-12-24T\(\$t):00Z\", details_url: \"https://github.com/o/r/actions/runs/\(\$r)/job/1\"} ${more:+| $more}")
  done
  jq -sc '{total_count: length, check_runs: .}' <<< "$list" > "$tmp/answer"
}

branch android/app/Main.kt server/ozen_server.py
on_branch
want false false "a branch that touches only Android and the server"
[ ! -s "$tmp/calls" ] || fail "a branch asked GitHub about earlier jobs"
for f in notices/ios/THIRD-PARTY-NOTICES.txt App/Ozen/A.swift Sources/OzenKit/A.swift Tests/Fixtures/logic/a.json project.yml Package.swift scripts/check-bundled-models.sh scripts/iphone-job-plan.sh; do
  branch "$f" android/app/Main.kt
  on_branch
  want true false "a branch that touches $f"
done
for f in .github/workflows/ci.yml scripts/run-tests-with-watchdog.sh scripts/test-run-tests-with-watchdog.sh \
  scripts/unfinished-tests.sh scripts/test-unfinished-tests.sh scripts/verify-tests-ran.sh scripts/test-verify-tests-ran.sh; do
  branch "$f" android/app/Main.kt
  on_branch
  want true true "a branch whose first commit touches $f"
done
branch android/app/Main.kt
g update-ref -d refs/remotes/origin/master
on_branch
want true true "a branch that cannot be compared with master"
g update-ref refs/remotes/origin/master "$base"
for event in schedule workflow_dispatch; do
  answer 'success|09:00|1'
  plan GITHUB_EVENT_NAME="$event" GITHUB_REF=refs/heads/master
  want true true "a $event run"
done

branch App/Ozen/A.swift
answer 'success|09:00|1'
on_master
want false false "master on a commit whose iPhone job passed"
grep -q "repos/o/r/commits/$(g rev-parse HEAD)/check-runs" "$tmp/calls" || fail "the question was not about this commit"
grep -q "filter=all" "$tmp/calls" || fail "only the latest job was asked about, so an earlier failure would stay unseen"
answer 'cancelled|08:00|1' 'success|09:00|1' 'skipped|10:00|2'
on_master
want false false "master on a commit that passed after a try without a Mac"
answer 'success|09:00|1' '|10:00|900'
on_master
want false false "master on a passed commit while its own new job is listed"

must_test() {
  on_master "${@:2}"
  want true false "master, $1"
}
answer; must_test "no earlier job"
answer 'skipped|09:00|1'; must_test "the earlier job was skipped"
answer 'cancelled|09:00|1'; must_test "the earlier job never got a Mac"
answer 'failure|09:00|1'; must_test "the earlier job failed"
answer 'success|09:00|1' 'failure|10:00|1'; must_test "a failure after the pass"
answer 'failure|08:00|1' 'success|09:00|1'; must_test "a failure before the pass"
answer 'success|09:00|1' 'timed_out|10:00|2'; must_test "a time limit after the pass"
answer 'timed_out|08:00|1' 'success|09:00|2'; must_test "a time limit before the pass"
answer 'success|09:00|1' 'cancelled|10:00|2'; must_test "a cut-off job after the pass"
answer 'cancelled|10:00|2' 'success|09:00|1'; must_test "a cut-off job after the pass, listed newest first as GitHub does"
answer 'success|09:00|1' '|10:00|2'; must_test "another job of this commit still waits"
answer 'success|09:00|1|.name = "OzenKit (Linux, portable core)"'; must_test "the pass is another job's"
answer 'success|09:00|1|.head_sha = "0000"'; must_test "the pass is another commit's"
answer 'success|09:00|1|.app.slug = "someone-else"'; must_test "the pass was not given by GitHub Actions"
answer 'success|09:00|1|del(.details_url)'; must_test "an answer with a part missing"
answer 'success|09:00|1'
must_test "GitHub answers with an error" FAKE_GH_EXIT=1
must_test "the run was started again" GITHUB_RUN_ATTEMPT=2
jq '.total_count = 101' "$tmp/answer" > "$tmp/more" && mv "$tmp/more" "$tmp/answer"; must_test "the list is longer than the answer"
echo '{"message": "Not Found"}' > "$tmp/answer"; must_test "an answer without a list"
echo '<html>' > "$tmp/answer"; must_test "an answer that is not JSON"
: > "$tmp/answer"; must_test "an empty answer"

answer 'success|09:00|1'
on_master BEFORE=0000000000000000000000000000000000000000
want false true "master with no known commit before it"
branch scripts/run-tests-with-watchdog.sh
answer 'cancelled|09:00|1'
on_master
want true true "master on a watchdog change that never passed"

# A plan that breaks leaves its answers empty, and only "false" may skip anything then.
: > "$tmp/log"
workflow="$here/../.github/workflows/ci.yml"
grep -qF "if: \${{ (github.event_name != 'push' || !startsWith(github.ref_name, 'gate-')) && !cancelled() && needs.changes.outputs.ios != 'false' }}" "$workflow" \
  || fail "ci.yml must honor a manual iPhone run even on a temporary branch and run when a plan gives no answer"
uses=$(grep -c "needs\.changes\.outputs\." "$workflow")
[ "$uses" -eq "$(grep -c "needs\.changes\.outputs\.[a-z]* != 'false'" "$workflow")" ] || fail "ci.yml reads the plan some other way than != 'false'"
[ "$uses" -eq 3 ] || fail "ci.yml reads the plan in $uses places, not 3"

echo "iPhone job plan tests passed"
