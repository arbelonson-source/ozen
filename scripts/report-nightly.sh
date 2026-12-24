#!/usr/bin/env bash
set -euo pipefail
FAILED="The nightly iPhone tests failed"
NO_MAC="The nightly iPhone tests never got a Mac"
JOB="Ozen app (iOS Simulator)"
RUN="$GITHUB_SERVER_URL/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID"

issues=$(gh issue list --state open --limit 1000 --json number,title)
open() { jq -r --arg title "$1" 'map(select(.title == $title)) | .[0].number // empty' <<< "$issues"; }

if [ "$RESULT" = success ]; then
  for title in "$FAILED" "$NO_MAC"; do
    number=$(open "$title")
    [ -n "$number" ] || continue
    last=$(gh issue view "$number" --json comments | jq -r '.comments[-1].body // ""')
    [[ "$last" == "Green again"* ]] || gh issue comment "$number" --body "Green again: every iPhone test passed in $RUN"
  done
  exit 0
fi

jobs=$(gh api "repos/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID/attempts/$GITHUB_RUN_ATTEMPT/jobs?per_page=100" || true)
why=$(jq -r --arg job "$JOB" '
  [.jobs[] | select(.name == $job)] | if length != 1 then "unknown" else .[0]
    | if (.steps | length) == 0 and (.runner_id // 0) == 0 then "no mac"
      else [.steps[] | select(.conclusion == "failure" or .conclusion == "cancelled") | .name] | join(", ") end
  end' <<< "$jobs" 2> /dev/null || true)

if [ "$why" = "no mac" ]; then
  title=$NO_MAC
  text="Never got a Mac, so no test ran and nothing is known to be broken: $RUN"
  number=$(open "$FAILED")
  [ -n "$number" ] || number=$(open "$NO_MAC")
else
  title=$FAILED
  text="Did not pass: $RUN"
  [ -z "$why" ] || [ "$why" = unknown ] || text="$text (stopped at: $why)"
  number=$(open "$FAILED")
fi
if [ -n "$number" ]; then
  gh issue comment "$number" --body "$text"
else
  gh issue create --title "$title" --body "$text"
fi
