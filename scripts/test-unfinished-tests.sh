#!/usr/bin/env bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
fail() { echo "FAIL: $1" >&2; echo "--- output:" >&2; cat "$tmp/out" >&2; exit 1; }
run() { "$here/unfinished-tests.sh" "$tmp/log" > "$tmp/out"; }

cat > "$tmp/log" <<'L'
◇ Test run started.
◇ Test plainNamed() started.
◇ Test "with a name" started.
✔ Test "with a name" passed after 0.1 seconds.
◇ Test finishedBare() started.
✔ Test finishedBare() passed after 0.1 seconds.
L
run
grep -q "1 test(s) started and never finished" "$tmp/out" || fail "bare test not counted"
grep -q "^  plainNamed()$" "$tmp/out" || fail "bare test name not printed"
if grep -q "finishedBare" "$tmp/out"; then fail "finished bare test listed"; fi

cat > "$tmp/log" <<'L'
◇ Test "same name" started.
◇ Test "same name" started.
✔ Test "same name" passed after 0.1 seconds.
◇ Test "other" started.
✔ Test "other" passed after 0.1 seconds.
L
run
grep -q "1 test(s) started and never finished" "$tmp/out" || fail "repeated name collapsed"
grep -q '^  "same name"$' "$tmp/out" || fail "repeated name not printed"

cat > "$tmp/log" <<'L'
◇ Test "twice" started.
◇ Test "twice" started.
L
run
grep -q "2 test(s) started and never finished" "$tmp/out" || fail "two outstanding runs not counted"
grep -q '"twice"  (x2)' "$tmp/out" || fail "outstanding count not shown"

cat > "$tmp/log" <<'L'
/work/Sources/OzenKit/A.swift:12:5: error: cannot find 'x' in scope
** TEST BUILD FAILED **
L
run
grep -q "the build failed" "$tmp/out" || fail "build failure not named"
if grep -qi "runner" "$tmp/out"; then fail "runner blamed for a build failure"; fi

cat > "$tmp/log" <<'L'
Testing started
Test session results, code coverage, and logs:
	Ozen (10787) encountered an error (The test runner hung before establishing connection.)
2026-12-08 16:26:21.001 xcodebuild[1601:33504]  iOSSimulator: unable to connect to "com.apple.instruments.deviceservice.lockdown"
L
run
grep -q "test runner hung or never connected" "$tmp/out" || fail "runner hang not named"
if grep -q "build failed" "$tmp/out"; then fail "build blamed for a runner hang"; fi

cat > "$tmp/log" <<'L'
◇ Test "param" started.
◇ Test case passing 1 argument x → 1 to "param" started.
◇ Test case passing 1 argument x → 2 to "param" started.
✔ Test "param" with 2 test cases passed after 0.001 seconds.
L
run
grep -q "Every test that started also finished" "$tmp/out" || fail "test cases of a finished test listed"

cat > "$tmp/log" <<'L'
◇ Test "a read after Try again has started another read is not taken" started.
✔ Test "a read after Try again has started 2026-12-09 16:39:02.592839+0000 Ozen[1:2] [VoiceDBClient] Error fetching voices
another read is not taken" passed after 0.001 seconds.
L
run
grep -q "Every test that started also finished" "$tmp/out" || fail "pass line split by another log line not joined"

cat > "$tmp/log" <<'L'
◇ Test "A" started.
◇ Test "B" started.
✔ Test "A 2026-12-09 16:39:02.592839+0000 Ozen[1:2] diagnostic
✔ Test "B" passed after 0.001 seconds.
L
run
grep -q "1 test(s) started and never finished" "$tmp/out" || fail "a pass line after a broken one was swallowed"
grep -q '^  "A"$' "$tmp/out" || fail "the test with the broken pass line not listed"
if grep -q '^  "B"$' "$tmp/out"; then fail "a test that passed listed as unfinished"; fi

printf 'Compiling Foo.swift\nLinking Ozen\n' > "$tmp/log"
run
grep -q "the build did not reach the tests" "$tmp/out" || fail "missing banner not reported"
if grep -qi "runner" "$tmp/out"; then fail "runner blamed with no evidence"; fi

printf '◇ Test "a" started.\n✔ Test "a" passed after 1 seconds.\n' > "$tmp/log"
run
grep -q "Every test that started also finished" "$tmp/out" || fail "clean log not clean"
echo "unfinished-tests: all checks pass"
