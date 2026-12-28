#!/usr/bin/env bash
set -euo pipefail
FAILED="The nightly $TESTS tests failed"
NO_MACHINE="The nightly $TESTS tests never got a $MACHINE"
RUN="$GITHUB_SERVER_URL/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID/attempts/$GITHUB_RUN_ATTEMPT"

issues=$(gh issue list --state open --limit 1000 --json number,title)
open() { jq -r --arg title "$1" 'map(select(.title == $title)) | .[0].number // empty' <<< "$issues"; }

if [ "$RESULT" = success ]; then
  latest=
  for title in "$FAILED" "$NO_MACHINE"; do
    number=$(open "$title")
    [ -n "$number" ] || continue
    if [ -z "${latest:-}" ]; then
      workflow=${GITHUB_WORKFLOW_REF%%@*}
      latest=$(gh api "repos/$GITHUB_REPOSITORY/actions/workflows/${workflow##*/}/runs?event=schedule&per_page=1" \
        --jq '.workflow_runs[0].id') || exit 0
      [ "$latest" = "$GITHUB_RUN_ID" ] || exit 0
    fi
    last=$(gh issue view "$number" --json comments | jq -r '
      [.comments[] | select(.author.login == "github-actions" or .author.login == "github-actions[bot]")] | last.body // ""')
    [[ "$last" == "Green again"* ]] || gh issue comment "$number" --body "Green again. The nightly $TESTS checks passed in $RUN"
  done
  exit 0
fi

jobs=$(gh api "repos/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID/attempts/$GITHUB_RUN_ATTEMPT/jobs?per_page=100") || jobs=
why=$(jq -r --arg job "$JOB" '
  [.jobs[] | select(.name == $job)] | if length != 1 then "unknown" else .[0]
    | if .steps == [] and .runner_id == 0 then "no machine"
      else [.steps[] | select(.conclusion == "failure" or .conclusion == "cancelled") | .name] | join(", ") end
  end' <<< "$jobs" 2> /dev/null || true)

if [ "$why" = "no machine" ]; then
  title=$NO_MACHINE
  text="Never got a $MACHINE, so no test ran and nothing is known to be broken: $RUN"
  number=$(open "$FAILED")
  [ -n "$number" ] || number=$(open "$NO_MACHINE")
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
