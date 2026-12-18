#!/usr/bin/env bash
set -u
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
trap 'rm -r -f "$tmp"' EXIT
fail() { echo "FAIL: $1" >&2; echo "--- output:" >&2; cat "$tmp/out" >&2; echo "--- raw log:" >&2; cat "$tmp/raw.log" >&2; exit 1; }

cat > "$tmp/simctl" <<'S'
#!/bin/bash
d=$WATCHDOG_TEST_DIR
echo "$*" >> "$d/simctl.calls"
[ "${FAKE_HANG:-}" = "$1" ] && sleep 300
case "$1" in
  create) echo "NEW-UDID" ;;
esac
S
cat > "$tmp/fake" <<'F'
#!/bin/bash
d=$WATCHDOG_TEST_DIR
echo "$$" >> "$d/runs"
echo "$2" >> "$d/udids"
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
  orphan)
    echo '◇ Test "orphaned" started.'
    sleep 300 &
    echo "$!" > "$d/child.pid"
    wait
    ;;
  late-fail)
    sleep 1
    echo '◇ Test "late failure" started.'
    sleep 8
    exit 65
    ;;
  slow)
    echo '◇ Test "slow" started.'
    sleep 8
    echo "Executed 1 test, with 0 failures"
    ;;
  pass-hang|pass-exit|issue-hang|fail-hang|partial-hang)
    echo "Test Suite 'Selected tests' started at 2026-12-18 10:01:28.344."
    echo "Test Suite 'Selected tests' passed at 2026-12-18 10:01:28.347."
    echo "	 Executed 0 tests, with 0 failures (0 unexpected) in 0.000 (0.003) seconds"
    echo '◇ Test run started.'
    echo '✔ Test "fine" passed after 0.1 seconds.'
    case "$1" in
      issue-hang) echo '✘ Test "broken" recorded an issue at Broken.swift:1:2: boom' ;;
      fail-hang) echo '✘ Test "broken" recorded an issue at Broken.swift:1:2: boom'
                 echo '✘ Test run with 5 tests in 2 suites failed after 0.2 seconds with 1 issue.' ;;
      partial-hang) echo "Test Suite 'Second.xctest' started at 2026-12-18 10:01:29.000." ;;
    esac
    case "$1" in
      fail-hang) ;;
      *) echo '✔ Test run with 5 tests in 2 suites passed after 0.2 seconds.' ;;
    esac
    if [ "$1" = pass-exit ]; then sleep 1; exit 0; fi
    sleep 300 &
    echo "$!" > "$d/child.pid"
    wait
    ;;
  chatty)
    echo '◇ Test "long" started.'
    for i in $(seq 1 60); do echo "line $i"; sleep 1; done
    ;;
esac
F
chmod +x "$tmp/simctl" "$tmp/fake"

run() {
  local mode=$1
  shift
  : > "$tmp/runs"; : > "$tmp/udids"; : > "$tmp/simctl.calls"; : > "$tmp/raw.log"; rm -f "$tmp/child.pid"
  began=$SECONDS
  env WATCHDOG_TEST_DIR="$tmp" WATCHDOG_LOG="$tmp/raw.log" WATCHDOG_SILENCE_SECONDS=2 \
    WATCHDOG_POLL_SECONDS=1 WATCHDOG_UDID=FAKE-UDID WATCHDOG_SIMCTL="$tmp/simctl" \
    WATCHDOG_DEVICE_TYPE=FAKE-TYPE WATCHDOG_RUNTIME=FAKE-RUNTIME WATCHDOG_CREATE_SECONDS=3 \
    WATCHDOG_BOOT_SECONDS=3 WATCHDOG_SHUTDOWN_SECONDS=3 WATCHDOG_PRETTY=cat "$@" \
    bash "$here/run-tests-with-watchdog.sh" "$tmp/fake" "$mode" id=@UDID@ > "$tmp/out" 2>&1
  code=$?
  took=$((SECONDS - began))
  runs=$(wc -l < "$tmp/runs" | tr -d ' ')
}

run pass
[ "$code" -eq 0 ] || fail "passing run exited $code"
[ "$runs" -eq 1 ] || fail "passing run started $runs times"
[ ! -s "$tmp/simctl.calls" ] || fail "passing run touched the simulator"
grep -q "attempt 1 of 2" "$tmp/raw.log" || fail "attempt mark missing from the raw log"
grep -q "Executed 1 test" "$tmp/raw.log" || fail "test output missing from the raw log"
[ "$(head -n 1 "$tmp/udids")" = "id=FAKE-UDID" ] || fail "first run did not get the first simulator id"

run fail
[ "$code" -eq 65 ] || fail "real failure exited $code, not 65"
[ "$runs" -eq 1 ] || fail "real failure was retried ($runs runs)"
[ ! -s "$tmp/simctl.calls" ] || fail "real failure touched the simulator"
grep -q "✘ Test" "$tmp/raw.log" || fail "failure line missing from the raw log"

run stall-once
[ "$code" -eq 0 ] || fail "stalled-then-passing run exited $code"
[ "$runs" -eq 2 ] || fail "stalled run started $runs times, not 2"
grep -q '^  "frozen"$' "$tmp/out" || fail "unfinished test not named"
grep -q "^shutdown FAKE-UDID$" "$tmp/simctl.calls" || fail "old simulator not shut down"
grep -q "^create Ozen retry 1 FAKE-TYPE FAKE-RUNTIME$" "$tmp/simctl.calls" || fail "fresh simulator not created from the same type and runtime"
grep -q "^bootstatus NEW-UDID -b$" "$tmp/simctl.calls" || fail "fresh simulator not started"
[ "$(sed -n 1p "$tmp/udids")" = "id=FAKE-UDID" ] || fail "first run did not use the first simulator"
[ "$(sed -n 2p "$tmp/udids")" = "id=NEW-UDID" ] || fail "second run did not use the fresh simulator id: $(sed -n 2p "$tmp/udids")"
grep -q "attempt 2 of 2 on NEW-UDID" "$tmp/raw.log" || fail "second attempt not marked in the raw log"
grep -q "attempt 1 stalled" "$tmp/raw.log" || fail "stall not marked in the raw log"
grep -q "\[recovery\] creating a fresh simulator (limit 3s)" "$tmp/raw.log" || fail "recovery start not logged"
grep -q "\[recovery\] starting simulator NEW-UDID: exit 0" "$tmp/raw.log" || fail "recovery end not logged"
grep -q "processes are gone" "$tmp/raw.log" || fail "the stopped run's processes not checked"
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

run stall-once FAKE_HANG=create
[ "$code" -ne 0 ] || fail "a run passed although the simulator could not be created"
[ "$runs" -eq 1 ] || fail "run started again with no fresh simulator ($runs runs)"
[ "$took" -le 12 ] || fail "creating a simulator that hangs was waited for $took s, limit 3"
grep -q "could not create a fresh simulator within 3s" "$tmp/out" || fail "hung create not reported"
grep -q "\[recovery\] creating a fresh simulator: no answer after 3s" "$tmp/raw.log" || fail "hung create not in the raw log"

run stall-once FAKE_HANG=bootstatus
[ "$code" -ne 0 ] || fail "a run passed although the fresh simulator did not start"
[ "$runs" -eq 1 ] || fail "run started again on a simulator that did not start ($runs runs)"
[ "$took" -le 14 ] || fail "starting a simulator that hangs was waited for $took s, limit 3"
grep -q "the fresh simulator NEW-UDID did not start within 3s" "$tmp/out" || fail "hung start not reported"

run stall-once FAKE_HANG=shutdown WATCHDOG_SHUTDOWN_SECONDS=100
[ "$code" -eq 0 ] || fail "a hung shutdown of the old simulator stopped the retry (exit $code)"
[ "$runs" -eq 2 ] || fail "retry did not run with a hung shutdown ($runs runs)"
[ "$took" -le 14 ] || fail "the old simulator's shutdown was waited for ($took s)"

run stall-once WATCHDOG_TOTAL_SECONDS=100 WATCHDOG_MIN_ATTEMPT_SECONDS=200
[ "$code" -ne 0 ] || fail "a run passed with no time left for attempt 2"
[ "$runs" -eq 1 ] || fail "attempt 2 started with no time left ($runs runs)"
grep -q "less than the 200s a run needs" "$tmp/out" || fail "no-time-left not reported"
[ ! -s "$tmp/simctl.calls" ] || fail "simulator touched with no time left for the run"

run orphan WATCHDOG_PRETTY="head -n 1"
[ "$code" -ne 0 ] || fail "a run whose formatter quit early passed"
if kill -0 "$(cat "$tmp/child.pid")" 2>/dev/null; then fail "the test process was left running after the formatter quit early"; fi

run late-fail WATCHDOG_POLL_SECONDS=6 WATCHDOG_SILENCE_SECONDS=6
[ "$code" -eq 65 ] || fail "a failure that came just before the silence limit exited $code, not 65"
[ "$runs" -eq 1 ] || fail "a failure that came just before the silence limit was retried ($runs runs)"
[ ! -s "$tmp/simctl.calls" ] || fail "a failure that came just before the silence limit touched the simulator"
if grep -q "stalled" "$tmp/raw.log"; then fail "a command that had already finished was called stalled"; fi

run chatty WATCHDOG_TOTAL_SECONDS=5
[ "$code" -ne 0 ] || fail "a run past its time budget passed"
[ "$runs" -eq 1 ] || fail "run past its budget was started again ($runs runs)"
[ "$took" -le 20 ] || fail "run past its budget lived $took s"
grep -q "time budget of 5s ran out in attempt 1" "$tmp/out" || fail "budget end not reported"
grep -q "attempt 1 cut off" "$tmp/raw.log" || fail "budget end not in the raw log"

run pass-hang WATCHDOG_GRACE_SECONDS=3
[ "$code" -eq 0 ] || fail "a run that passed all its tests and then hung exited $code, not 0"
[ "$runs" -eq 1 ] || fail "a run that passed and then hung was started $runs times"
[ "$took" -le 12 ] || fail "a run that passed and then hung lived $took s, grace 3"
grep -q "===== all tests passed; xcodebuild did not exit within 3s after, stopped it =====" "$tmp/raw.log" || fail "passed-then-hung not marked in the raw log"
grep -q "Test run with 5 tests" "$tmp/raw.log" || fail "summary missing from the raw log"
if grep -q "stalled" "$tmp/raw.log"; then fail "a run that had passed was called stalled"; fi
[ ! -s "$tmp/simctl.calls" ] || fail "a run that had passed touched the simulator"
sleep 1
if kill -0 "$(cat "$tmp/child.pid")" 2>/dev/null; then fail "the hung run's child process was left running"; fi

run pass-hang WATCHDOG_GRACE_SECONDS=4 WATCHDOG_TOTAL_SECONDS=2
[ "$code" -eq 0 ] || fail "the time budget ended a run that had already passed (exit $code)"
if grep -q "cut off" "$tmp/raw.log"; then fail "a run that had passed was called cut off"; fi

run pass-exit WATCHDOG_GRACE_SECONDS=10
[ "$code" -eq 0 ] || fail "a run that passed and exited by itself exited $code"
if grep -q "did not exit within" "$tmp/raw.log"; then fail "a run that exited by itself was said to be stopped"; fi

run fail-hang WATCHDOG_GRACE_SECONDS=3
[ "$code" -eq 65 ] || fail "a run that failed and then hung exited $code, not 65"
[ "$runs" -eq 1 ] || fail "a run that failed and then hung was started $runs times"
grep -q "did not exit within 3s after, stopped it" "$tmp/raw.log" || fail "failed-then-hung not marked in the raw log"
if grep -q "all tests passed" "$tmp/raw.log"; then fail "a failed run was called passed"; fi

run issue-hang WATCHDOG_GRACE_SECONDS=3
[ "$code" -ne 0 ] || fail "a run with a recorded issue and a passed summary was accepted"
if grep -q "all tests passed" "$tmp/raw.log"; then fail "a run with a recorded issue was called passed"; fi

run partial-hang WATCHDOG_GRACE_SECONDS=3
[ "$code" -ne 0 ] || fail "a run whose last test bundle had not finished was accepted"
if grep -q "all tests passed" "$tmp/raw.log"; then fail "a run with an unfinished bundle was called passed"; fi
grep -q "attempt 1 stalled" "$tmp/raw.log" || fail "the unfinished bundle's hang was not treated as a stall"

: > "$tmp/runs"; : > "$tmp/udids"; : > "$tmp/raw.log"; rm -f "$tmp/child.pid"
env WATCHDOG_TEST_DIR="$tmp" WATCHDOG_LOG="$tmp/raw.log" WATCHDOG_POLL_SECONDS=1 WATCHDOG_SILENCE_SECONDS=60 \
  WATCHDOG_PRETTY=cat bash "$here/run-tests-with-watchdog.sh" "$tmp/fake" orphan > "$tmp/out" 2>&1 &
watchdog=$!
for _ in $(seq 1 50); do [ -s "$tmp/child.pid" ] && break; sleep 0.2; done
[ -s "$tmp/child.pid" ] || fail "the orphan test run never started"
kill -TERM "$watchdog"
wait "$watchdog"
sleep 1
if kill -0 "$(cat "$tmp/child.pid")" 2>/dev/null; then fail "the test process was left running after the watchdog was told to stop"; fi

: > "$tmp/runs"; : > "$tmp/udids"; : > "$tmp/raw.log"
WATCHDOG_TEST_DIR="$tmp" WATCHDOG_LOG="$tmp/raw.log" WATCHDOG_POLL_SECONDS=1 WATCHDOG_PAUSE_SECONDS=2 \
  WATCHDOG_SILENCE_SECONDS=60 WATCHDOG_PRETTY=cat bash "$here/run-tests-with-watchdog.sh" "$tmp/fake" slow > "$tmp/out" 2>&1 &
watchdog=$!
sleep 2
kill -STOP "$watchdog"
sleep 5
kill -CONT "$watchdog"
wait "$watchdog" || fail "a run the runner paused under failed"
grep -q "the runner paused: a 1s wait took" "$tmp/raw.log" || fail "the runner's pause not noted in the raw log"

echo "watchdog tests passed"
