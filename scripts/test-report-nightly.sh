#!/usr/bin/env bash
set -u
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
trap 'rm -r -f "$tmp"' EXIT
fail() { echo "FAIL: $1" >&2; echo "--- output:" >&2; cat "$tmp/log" "$tmp/said" >&2; exit 1; }

mkdir "$tmp/bin"
cat > "$tmp/bin/gh" <<'G'
#!/bin/bash
d=$NIGHTLY_TEST_DIR
case "$1 $2" in
  "issue list") cat "$d/issues" ;;
  "issue view") cat "$d/comments" ;;
  "issue comment"|"issue create") echo "$*" >> "$d/said" ;;
  api*) cat "$d/jobs"; exit "${FAKE_API_EXIT:-0}" ;;
  *) echo "unexpected: gh $*" >&2; exit 9 ;;
esac
G
chmod +x "$tmp/bin/gh"

FAILED='{"number":7,"title":"The nightly iPhone tests failed"}'
NO_MAC='{"number":8,"title":"The nightly iPhone tests never got a Mac"}'
OTHER='{"number":9,"title":"The nightly iPhone tests failed on my phone"}'
report() {
  : > "$tmp/said"
  env PATH="$tmp/bin:$PATH" NIGHTLY_TEST_DIR="$tmp" GITHUB_SERVER_URL=https://github.com GITHUB_REPOSITORY=o/r \
    GITHUB_RUN_ID=55 GITHUB_RUN_ATTEMPT=1 TESTS=iPhone MACHINE=Mac JOB="Ozen app (iOS Simulator)" RESULT="$1" "${@:2}" bash "$here/report-nightly.sh" > "$tmp/log" 2>&1 \
    || fail "the report itself failed"
}
said() { [ "$(cat "$tmp/said")" = "$1" ] || fail "$2, wanted: $1"; }
job() { echo "{\"jobs\":[{\"name\":\"What changed\",\"runner_id\":3,\"steps\":[]},{\"name\":\"Ozen app (iOS Simulator)\",$1}]}" > "$tmp/jobs"; }
url=https://github.com/o/r/actions/runs/55
lost="Never got a Mac, so no test ran and nothing is known to be broken: $url"
echo '{"comments":[]}' > "$tmp/comments"

job '"runner_id":0,"steps":[]'
echo "[$OTHER]" > "$tmp/issues"
report cancelled
said "issue create --title The nightly iPhone tests never got a Mac --body $lost" "a first night without a Mac"
echo "[$NO_MAC]" > "$tmp/issues"
report cancelled
said "issue comment 8 --body $lost" "a second night without a Mac"
echo "[$NO_MAC,$FAILED]" > "$tmp/issues"
report failure
said "issue comment 7 --body $lost" "a night without a Mac after a failure"

job '"runner_id":12,"steps":[{"name":"Build for testing","conclusion":"success"},{"name":"Run the tests","conclusion":"failure"}]'
echo "[$OTHER,$NO_MAC]" > "$tmp/issues"
report failure
said "issue create --title The nightly iPhone tests failed --body Did not pass: $url (stopped at: Run the tests)" "a real failure beside an open no-Mac issue"
echo "[$FAILED]" > "$tmp/issues"
report failure
said "issue comment 7 --body Did not pass: $url (stopped at: Run the tests)" "another real failure"
: > "$tmp/jobs"
report failure FAKE_API_EXIT=1
said "issue comment 7 --body Did not pass: $url" "a failure GitHub would not describe"
echo '<html>' > "$tmp/jobs"
report cancelled
said "issue comment 7 --body Did not pass: $url" "a failure described in something other than JSON"

job '"conclusion":"cancelled"'
report cancelled
said "issue comment 7 --body Did not pass: $url" "incomplete job details cannot establish that no runner was assigned"
job '"runner_id":0,"steps":[]'
report cancelled FAKE_API_EXIT=1
said "issue comment 7 --body Did not pass: $url" "a failed request cannot establish that no runner was assigned"

green="Green again. The nightly iPhone checks passed in $url"
echo '{"comments":[{"body":"Green again: old"},{"body":"Did not pass: x"}]}' > "$tmp/comments"
echo "[$FAILED,$OTHER,$NO_MAC]" > "$tmp/issues"
report success
said "issue comment 7 --body $green
issue comment 8 --body $green" "the first green night"
echo '{"comments":[{"body":"Did not pass: x"},{"body":"Green again: last night"}]}' > "$tmp/comments"
report success
said "" "a second green night"
echo "[$OTHER]" > "$tmp/issues"
report success
said "" "a green night with nothing open"

ANDROID='{"number":4,"title":"The nightly Android device tests failed"}'
echo "[$FAILED,$ANDROID]" > "$tmp/issues"
echo '{"jobs":[{"name":"Android device tests (emulator smoke subset)","runner_id":5,"steps":[{"name":"Count the tests that ran","conclusion":"failure"}]}]}' > "$tmp/jobs"
android() { report "$1" TESTS="Android device" MACHINE="Linux machine" JOB="Android device tests (emulator smoke subset)"; }
android failure
said "issue comment 4 --body Did not pass: $url (stopped at: Count the tests that ran)" "a failed Android night beside the iPhone's issue"
echo '{"comments":[]}' > "$tmp/comments"
android success
said "issue comment 4 --body Green again. The nightly Android device checks passed in $url" "a green Android night beside the iPhone's issue"

workflows="$here/../.github/workflows"
for f in ci android-device-tests; do
  job=$(sed -n 's/^ *JOB: "\(.*\)"$/\1/p' "$workflows/$f.yml")
  [ -n "$job" ] && grep -qxF "    name: $job" "$workflows/$f.yml" || fail "$f.yml reports on a job it does not have: $job"
done

echo "nightly report tests passed"
