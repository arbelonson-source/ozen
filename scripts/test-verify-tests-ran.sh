#!/usr/bin/env bash
set -u
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
trap 'rm -r -f "$tmp"' EXIT
fail() { echo "FAIL: $1" >&2; echo "--- output:" >&2; cat "$tmp/out" >&2; exit 1; }
run() { bash "$here/verify-tests-ran.sh" "$tmp/log" > "$tmp/out" 2>&1; code=$?; }

cat > "$tmp/log" <<'L'
===== xcodebuild test attempt 1 of 2 on A =====
Executed 3 tests, with 0 failures (0 unexpected) in 9.0 (9.1) seconds
===== xcodebuild test attempt 2 of 2 on B =====
Executed 0 tests, with 0 failures (0 unexpected) in 0.0 (0.0) seconds
L
run
[ "$code" -ne 0 ] || fail "attempt 1's tests made a green attempt 2 with no tests pass"
grep -q "No tests were actually executed" "$tmp/out" || fail "empty last attempt not reported"

cat > "$tmp/log" <<'L'
===== xcodebuild test attempt 1 of 2 on A =====
Executed 0 tests, with 0 failures (0 unexpected) in 0.0 (0.0) seconds
===== xcodebuild test attempt 2 of 2 on B =====
Executed 1 test, with 0 failures (0 unexpected) in 9.0 (9.1) seconds
L
run
[ "$code" -eq 0 ] || fail "a last attempt that ran a test failed (exit $code)"
grep -q "Executed 1 test," "$tmp/out" || fail "the last attempt's summary line was not printed"

cat > "$tmp/log" <<'L'
Executed 5 tests, with 0 failures (0 unexpected) in 9.0 (9.1) seconds
L
run
[ "$code" -eq 0 ] || fail "a log without attempt markers was not searched whole (exit $code)"

: > "$tmp/log"
run
[ "$code" -ne 0 ] || fail "an empty log passed"

bash "$here/verify-tests-ran.sh" "$tmp/missing" > "$tmp/out" 2>&1
[ $? -ne 0 ] || fail "a missing log passed"

cat > "$tmp/log" <<'L'
===== xcodebuild test attempt 1 of 2 on A =====
✔ Test run with 13 tests in 4 suites passed after 1 second.
===== xcodebuild test attempt 2 of 2 on B =====
Executed 0 tests, with 0 failures (0 unexpected) in 0.0 (0.0) seconds
L
bash "$here/verify-tests-ran.sh" "$tmp/log" --swift-testing > "$tmp/out" 2>&1
[ $? -ne 0 ] || fail "a Swift run from before the retry was counted"

echo '✔ Test run with 2 tests in 1 suite passed after 0.3 seconds.' >> "$tmp/log"
run
[ "$code" -ne 0 ] || fail "a Swift count replaced the required UI test count"
bash "$here/verify-tests-ran.sh" "$tmp/log" --swift-testing > "$tmp/out" 2>&1
[ $? -eq 0 ] || fail "the app job rejected a Swift Testing summary"
grep -q 'Test run with 2 tests' "$tmp/out" || fail "Swift test count missing"
