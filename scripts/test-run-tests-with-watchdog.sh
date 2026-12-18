#!/usr/bin/env bash
set -u
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
trap 'rm -r -f "$tmp"' EXIT
fail() { echo "FAIL: $1" >&2; echo "--- output:" >&2; cat "$tmp/out" >&2; echo "--- raw log:" >&2; cat "$tmp/raw.log" >&2; exit 1; }

cat > "$tmp/simctl" <<'S'
#!/bin/bash
echo "$*" >> "$WATCHDOG_TEST_DIR/simctl.calls"
S
cat > "$tmp/fake" <<'F'
#!/bin/bash
d=$WATCHDOG_TEST_DIR
echo "$$" >> "$d/runs"
n=$(wc -l < "$d/runs" | tr -d ' ')
case "$1" in
  pass)
    echo '◇ Test "fine" started.'
    echo '✔ Test "fine" passed after 0.1 seconds.'
    echo "Executed 1 test, with 0 failures"
    ;;
  fail)
    echo '◇ Test "broken" started.'
    echo '✘ Test "broken" failed after 0.1 seconds.'
    exit 65
    ;;
  stall-once)
    echo '◇ Test "frozen" started.'
    if [ "$n" -eq 1 ]; then
      sleep 300 &
      echo "$!" > "$d/child.pid"
      wait
    fi
    echo '✔ Test "frozen" passed after 0.1 seconds.'
    echo "Executed 1 test, with 0 failures"
    ;;
  stall-same)
    echo '◇ Test "always frozen" started.'
    sleep 300
    ;;
  stall-other)
    echo "◇ Test \"frozen number $n\" started."
    sleep 300
    ;;
esac
F
chmod +x "$tmp/simctl" "$tmp/fake"

run() {
  : > "$tmp/runs"; : > "$tmp/simctl.calls"; : > "$tmp/raw.log"; rm -f "$tmp/child.pid"
  WATCHDOG_TEST_DIR="$tmp" WATCHDOG_LOG="$tmp/raw.log" WATCHDOG_SILENCE_SECONDS=2 \
    WATCHDOG_POLL_SECONDS=1 WATCHDOG_UDID=FAKE-UDID WATCHDOG_SIMCTL="$tmp/simctl" \
    WATCHDOG_PRETTY=cat bash "$here/run-tests-with-watchdog.sh" "$tmp/fake" "$1" > "$tmp/out" 2>&1
  code=$?
  runs=$(wc -l < "$tmp/runs" | tr -d ' ')
}

run pass
[ "$code" -eq 0 ] || fail "passing run exited $code"
[ "$runs" -eq 1 ] || fail "passing run started $runs times"
[ ! -s "$tmp/simctl.calls" ] || fail "passing run touched the simulator"
grep -q "attempt 1 of 2" "$tmp/raw.log" || fail "attempt mark missing from the raw log"
grep -q "Executed 1 test" "$tmp/raw.log" || fail "test output missing from the raw log"

run fail
[ "$code" -eq 65 ] || fail "real failure exited $code, not 65"
[ "$runs" -eq 1 ] || fail "real failure was retried ($runs runs)"
[ ! -s "$tmp/simctl.calls" ] || fail "real failure touched the simulator"
grep -q "✘ Test" "$tmp/raw.log" || fail "failure line missing from the raw log"

run stall-once
[ "$code" -eq 0 ] || fail "stalled-then-passing run exited $code"
[ "$runs" -eq 2 ] || fail "stalled run started $runs times, not 2"
grep -q '^  "frozen"$' "$tmp/out" || fail "unfinished test not named"
grep -q "^shutdown FAKE-UDID$" "$tmp/simctl.calls" || fail "simulator not shut down"
grep -q "^boot FAKE-UDID$" "$tmp/simctl.calls" || fail "simulator not booted again"
grep -q "attempt 2 of 2" "$tmp/raw.log" || fail "second attempt not marked in the raw log"
grep -q "attempt 1 stalled" "$tmp/raw.log" || fail "stall not marked in the raw log"
if kill -0 "$(cat "$tmp/child.pid")" 2>/dev/null; then fail "the frozen run's child process was left running"; fi

run stall-same
[ "$code" -ne 0 ] || fail "a test frozen twice passed"
[ "$runs" -eq 2 ] || fail "frozen-twice run started $runs times, not 2"
grep -q 'Unfinished in both attempts: "always frozen"' "$tmp/out" || fail "real hang not named"

run stall-other
[ "$code" -ne 0 ] || fail "two stalls passed"
[ "$runs" -eq 2 ] || fail "two stalls started $runs times, not 2"
grep -q "stalled in all 2 attempts" "$tmp/out" || fail "giving up not reported"
if grep -q "Unfinished in both attempts" "$tmp/out"; then fail "different tests called a real hang"; fi

echo "watchdog tests passed"
