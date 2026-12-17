#!/bin/bash
set -u
file=${1:?instrument.txt}
[ -s "$file" ] || { echo "no instrumentation output in $file"; exit 1; }
status=0
refused='-1|-2|-3|-4'
[ "${2:-}" = skips-allowed ] && refused='-1|-2'
grep -q '^INSTRUMENTATION_CODE: -1' "$file" || { echo "the instrumentation did not finish (no INSTRUMENTATION_CODE: -1)"; status=1; }
grep -q 'INSTRUMENTATION_FAILED' "$file" && { echo "INSTRUMENTATION_FAILED"; status=1; }
grep -q '^INSTRUMENTATION_STATUS_CODE: 0' "$file" || { echo "no test finished"; status=1; }
grep -Eq "^INSTRUMENTATION_STATUS_CODE: ($refused)\$" "$file" && { echo "a test failed, errored or was skipped"; status=1; }
grep -q '^shortMsg=' "$file" && { echo "the app or the runner crashed"; status=1; }
exit $status
