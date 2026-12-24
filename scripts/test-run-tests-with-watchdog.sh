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
[ "$1" = spawn ] && [ "${3:-}" = log ] && exec "$d/bin/log" "${@:4}"
if [ "${FAKE_HANG:-}" = "$1" ]; then
  date +%s > "$d/$1.began"
  for i in $(seq 1 300); do echo tick >> "$d/$1.ticks"; sleep 1; done
fi
case "$1" in
  create) echo "NEW-UDID" ;;
esac
S
cat > "$tmp/fake" <<'F'
#!/bin/bash
d=$WATCHDOG_TEST_DIR
echo "$$" >> "$d/runs"
echo "$2" >> "$d/udids"
echo "$PPID" > "$d/producer"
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
  stall-busy)
    echo '◇ Test "alpha" started.'
    if [ "$n" -eq 1 ]; then
      for i in $(seq 1 600); do [ -s "$d/capture.calls" ] && break; sleep 0.1; done
      [ -s "$d/capture.calls" ] && touch "$d/busy.during"
      echo '✔ Test "alpha" passed after 4 seconds.'
      echo '◇ Test "beta" started.'
      sleep 300 &
      echo "$!" > "$d/child.pid"
      wait
    fi
    echo '✔ Test "alpha" passed after 0.1 seconds.'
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
  stall-ends-on-stop)
    echo "◇ Test \"stopped number $n\" started."
    exec perl -e '$SIG{TERM} = "DEFAULT"; exec @ARGV or die' sleep 300
    ;;
  fail-then-stall|issue-then-stall|xctest-fail-then-stall|crash-then-stall|known-then-stall)
    if [ "$n" -eq 1 ]; then
      case "$1" in
        fail-then-stall)
          echo '◇ Test "broken" started.'
          echo '✘ Test "broken" recorded an issue at Broken.swift:1:2: boom'
          echo '✘ Test "broken" failed after 0.1 seconds with 1 issue.' ;;
        issue-then-stall)
          echo '◇ Test "half broken" started.'
          echo '✘ Test "half broken" recorded an issue with 1 argument size → 5 at Broken.swift:1:2: boom' ;;
        xctest-fail-then-stall)
          echo "Test Case '-[OzenUITests.WalkUITests testOne]' started."
          echo "Test Case '-[OzenUITests.WalkUITests testOne]' failed (3.1 seconds)." ;;
        crash-then-stall)
          echo '◇ Test "crasher" started.'
          echo 'Restarting after unexpected exit, crash, or test timeout; summary will include totals from previous launches.' ;;
        known-then-stall)
          echo '◇ Test "expected" started.'
          echo '━ Test "expected" recorded a known issue at Expected.swift:1:2: Issue recorded'
          echo '━ Test "expected" passed after 0.1 seconds with 1 known issue.'
          echo '━ Suite "Expected" passed after 0.1 seconds with 1 known issue.'
          # Swift 6.1 marks the same three lines with the sign of a failure.
          echo '✘ Test "expected too" recorded a known issue at Expected.swift:1:2: Issue recorded'
          echo '✘ Test "expected too" passed after 0.1 seconds with 1 known issue.'
          echo '✘ Suite "Expected" passed after 0.1 seconds with 1 known issue.' ;;
      esac
      echo '◇ Test "frozen" started.'
      sleep 300
    fi
    echo '✔ Test "frozen" passed after 0.1 seconds.'
    echo "Executed 1 test, with 0 failures"
    ;;
  orphan)
    echo '◇ Test "orphaned" started.'
    sleep 300 &
    echo "$!" > "$d/child.pid"
    wait
    ;;
  late-fail)
    for i in $(seq 1 600); do [ "$(cat "$d/polls")" -ge 1 ] 2>/dev/null && break; sleep 0.1; done
    echo '◇ Test "late failure" started.'
    for i in $(seq 1 600); do [ "$(cat "$d/polls")" -ge 2 ] 2>/dev/null && break; sleep 0.1; done
    exit 65
    ;;
  slow-start)
    echo "Resolve Package Graph"
    sleep 6
    echo '◇ Test run started.'
    echo '✔ Test run with 1 test passed after 0.1 seconds.'
    ;;
  slow)
    echo '◇ Test "slow" started.'
    for i in $(seq 1 600); do [ "$(cat "$d/polls")" -ge 2 ] 2>/dev/null && break; sleep 0.1; done
    echo "Executed 1 test, with 0 failures"
    ;;
  xctest-hang|xctest-fail-hang|xctest-open-hang|xctest-empty-hang)
    echo "Test Suite 'Selected tests' started at 2026-12-19 10:01:28.344."
    echo "Test Suite 'OzenUITests.xctest' started at 2026-12-19 10:01:28.345."
    [ "$1" = xctest-empty-hang ] || echo "Test Case '-[OzenUITests.WalkUITests testOne]' started."
    case "$1" in
      xctest-empty-hang) ;;
      xctest-fail-hang) echo "Test Case '-[OzenUITests.WalkUITests testOne]' failed (3.1 seconds)." ;;
      *) echo "Test Case '-[OzenUITests.WalkUITests testOne]' passed (3.1 seconds)." ;;
    esac
    if [ "$1" != xctest-open-hang ]; then
      echo "Test Suite 'OzenUITests.xctest' passed at 2026-12-19 10:01:40.000."
      echo "Test Suite 'Selected tests' passed at 2026-12-19 10:01:40.001."
    fi
    sleep 300 &
    echo "$!" > "$d/child.pid"
    wait
    ;;
  pass-hang|known-hang|known-failure|known-61-hang|known-61-failure|pass-exit|issue-hang|fail-hang|partial-hang|crash-hang|fatal-hang|terminated-hang)
    echo "Test Suite 'Selected tests' started at 2026-12-18 10:01:28.344."
    echo "Test Suite 'Selected tests' passed at 2026-12-18 10:01:28.347."
    echo "	 Executed 0 tests, with 0 failures (0 unexpected) in 0.000 (0.003) seconds"
    echo '◇ Test run started.'
    echo '✔ Test "fine" passed after 0.1 seconds.'
    date +%s > "$d/summary.began"
    case "$1" in
      issue-hang|known-failure) echo '✘ Test "broken" recorded an issue at Broken.swift:1:2: boom' ;;
      fail-hang) echo '✘ Test "broken" recorded an issue at Broken.swift:1:2: boom'
                 echo '✘ Test run with 5 tests in 2 suites failed after 0.2 seconds with 1 issue.' ;;
      crash-hang) echo '◇ Test "crasher" started.'
                  echo 'Restarting after unexpected exit, crash, or test timeout; summary will include totals from previous launches.' ;;
      fatal-hang) echo 'OzenKit/CaptionLine.swift:41: Fatal error: Index out of range' ;;
      terminated-hang) echo "2026-12-18 10:01:28.500 Ozen[1:2] *** Terminating app due to uncaught exception 'NSRangeException'" ;;
      partial-hang) echo "Test Suite 'Second.xctest' started at 2026-12-18 10:01:29.000." ;;
      known-61-hang|known-61-failure)
        echo '✘ Test "expected" recorded a known issue at Expected.swift:1:2: Issue recorded'
        echo '✘ Test "expected" passed after 0.1 seconds with 1 known issue.'
        echo '✘ Suite "Expected" passed after 0.1 seconds with 1 known issue.' ;;
    esac
    case "$1" in
      fail-hang) ;;
      known-hang|known-failure) echo '━ Test run with 3484 tests in 455 suites passed after 272.504 seconds with 2 known issues.' ;;
      known-61-hang) echo '✘ Test run with 3484 tests in 455 suites passed after 272.504 seconds with 1 known issue.' ;;
      known-61-failure) echo '✘ Test run with 3484 tests in 455 suites failed after 272.504 seconds with 2 issues (including 1 known issue).' ;;
      *) echo '✔ Test run with 5 tests in 2 suites passed after 0.2 seconds.' ;;
    esac
    if [ "$1" = pass-exit ]; then
      for i in $(seq 1 600); do [ "$(cat "$d/polls")" -ge 2 ] 2>/dev/null && break; sleep 0.1; done
      exit 0
    fi
    sleep 300 &
    echo "$!" > "$d/child.pid"
    wait
    ;;
  chatty)
    sleep "${FAKE_FIRST:-0}"
    echo '◇ Test "long" started.'
    for i in $(seq 1 60); do echo "line $i"; sleep "${FAKE_GAP:-1}"; done
    ;;
esac
F
cat > "$tmp/prepare" <<'P'
#!/bin/bash
d=$WATCHDOG_TEST_DIR
echo "prepare $1" >> "$d/simctl.calls"
[ "${FAKE_PREPARE:-}" = hang ] && { date +%s > "$d/prepare.began"; sleep 300; }
[ "${FAKE_PREPARE:-}" = fail ] && { echo "keyboard access stayed off" >&2; exit 1; }
exit 0
P
chmod +x "$tmp/simctl" "$tmp/fake" "$tmp/prepare"

mkdir "$tmp/bin"
for tool in sample top vm_stat memory_pressure log pgrep; do
  cat > "$tmp/bin/$tool" <<'T'
#!/bin/bash
d=$WATCHDOG_TEST_DIR
t=$(basename "$0")
if [ "$t" = pgrep ]; then
  echo "pgrep $*" >> "$d/pgrep.calls"
  [ -n "${FAKE_HANG_PGREP:-}" ] && sleep 300
  [ -n "${FAKE_NOPID:-}" ] || head -n 1 "$d/runs"
  exit 0
fi
alive=dead
kill -0 "$(head -n 1 "$d/runs")" 2>/dev/null && alive=alive
echo "$t${*:+ $*} test-run:$alive" >> "$d/capture.calls"
[ -s "$d/capture.began" ] || date +%s > "$d/capture.began"
if [ -n "${FAKE_HOLD_UNTIL:-}" ]; then
  for i in $(seq 1 600); do grep -qF -- "$FAKE_HOLD_UNTIL" "$WATCHDOG_LOG" && break; sleep 0.1; done
fi
[ "${FAKE_HANG_TOOL:-}" = "$t" ] && sleep 300
[ "${FAKE_HANG_TOOL:-}" = all ] && sleep 300
[ -n "${FAKE_SLOW:-}" ] && sleep "$FAKE_SLOW"
if [ "$t" = log ]; then
  for i in $(seq 1 300); do echo "log line $i"; done
else
  echo "output of $t"
fi
T
  chmod +x "$tmp/bin/$tool"
done
export PATH="$tmp/bin:$PATH"
export WATCHDOG_CAPTURE_SIMCTL="$tmp/simctl"
for tool in sample top vm_stat memory_pressure log pgrep; do
  [ "$(command -v "$tool")" = "$tmp/bin/$tool" ] || { echo "FAIL: the real $tool would run in these tests, not the stub" >&2; exit 1; }
done

# Cases that pass "$synced" send the watchdog's poll sleep (sleep $WATCHDOG_POLL_SECONDS) through this
# stand-in: it counts the polls, holds a poll until SYNC_LINE is in the raw log, makes poll FAKE_PAUSE_AT
# a 7s pause, and holds poll SYNC_END_AT until the test command has ended. So the order of events in
# those cases is fixed, however slow the machine is.
real_sleep=$(command -v sleep)
mkdir "$tmp/syncbin"
cat > "$tmp/syncbin/sleep" <<N
#!/bin/bash
[ "\$1" = "\${WATCHDOG_POLL_SECONDS:-}" ] || exec "$real_sleep" "\$@"
n=\$((\$(cat "$tmp/polls") + 1))
echo "\$n" > "$tmp/polls.new"
mv "$tmp/polls.new" "$tmp/polls"
if [ -n "\${SYNC_LINE:-}" ]; then
  for i in \$(seq 1 600); do grep -qF -- "\$SYNC_LINE" "\$WATCHDOG_LOG" && break; "$real_sleep" 0.1; done
fi
s=\$1
[ "\$n" -eq "\${FAKE_PAUSE_AT:-0}" ] && s=7
"$real_sleep" "\$s"
if [ "\$n" -eq "\${SYNC_END_AT:-0}" ]; then
  p=\$(cat "$tmp/producer")
  for i in \$(seq 1 600); do case "\$(ps -o stat= -p "\$p")" in ""|Z*) break ;; esac; "$real_sleep" 0.1; done
fi
exit 0
N
chmod +x "$tmp/syncbin/sleep"
synced="PATH=$tmp/syncbin:$PATH"

# The watchdog starts the old simulator's shutdown in the background and does not wait for it, so a
# check on that shutdown gives it up to 10s to show up.
eventually() {
  for _ in $(seq 1 100); do "$@" && return 0; sleep 0.1; done
  return 1
}

before() {
  local a b
  a=$(grep -n -m 1 -F -- "$1" "$tmp/raw.log" | cut -d: -f1)
  b=$(grep -n -m 1 -F -- "$2" "$tmp/raw.log" | cut -d: -f1)
  [ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ]
}

# The startup allowance is 60s unless a case sets it, so a fake test that is slow to print its first
# line on a busy machine is never taken for a stall.
run() {
  local mode=$1
  shift
  : > "$tmp/runs"; : > "$tmp/udids"; : > "$tmp/simctl.calls"; : > "$tmp/raw.log"; : > "$tmp/capture.calls"; : > "$tmp/pgrep.calls"; rm -f "$tmp/child.pid" "$tmp"/*.ticks
  echo 0 > "$tmp/polls"; rm -f "$tmp/producer" "$tmp/busy.during" "$tmp"/*.began
  began=$SECONDS
  env WATCHDOG_TEST_DIR="$tmp" WATCHDOG_LOG="$tmp/raw.log" WATCHDOG_SILENCE_SECONDS=2 WATCHDOG_STARTUP_SILENCE_SECONDS=60 \
    WATCHDOG_POLL_SECONDS=1 WATCHDOG_UDID=FAKE-UDID WATCHDOG_SIMCTL="$tmp/simctl" \
    WATCHDOG_DEVICE_TYPE=FAKE-TYPE WATCHDOG_RUNTIME=FAKE-RUNTIME WATCHDOG_CREATE_SECONDS=3 \
    WATCHDOG_BOOT_SECONDS=3 WATCHDOG_SHUTDOWN_SECONDS=3 WATCHDOG_CAPTURE_SECONDS=0 WATCHDOG_PRETTY=cat "$@" \
    bash "$here/run-tests-with-watchdog.sh" "$tmp/fake" "$mode" id=@UDID@ > "$tmp/out" 2>&1
  code=$?
  ended=$(date +%s)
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
eventually grep -q "^shutdown FAKE-UDID$" "$tmp/simctl.calls" || fail "old simulator not shut down"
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

run stall-once WATCHDOG_PREPARE="$tmp/prepare"
[ "$code" -eq 0 ] || fail "stalled run with a prepare step exited $code"
[ "$runs" -eq 2 ] || fail "stalled run with a prepare step started $runs times, not 2"
[ "$(grep -c '^prepare ' "$tmp/simctl.calls")" -eq 1 ] || fail "the prepare step did not run exactly once"
grep -q "^prepare NEW-UDID$" "$tmp/simctl.calls" || fail "the prepare step did not get the fresh simulator's id"
[ "$(grep -n '^bootstatus NEW-UDID -b$' "$tmp/simctl.calls" | cut -d: -f1)" -lt "$(grep -n '^prepare NEW-UDID$' "$tmp/simctl.calls" | cut -d: -f1)" ] || fail "the prepare step ran before the fresh simulator had started"
grep -q "\[recovery\] preparing simulator NEW-UDID: exit 0" "$tmp/raw.log" || fail "prepare step not in the raw log"
[ "$(sed -n 2p "$tmp/udids")" = "id=NEW-UDID" ] || fail "second run did not use the prepared simulator"

run pass WATCHDOG_PREPARE="$tmp/prepare"
[ "$code" -eq 0 ] || fail "passing run with a prepare step exited $code"
if grep -q '^prepare ' "$tmp/simctl.calls"; then fail "the prepare step ran with no fresh simulator"; fi

run stall-once WATCHDOG_PREPARE="$tmp/prepare" FAKE_PREPARE=fail
[ "$code" -ne 0 ] || fail "a run passed although the fresh simulator could not be prepared"
[ "$runs" -eq 1 ] || fail "run started again on a simulator that could not be prepared ($runs runs)"
grep -q "could not prepare the fresh simulator NEW-UDID" "$tmp/out" || fail "failed prepare not reported"
grep -q "keyboard access stayed off" "$tmp/raw.log" || fail "the prepare step's own message not in the raw log"

run stall-once WATCHDOG_PREPARE="$tmp/prepare" FAKE_PREPARE=hang WATCHDOG_PREPARE_SECONDS=3
[ "$code" -ne 0 ] || fail "a run passed although preparing the fresh simulator hung"
[ "$runs" -eq 1 ] || fail "run started again after a prepare that hung ($runs runs)"
[ -s "$tmp/prepare.began" ] || fail "the prepare step never hung, so the case proves nothing"
waited=$((ended - $(cat "$tmp/prepare.began")))
[ "$waited" -le 16 ] || fail "a prepare step that hangs was waited for $waited s, limit 3"
grep -q "\[recovery\] preparing simulator NEW-UDID: no answer after 3s" "$tmp/raw.log" || fail "hung prepare not in the raw log"

run stall-same
[ "$code" -ne 0 ] || fail "a test frozen twice passed"
[ "$runs" -eq 2 ] || fail "frozen-twice run started $runs times, not 2"
grep -q 'Unfinished in both attempts: "always frozen"' "$tmp/out" || fail "real hang not named"

run stall-other
[ "$code" -ne 0 ] || fail "two stalls passed"
[ "$runs" -eq 2 ] || fail "two stalls started $runs times, not 2"
grep -q "stalled in all 2 attempts" "$tmp/out" || fail "giving up not reported"
if grep -q "Unfinished in both attempts" "$tmp/out"; then fail "different tests called a real hang"; fi

# On a Mac the stop signal reaches the stopped run one process at a time, so the test command can die and
# its exit code can be written before the shell around it is stopped too. Here that shell ignores the stop
# signal, so the exit code always comes after the stop, and the stall must still be called a stall.
trap '' TERM
run stall-ends-on-stop
trap - TERM
[ "$code" -ne 0 ] || fail "two stalls that ended on the stop passed"
[ "$runs" -eq 2 ] || fail "a stall whose exit code came after the stop started $runs times, not 2"
grep -q "attempt 1 stalled" "$tmp/raw.log" || fail "a stall whose exit code came after the stop was not called stalled"
grep -q "stalled in all 2 attempts" "$tmp/out" || fail "giving up after two stalls that ended on the stop not reported"
grep -q "stall capture skipped: it is turned off" "$tmp/raw.log" || fail "a capture turned off was not reported as turned off"

# Only a silent run with no failed test gets its second attempt: the second one passing would hide the failure.
failed_then_stalled() {
  run "$1"
  [ "$code" -eq 65 ] || fail "$1: a failure followed by a stall exited $code, not 65"
  [ "$runs" -eq 1 ] || fail "$1: a failure followed by a stall was run again ($runs runs)"
  [ ! -s "$tmp/simctl.calls" ] || fail "$1: a failure followed by a stall touched the simulator"
  grep -q "attempt 1 stalled" "$tmp/raw.log" || fail "$1: the run never stalled, so the case proves nothing"
  grep -q "not run again: a test had already failed" "$tmp/raw.log" || fail "$1: the reason for not running again is not in the raw log"
  grep -qF -- "  $2" "$tmp/out" || fail "$1: the failed test is not named"
}
failed_then_stalled fail-then-stall '"broken"'
failed_then_stalled issue-then-stall '"half broken"'
failed_then_stalled xctest-fail-then-stall "'-[OzenUITests.WalkUITests testOne]'"
failed_then_stalled crash-then-stall 'the test app crashed or ran out of time'
grep -q '^  "crasher"$' "$tmp/out" || fail "the test that was running at the crash is not named"

run known-then-stall
[ "$code" -eq 0 ] || fail "a stall after a known issue was called a failure (exit $code)"
[ "$runs" -eq 2 ] || fail "a stall after a known issue started $runs times, not 2"

run stall-once FAKE_HANG=create
[ "$code" -ne 0 ] || fail "a run passed although the simulator could not be created"
[ "$runs" -eq 1 ] || fail "run started again with no fresh simulator ($runs runs)"
[ -s "$tmp/create.began" ] || fail "creating the simulator never hung, so the case proves nothing"
waited=$((ended - $(cat "$tmp/create.began")))
[ "$waited" -le 12 ] || fail "creating a simulator that hangs was waited for $waited s, limit 3"
grep -q "could not create a fresh simulator within 3s" "$tmp/out" || fail "hung create not reported"
grep -q "\[recovery\] creating a fresh simulator: no answer after 3s" "$tmp/raw.log" || fail "hung create not in the raw log"

run stall-once FAKE_HANG=bootstatus
[ "$code" -ne 0 ] || fail "a run passed although the fresh simulator did not start"
[ "$runs" -eq 1 ] || fail "run started again on a simulator that did not start ($runs runs)"
[ -s "$tmp/bootstatus.began" ] || fail "starting the simulator never hung, so the case proves nothing"
waited=$((ended - $(cat "$tmp/bootstatus.began")))
[ "$waited" -le 14 ] || fail "starting a simulator that hangs was waited for $waited s, limit 3"
grep -q "the fresh simulator NEW-UDID did not start within 3s" "$tmp/out" || fail "hung start not reported"

run stall-once FAKE_HANG=shutdown WATCHDOG_SHUTDOWN_SECONDS=100
[ "$code" -eq 0 ] || fail "a hung shutdown of the old simulator stopped the retry (exit $code)"
[ "$runs" -eq 2 ] || fail "retry did not run with a hung shutdown ($runs runs)"
eventually test -s "$tmp/shutdown.began" || fail "the old simulator's shutdown never hung, so the case proves nothing"
waited=$((ended - $(cat "$tmp/shutdown.began")))
[ "$waited" -le 14 ] || fail "the old simulator's shutdown was waited for ($waited s)"

run stall-once WATCHDOG_DEVICE_TYPE=
[ "$code" -ne 0 ] || fail "a run passed with no device type to make a fresh simulator from"
[ "$runs" -eq 1 ] || fail "run started again with no fresh simulator ($runs runs)"
grep -q "no device type or runtime" "$tmp/out" || fail "missing device type not reported"
eventually grep -q "^shutdown FAKE-UDID$" "$tmp/simctl.calls" || fail "the old simulator was never shut down when the watchdog ended right after starting the shutdown"

run stall-once WATCHDOG_TOTAL_SECONDS=100 WATCHDOG_MIN_ATTEMPT_SECONDS=200
[ "$code" -ne 0 ] || fail "a run passed with no time left for attempt 2"
[ "$runs" -eq 1 ] || fail "attempt 2 started with no time left ($runs runs)"
grep -q "less than the 200s a run needs" "$tmp/out" || fail "no-time-left not reported"
[ ! -s "$tmp/simctl.calls" ] || fail "simulator touched with no time left for the run"

run orphan WATCHDOG_PRETTY="head -n 1"
[ "$code" -ne 0 ] || fail "a run whose formatter quit early passed"
if kill -0 "$(cat "$tmp/child.pid")" 2>/dev/null; then fail "the test process was left running after the formatter quit early"; fi

run late-fail "$synced" WATCHDOG_POLL_SECONDS=8 WATCHDOG_SILENCE_SECONDS=8 SYNC_LINE='◇ Test "late failure" started.' SYNC_END_AT=2
[ "$(cat "$tmp/polls")" -eq 2 ] || fail "the failure did not end the run on the check where the silence limit was reached ($(cat "$tmp/polls") checks)"
[ "$code" -eq 65 ] || fail "a failure that came just before the silence limit exited $code, not 65"
[ "$runs" -eq 1 ] || fail "a failure that came just before the silence limit was retried ($runs runs)"
[ ! -s "$tmp/simctl.calls" ] || fail "a failure that came just before the silence limit touched the simulator"
if grep -q "stalled" "$tmp/raw.log"; then fail "a command that had already finished was called stalled"; fi
if grep -q "the stopped test run's processes" "$tmp/raw.log"; then fail "a command that had already finished was stopped as if it had stalled"; fi

run slow-start WATCHDOG_STARTUP_SILENCE_SECONDS=30 WATCHDOG_ATTEMPTS=1
[ "$code" -eq 0 ] || fail "a slow simulator launch was stopped before the tests started"

run stall-same WATCHDOG_STARTUP_SILENCE_SECONDS=20 WATCHDOG_ATTEMPTS=1
[ "$code" -ne 0 ] || fail "a test stuck after launch passed"
grep -q "attempt 1 stalled: no output for 2s" "$tmp/raw.log" || fail "the startup allowance leaked into a running test"

run chatty WATCHDOG_TOTAL_SECONDS=5 WATCHDOG_SILENCE_SECONDS=60
[ "$code" -ne 0 ] || fail "a run past its time budget passed"
[ "$runs" -eq 1 ] || fail "run past its budget was started again ($runs runs)"
[ "$took" -le 20 ] || fail "run past its budget lived $took s"
grep -q "time budget of 5s ran out in attempt 1" "$tmp/out" || fail "budget end not reported"
grep -q "attempt 1 cut off" "$tmp/raw.log" || fail "budget end not in the raw log"

run pass-hang "$synced" SYNC_LINE='✔ Test run with 5 tests' WATCHDOG_GRACE_SECONDS=3
[ "$code" -eq 0 ] || fail "a run that passed all its tests and then hung exited $code, not 0"
[ "$runs" -eq 1 ] || fail "a run that passed and then hung was started $runs times"
[ -s "$tmp/summary.began" ] || fail "the passed run never printed its summary, so the case proves nothing"
waited=$((ended - $(cat "$tmp/summary.began")))
[ "$waited" -le 12 ] || fail "a run that passed and then hung lived $waited s after its summary, grace 3"
grep -q "===== all tests passed; xcodebuild did not exit within 3s after, stopped it =====" "$tmp/raw.log" || fail "passed-then-hung not marked in the raw log"
grep -q "Test run with 5 tests" "$tmp/raw.log" || fail "summary missing from the raw log"
if grep -q "stalled" "$tmp/raw.log"; then fail "a run that had passed was called stalled"; fi
[ ! -s "$tmp/simctl.calls" ] || fail "a run that had passed touched the simulator"
sleep 1
if kill -0 "$(cat "$tmp/child.pid")" 2>/dev/null; then fail "the hung run's child process was left running"; fi

run pass-hang "$synced" SYNC_LINE='✔ Test run with 5 tests' WATCHDOG_GRACE_SECONDS=4 WATCHDOG_TOTAL_SECONDS=2
[ "$code" -eq 0 ] || fail "the time budget ended a run that had already passed (exit $code)"
if grep -q "cut off" "$tmp/raw.log"; then fail "a run that had passed was called cut off"; fi

run known-hang "$synced" SYNC_LINE='━ Test run with 3484 tests' WATCHDOG_GRACE_SECONDS=3 WATCHDOG_TOTAL_SECONDS=6
[ "$code" -eq 0 ] || fail "a passed run with known issues hung after its summary and exited $code"
grep -q "all tests passed; xcodebuild did not exit" "$tmp/raw.log" || fail "missed the summary with known issues"

run known-failure "$synced" SYNC_LINE='━ Test run with 3484 tests' WATCHDOG_GRACE_SECONDS=3 WATCHDOG_TOTAL_SECONDS=6
[ "$code" -eq 65 ] || fail "a summary with known issues hid a new failure (exit $code)"

run known-61-hang "$synced" SYNC_LINE='✘ Test run with 3484 tests' WATCHDOG_GRACE_SECONDS=3 WATCHDOG_TOTAL_SECONDS=6
[ "$code" -eq 0 ] || fail "a run that passed with known issues in Swift 6.1's words hung after its summary and exited $code"

run known-61-failure "$synced" SYNC_LINE='✘ Test run with 3484 tests' WATCHDOG_GRACE_SECONDS=3 WATCHDOG_TOTAL_SECONDS=6
[ "$code" -eq 65 ] || fail "a failed run with known issues in Swift 6.1's words exited $code, not 65"

run pass-exit "$synced" SYNC_LINE='✔ Test run with 5 tests' SYNC_END_AT=2 WATCHDOG_GRACE_SECONDS=10
[ "$code" -eq 0 ] || fail "a run that passed and exited by itself exited $code"
if grep -q "did not exit within" "$tmp/raw.log"; then fail "a run that exited by itself was said to be stopped"; fi

run fail-hang "$synced" SYNC_LINE='✘ Test run with 5 tests' WATCHDOG_GRACE_SECONDS=3
[ "$code" -eq 65 ] || fail "a run that failed and then hung exited $code, not 65"
[ "$runs" -eq 1 ] || fail "a run that failed and then hung was started $runs times"
grep -q "did not exit within 3s after, stopped it" "$tmp/raw.log" || fail "failed-then-hung not marked in the raw log"
if grep -q "all tests passed" "$tmp/raw.log"; then fail "a failed run was called passed"; fi

run issue-hang "$synced" SYNC_LINE='✔ Test run with 5 tests' WATCHDOG_GRACE_SECONDS=3
[ "$code" -ne 0 ] || fail "a run with a recorded issue and a passed summary was accepted"
[ "$code" -eq 65 ] || fail "a run with a recorded issue and a passed summary exited $code, not 65 as a failed run"
grep -q "the tests ran to the end with failures" "$tmp/raw.log" || fail "a run with a recorded issue was not called failed at its summary"
if grep -q "all tests passed" "$tmp/raw.log"; then fail "a run with a recorded issue was called passed"; fi

for crash in crash-hang fatal-hang terminated-hang; do
  run "$crash" "$synced" SYNC_LINE='✔ Test run with 5 tests' WATCHDOG_GRACE_SECONDS=3
  [ "$code" -eq 65 ] || fail "$crash: a run whose test app crashed and whose other tests passed exited $code, not 65"
  [ "$runs" -eq 1 ] || fail "$crash: a run whose test app crashed was started $runs times"
done

run partial-hang "$synced" SYNC_LINE='✔ Test run with 5 tests' WATCHDOG_GRACE_SECONDS=3
[ "$code" -ne 0 ] || fail "a run whose last test bundle had not finished was accepted"
if grep -q "all tests passed" "$tmp/raw.log"; then fail "a run with an unfinished bundle was called passed"; fi
grep -q "attempt 1 stalled" "$tmp/raw.log" || fail "the unfinished bundle's hang was not treated as a stall"
before "✔ Test run with 5 tests" "attempt 1 stalled" || fail "the stall came before the passed summary, so the summary was never weighed"

run xctest-hang "$synced" SYNC_LINE="Test Suite 'Selected tests' passed at" WATCHDOG_GRACE_SECONDS=3 WATCHDOG_XCTEST_ONLY=1
[ "$code" -eq 0 ] || fail "a UI test run that passed its XCTest suites and then hung exited $code, not 0"
[ "$runs" -eq 1 ] || fail "a UI test run that passed and then hung was started $runs times"
grep -q "all tests passed; xcodebuild did not exit within 3s after, stopped it" "$tmp/raw.log" || fail "XCTest passed-then-hung not marked in the raw log"

run xctest-fail-hang "$synced" SYNC_LINE="Test Suite 'Selected tests' passed at" WATCHDOG_GRACE_SECONDS=3 WATCHDOG_XCTEST_ONLY=1
[ "$code" -eq 65 ] || fail "a UI test run that failed and then hung exited $code, not 65"
if grep -q "all tests passed" "$tmp/raw.log"; then fail "a failed UI test run was called passed"; fi

run xctest-open-hang "$synced" SYNC_LINE="Test Case '-[OzenUITests.WalkUITests testOne]' passed" WATCHDOG_GRACE_SECONDS=3 WATCHDOG_XCTEST_ONLY=1
[ "$code" -ne 0 ] || fail "a UI test run whose top suite never closed was accepted"
grep -q "attempt 1 stalled" "$tmp/raw.log" || fail "the unclosed XCTest run was not treated as a stall"
before "Test Case '-[OzenUITests.WalkUITests testOne]' passed" "attempt 1 stalled" || fail "the unclosed XCTest run stalled before its passed test case was weighed"

run xctest-empty-hang "$synced" SYNC_LINE="Test Suite 'Selected tests' passed at" WATCHDOG_GRACE_SECONDS=3 WATCHDOG_XCTEST_ONLY=1
[ "$code" -ne 0 ] || fail "a UI test run that executed no test case was accepted as passed"
if grep -q "all tests passed" "$tmp/raw.log"; then fail "a UI test run with no test case was called passed"; fi
grep -q "attempt 1 stalled" "$tmp/raw.log" || fail "the empty XCTest run was not treated as a stall"
before "Test Suite 'Selected tests' passed at" "attempt 1 stalled" || fail "the empty XCTest run stalled before its closed suites were weighed"

run xctest-hang "$synced" SYNC_LINE="Test Suite 'Selected tests' passed at" WATCHDOG_GRACE_SECONDS=3
[ "$code" -ne 0 ] || fail "an XCTest summary alone ended a run without the opt-in"
grep -q "attempt 1 stalled" "$tmp/raw.log" || fail "without the opt-in the hang was not treated as a stall"
before "Test Suite 'Selected tests' passed at" "attempt 1 stalled" || fail "without the opt-in the run stalled before its XCTest summary was weighed"

run stall-once WATCHDOG_CAPTURE_SECONDS=120
[ "$code" -eq 0 ] || fail "a stall with the capture tools present exited $code"
grep -q "^===== stall capture begin" "$tmp/raw.log" || fail "stall capture start not in the raw log"
grep -q "^===== stall capture end" "$tmp/raw.log" || fail "stall capture end not in the raw log"
begin=$(grep -n "^===== stall capture begin" "$tmp/raw.log" | head -n 1 | cut -d: -f1)
end=$(grep -n "^===== stall capture end" "$tmp/raw.log" | head -n 1 | cut -d: -f1)
killed=$(grep -n "attempt 1 stalled" "$tmp/raw.log" | head -n 1 | cut -d: -f1)
[ "$begin" -lt "$end" ] && [ "$end" -lt "$killed" ] || fail "the capture was not written before the kill note ($begin $end $killed)"
for line in "output of top" "output of vm_stat" "output of memory_pressure" "output of sample"; do
  [ "$(sed -n "${begin},${end}p" "$tmp/raw.log" | grep -c "^$line$")" -eq 1 ] || fail "'$line' not between the capture marks"
done
pid=$(head -n 1 "$tmp/runs")
grep -q "^sample $pid 5 test-run:alive$" "$tmp/capture.calls" || fail "sample was not run on the test host's pid while it was alive: $(cat "$tmp/capture.calls")"
grep -q "^top -l 1 -o cpu -n 15 test-run:alive$" "$tmp/capture.calls" || fail "top not run as asked while the run was alive"
grep -q "^vm_stat test-run:alive$" "$tmp/capture.calls" || fail "vm_stat not run while the run was alive"
grep -q "^memory_pressure -Q test-run:alive$" "$tmp/capture.calls" || fail "memory_pressure not run while the run was alive"
[ "$(sed 's/ .*//' "$tmp/capture.calls" | tr '\n' ' ')" = "sample top vm_stat memory_pressure log " ] || fail "the capture tools did not run once each in order: $(cat "$tmp/capture.calls")"
if grep -q "test-run:dead" "$tmp/capture.calls"; then fail "a capture tool ran after the test run had ended: $(cat "$tmp/capture.calls")"; fi
if grep -q "skipped, the capture time is used up" "$tmp/raw.log"; then fail "a capture tool was skipped although the cap had plenty of room"; fi
grep -q "^log show --last 3m --style compact --predicate process == \"Ozen\" test-run:alive$" "$tmp/capture.calls" || fail "log show not run as asked while the run was alive: $(cat "$tmp/capture.calls")"
grep -q '^spawn FAKE-UDID log show --last 3m --style compact --predicate process == "Ozen"$' "$tmp/simctl.calls" || fail "the Ozen log was not read from the simulator's own log store: $(cat "$tmp/simctl.calls")"
[ "$(grep -c "^log show" "$tmp/capture.calls")" -eq 1 ] || fail "the Ozen log was read more than once: $(cat "$tmp/capture.calls")"
[ "$(sed -n "${begin},${end}p" "$tmp/raw.log" | grep -c "^log line ")" -eq 200 ] || fail "the log excerpt was not cut to 200 lines"
sed -n "${begin},${end}p" "$tmp/raw.log" | grep -q "^log line 300$" || fail "the log excerpt is not the last lines"
[ "$(grep -c "stall capture begin" "$tmp/raw.log")" -eq 1 ] || fail "the capture ran more than once for one stall"

run stall-once WATCHDOG_CAPTURE_SECONDS=60 FAKE_NOPID=1
[ "$code" -eq 0 ] || fail "a stall with no app process exited $code"
grep -q "no Ozen process found" "$tmp/raw.log" || fail "a missing app process not noted"
if grep -q "^sample " "$tmp/capture.calls"; then fail "sample was run with no process to sample"; fi
grep -q "^top " "$tmp/capture.calls" || fail "the other tools were skipped when sample had no process"

run stall-once WATCHDOG_CAPTURE_SECONDS=60 WATCHDOG_UDID=
[ "$code" -eq 0 ] || fail "a stall with no simulator id exited $code"
grep -q "^log show --last 3m --style compact --predicate process == \"Ozen\" test-run:alive$" "$tmp/capture.calls" || fail "with no simulator id the Ozen log was not read on the host: $(cat "$tmp/capture.calls")"
if grep -q "^spawn" "$tmp/simctl.calls"; then fail "with no simulator id the simulator was asked to run a command"; fi

run stall-once WATCHDOG_CAPTURE_SECONDS=2 FAKE_HANG_PGREP=1
[ "$code" -eq 0 ] || fail "a stall whose process lookup hangs exited $code"
[ "$(wc -l < "$tmp/pgrep.calls" | tr -d ' ')" -eq 1 ] || fail "the process lookups went on after the capture time was used up: $(cat "$tmp/pgrep.calls")"
if grep -q "^spawn" "$tmp/simctl.calls"; then fail "the simulator was asked for its process list after the capture time was used up"; fi
grep -q "^===== stall capture end" "$tmp/raw.log" || fail "capture end missing when the process lookup hung"

run stall-once WATCHDOG_CAPTURE_SECONDS=4 FAKE_NOPID=1 FAKE_HANG=spawn
[ "$code" -eq 0 ] || fail "a stall whose launchctl lookup hangs exited $code"
[ ! -e "$tmp/spawn.ticks" ] || [ "$(wc -l < "$tmp/spawn.ticks" | tr -d ' ')" -le 7 ] || fail "the launchctl lookup ran past the 4s capture time: $(wc -l < "$tmp/spawn.ticks") ticks"

run stall-busy WATCHDOG_CAPTURE_SECONDS=60 FAKE_SLOW=1 FAKE_HOLD_UNTIL='◇ Test "beta" started.'
[ -e "$tmp/busy.during" ] || fail "the test did not write its output while the capture ran, so the case proves nothing"
before '✔ Test "alpha" passed after 4 seconds.' "===== stall capture begin" || fail "the capture was not added after the test output written during it"
[ "$code" -eq 0 ] || fail "a stall whose test kept writing during the capture exited $code"
[ "$runs" -eq 2 ] || fail "the retry did not run after a capture with test output in it ($runs runs)"
grep -q '^✔ Test "alpha" passed after 4 seconds\.$' "$tmp/raw.log" || fail "the test output written during the capture was lost from the raw log"
grep -q '^  "beta"$' "$tmp/out" || fail "the test that was running at the stall was not named: $(cat "$tmp/out")"
if grep -q '^  "alpha"$' "$tmp/out"; then fail "a test that finished during the capture was named as unfinished"; fi

run stall-once WATCHDOG_CAPTURE_SECONDS=60 FAKE_HANG_TOOL=top WATCHDOG_CAPTURE_TOOL_SECONDS=2
[ "$code" -eq 0 ] || fail "a hung capture tool stopped the retry (exit $code)"
[ "$runs" -eq 2 ] || fail "the retry did not run after a hung capture tool ($runs runs)"
grep -q "top.*no answer after 2s, stopped" "$tmp/raw.log" || fail "the hung tool's cut not in the raw log"
grep -q "^output of vm_stat$" "$tmp/raw.log" || fail "the tools after the hung one did not run"
grep -q "^===== stall capture end" "$tmp/raw.log" || fail "capture end missing after a hung tool"

run stall-once FAKE_HANG_TOOL=all WATCHDOG_CAPTURE_TOOL_SECONDS=3 WATCHDOG_CAPTURE_SECONDS=4
[ "$code" -eq 0 ] || fail "hung capture tools stopped the retry (exit $code)"
[ -s "$tmp/capture.began" ] || fail "no capture tool ran, so the case proves nothing"
waited=$((ended - $(cat "$tmp/capture.began")))
[ "$waited" -le 20 ] || fail "capture tools that all hang took $waited s, total cap 4"
grep -q "^===== stall capture end" "$tmp/raw.log" || fail "capture end missing when every tool hung"

run stall-once WATCHDOG_CAPTURE_SECONDS=60 FAKE_SLOW=5
[ "$code" -eq 0 ] || fail "a stall with slow capture tools exited $code"
[ "$(grep -c "skipped, the capture time is used up" "$tmp/raw.log")" -eq 0 ] || fail "slow tools used up the default capture time"
grep -q "log of the Ozen process, last 3 minutes: exit 0" "$tmp/raw.log" || fail "the last capture tool did not finish when each took 5s"

run stall-once FAKE_SLOW=5 WATCHDOG_CAPTURE_SECONDS=8
[ "$code" -eq 0 ] || fail "a stall with slow capture tools and a short cap exited $code"
[ "$runs" -eq 2 ] || fail "the retry did not run after the capture hit its cap ($runs runs)"
grep -q "^--- vm_stat: skipped, the capture time is used up$" "$tmp/raw.log" || fail "the capture went on past its cap"
grep -q "^--- log of the Ozen process, last 3 minutes: skipped, the capture time is used up$" "$tmp/raw.log" || fail "the last tool ran past the capture cap"
[ -s "$tmp/capture.began" ] || fail "no capture tool ran, so the case proves nothing"
waited=$((ended - $(cat "$tmp/capture.began")))
[ "$waited" -le 45 ] || fail "a capture capped at 8s took $waited s in all"

run pass WATCHDOG_CAPTURE_SECONDS=60
[ ! -s "$tmp/capture.calls" ] || fail "a passing run ran capture tools"
if grep -q "stall capture" "$tmp/raw.log"; then fail "a passing run has a capture in its log"; fi

run pass-hang "$synced" SYNC_LINE='✔ Test run with 5 tests' WATCHDOG_CAPTURE_SECONDS=60 WATCHDOG_GRACE_SECONDS=3
[ ! -s "$tmp/capture.calls" ] || fail "a finished run that hung ran capture tools"
if grep -q "stall capture" "$tmp/raw.log"; then fail "a finished run that hung has a capture in its log"; fi

run chatty WATCHDOG_CAPTURE_SECONDS=60 WATCHDOG_TOTAL_SECONDS=5 WATCHDOG_SILENCE_SECONDS=60
[ ! -s "$tmp/capture.calls" ] || fail "a run cut off by the time budget ran capture tools"
if grep -q "stall capture" "$tmp/raw.log"; then fail "a run cut off by the time budget has a capture in its log"; fi

run chatty WATCHDOG_CAPTURE_SECONDS=60 WATCHDOG_TOTAL_SECONDS=8 WATCHDOG_SILENCE_SECONDS=60 FAKE_GAP=3
[ ! -s "$tmp/capture.calls" ] || fail "a run cut off by the time budget, with slow output, ran capture tools"
grep -q "attempt 1 cut off" "$tmp/raw.log" || fail "slow output before the time budget was called a stall"

run chatty WATCHDOG_CAPTURE_SECONDS=60 WATCHDOG_SILENCE_SECONDS=1 WATCHDOG_STARTUP_SILENCE_SECONDS= WATCHDOG_ATTEMPTS=1 FAKE_FIRST=60
[ -s "$tmp/capture.calls" ] || fail "a run silent past a 1s silence limit, with no time budget, ran no capture tools"
grep -q "attempt 1 stalled" "$tmp/raw.log" || fail "a run silent past a 1s silence limit, with no time budget, was not called stalled"

# The same silent run with a 1s budget: the first poll comes after a sleep of at least 1s, so
# however slow the runner is, the silence limit and the budget are both past on that same poll.
run chatty WATCHDOG_CAPTURE_SECONDS=60 WATCHDOG_TOTAL_SECONDS=1 WATCHDOG_SILENCE_SECONDS=1 WATCHDOG_STARTUP_SILENCE_SECONDS= WATCHDOG_ATTEMPTS=1 FAKE_FIRST=60
[ "$runs" -eq 1 ] || fail "a run that hit the silence limit and the time budget together started $runs times"
grep -q "the time budget of 1s ran out in attempt 1" "$tmp/out" || fail "a run that hit the silence limit and the time budget together did not give up on the budget"
[ ! -s "$tmp/capture.calls" ] || fail "a run that hit the silence limit and the time budget together ran capture tools"
if grep -q "stall capture" "$tmp/raw.log"; then fail "a run that hit the silence limit and the time budget together has a capture in its log"; fi
grep -q "attempt 1 cut off" "$tmp/raw.log" || fail "a run that hit the silence limit and the time budget together was not called cut off by the budget"

: > "$tmp/runs"; : > "$tmp/udids"; : > "$tmp/raw.log"; rm -f "$tmp/child.pid"
env WATCHDOG_TEST_DIR="$tmp" WATCHDOG_LOG="$tmp/raw.log" WATCHDOG_POLL_SECONDS=1 WATCHDOG_SILENCE_SECONDS=60 \
  WATCHDOG_PRETTY=cat bash "$here/run-tests-with-watchdog.sh" "$tmp/fake" orphan > "$tmp/out" 2>&1 &
watchdog=$!
for _ in $(seq 1 300); do [ -s "$tmp/child.pid" ] && break; sleep 0.2; done
[ -s "$tmp/child.pid" ] || fail "the orphan test run never started"
kill -TERM "$watchdog"
wait "$watchdog"
sleep 1
if kill -0 "$(cat "$tmp/child.pid")" 2>/dev/null; then fail "the test process was left running after the watchdog was told to stop"; fi

run slow "$synced" WATCHDOG_POLL_SECONDS=2 WATCHDOG_PAUSE_SECONDS=2 WATCHDOG_SILENCE_SECONDS=60 FAKE_PAUSE_AT=2 SYNC_END_AT=2
[ "$code" -eq 0 ] || fail "a run the runner paused under failed"
grep -q "the runner paused: a 2s wait took [0-9]*s" "$tmp/raw.log" || fail "the runner's pause not noted in the raw log"
[ "$(grep -c "the runner paused" "$tmp/raw.log")" -eq 1 ] || fail "the runner's pause was noted more than once"
[ "$(grep -c "stalled" "$tmp/raw.log")" -eq 0 ] || fail "a paused run was called stalled"
[ "$(cat "$tmp/polls")" -eq 2 ] || fail "the paused run did not end on the paused check ($(cat "$tmp/polls") checks)"

run slow "$synced" WATCHDOG_POLL_SECONDS=2 WATCHDOG_PAUSE_SECONDS=30 WATCHDOG_SILENCE_SECONDS=60 FAKE_PAUSE_AT=2 SYNC_END_AT=2
[ "$code" -eq 0 ] || fail "a run with a short pause failed"
if grep -q "the runner paused" "$tmp/raw.log"; then fail "a wait inside the allowed pause was noted as a pause"; fi
[ "$(cat "$tmp/polls")" -eq 2 ] || fail "the run with a short pause did not end on the long check ($(cat "$tmp/polls") checks)"

run stall-same "$synced" WATCHDOG_POLL_SECONDS=2 WATCHDOG_PAUSE_SECONDS=2 WATCHDOG_SILENCE_SECONDS=6 WATCHDOG_ATTEMPTS=1 \
  FAKE_PAUSE_AT=2 SYNC_LINE='◇ Test "always frozen" started.'
[ "$code" -ne 0 ] || fail "a stuck test passed after a runner pause"
grep -q "the runner paused" "$tmp/raw.log" || fail "the stuck test saw no pause"
grep -q "attempt 1 stalled" "$tmp/raw.log" || fail "the watchdog counted its own pause notice as test output"
[ "$(cat "$tmp/polls")" -eq 2 ] || fail "the watchdog counted its own pause notice as test output: the stall came after $(cat "$tmp/polls") checks, not on the paused one"

echo "watchdog tests passed"
