#!/usr/bin/env bash
set -uo pipefail
JOB="Ozen app (iOS Simulator)"
BUILDS='^(notices/|App/|Sources/|Tests/|Package[^/]*\.(swift|resolved)$|project\.yml$|[^/]+\.(xcodeproj|xcworkspace|xcconfig|xctestplan)(/|$)|\.github/workflows/ci\.yml$|scripts/(check-bundled-models|unfinished-tests|test-unfinished-tests|run-tests-with-watchdog|test-run-tests-with-watchdog|verify-tests-ran|test-verify-tests-ran|iphone-job-plan)\.sh$)'
WATCHDOG='^(\.github/workflows/ci\.yml|scripts/(test-)?(run-tests-with-watchdog|unfinished-tests|verify-tests-ran)\.sh)$'
work=$(mktemp -d)
trap 'rm -r -f "$work"' EXIT

changed() { git diff -z --no-renames --name-only "$@" -- > "$work/raw" && tr '\0' '\n' < "$work/raw" > "$work/changed"; }

untouched() { [ -f "$work/changed" ] && { grep -E "$1" "$work/changed"; [ $? -eq 1 ]; }; }

earlier_result() {
  timeout 60 gh api -X GET "repos/$GITHUB_REPOSITORY/commits/$GITHUB_SHA/check-runs" \
    -f check_name="$JOB" -f filter=all -F per_page=100 > "$work/checks.json" || { echo "GitHub did not answer"; return; }
  jq -r --arg job "$JOB" --arg sha "$GITHUB_SHA" --arg own "/runs/$GITHUB_RUN_ID/" '
    if .total_count != (.check_runs | length) then "not every earlier job was listed"
    else [.check_runs[] | select(.details_url | contains($own) | not)]
      | if length == 0 then "no earlier job"
        elif any(.[]; .name != $job or .head_sha != $sha or .app.slug != "github-actions") then "an answer about something else"
        elif any(.[]; .status != "completed") then "an earlier job is not finished"
        elif any(.[]; .conclusion | IN("success", "cancelled", "skipped") | not) then "an earlier job failed"
        else (map(select(.conclusion != "skipped")) | sort_by(.started_at) | last | .conclusion) as $newest
          | if $newest == "success" then "passed" else "no earlier job passed last" end
        end
    end' "$work/checks.json" || echo "GitHub's answer could not be read"
}

ios=true
watchdog=true
if [ "$GITHUB_EVENT_NAME" = push ] && [ "$GITHUB_REF" = refs/heads/master ]; then
  changed "${BEFORE:-none}" HEAD && untouched "$WATCHDOG" && watchdog=false
  if [ "${GITHUB_RUN_ATTEMPT:-}" = 1 ]; then
    earlier=$(earlier_result)
    echo "This commit's earlier iPhone job: $earlier"
    [ "$earlier" = passed ] && ios=false
  else
    echo "Started again by hand, so it tests"
  fi
elif [ "$GITHUB_EVENT_NAME" = push ]; then
  if changed origin/master...HEAD; then
    untouched "$BUILDS" && ios=false
    untouched "$WATCHDOG" && watchdog=false
  fi
fi
echo "iPhone job needed: $ios, watchdog self-test needed: $watchdog"
{ echo "ios=$ios"; echo "watchdog=$watchdog"; } >> "$GITHUB_OUTPUT"
