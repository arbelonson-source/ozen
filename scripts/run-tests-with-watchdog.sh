#!/bin/bash
set -u
here=$(cd "$(dirname "$0")" && pwd)
LOG=${WATCHDOG_LOG:-xcodebuild-raw.log}
SILENCE=${WATCHDOG_SILENCE_SECONDS:-360}
STARTUP_SILENCE=${WATCHDOG_STARTUP_SILENCE_SECONDS:-$SILENCE}
ATTEMPTS=${WATCHDOG_ATTEMPTS:-2}
POLL=${WATCHDOG_POLL_SECONDS:-5}
PAUSE=${WATCHDOG_PAUSE_SECONDS:-30}
UDID=${WATCHDOG_UDID:-}
DEVICE_TYPE=${WATCHDOG_DEVICE_TYPE:-}
RUNTIME=${WATCHDOG_RUNTIME:-}
SIMCTL=${WATCHDOG_SIMCTL:-xcrun simctl}
PRETTY=${WATCHDOG_PRETTY:-xcpretty}
CREATE_SECONDS=${WATCHDOG_CREATE_SECONDS:-30}
BOOT_SECONDS=${WATCHDOG_BOOT_SECONDS:-120}
PREPARE=${WATCHDOG_PREPARE:-}
PREPARE_SECONDS=${WATCHDOG_PREPARE_SECONDS:-150}
SHUTDOWN_SECONDS=${WATCHDOG_SHUTDOWN_SECONDS:-60}
TOTAL=${WATCHDOG_TOTAL_SECONDS:-0}
MIN_ATTEMPT=${WATCHDOG_MIN_ATTEMPT_SECONDS:-600}
FORMATTER_WAIT=${WATCHDOG_FORMATTER_SECONDS:-30}
GRACE=${WATCHDOG_GRACE_SECONDS:-60}
CAPTURE=${WATCHDOG_CAPTURE_SECONDS:-60}
CAPTURE_TOOL=${WATCHDOG_CAPTURE_TOOL_SECONDS:-}
CAPTURE_SIMCTL=${WATCHDOG_CAPTURE_SIMCTL:-xcrun simctl}
XCTEST_ONLY=${WATCHDOG_XCTEST_ONLY:-0}
[ $# -gt 0 ] || { echo "usage: $0 <test command> (@ATTEMPT@ and @UDID@ in an argument become the attempt number and the simulator id)" >&2; exit 2; }
set -m
work=$(mktemp -d)
CURRENT_GROUP=""
cleanup() {
  [ -n "$CURRENT_GROUP" ] && kill -KILL -- "-$CURRENT_GROUP" 2>/dev/null
  rm -r -f "$work"
}
trap cleanup EXIT
trap 'exit 143' TERM INT HUP

note() { echo "$*" | tee -a "$LOG"; }

giveup() {
  note "===== giving up: $* ====="
  echo "$*" >&2
  exit 1
}

kill_tree() {
  kill -KILL -- "-$1" 2>/dev/null || kill -KILL "$1" 2>/dev/null
  return 0
}

bounded() {
  local limit=$1 out=$2 waited=0 p rc timedout=0 ticks began=$SECONDS
  ticks=$((limit * 5))
  shift 2
  "$@" > "$out" 2>&1 < /dev/null &
  p=$!
  while kill -0 "$p" 2>/dev/null; do
    if [ "$waited" -ge "$ticks" ] || [ $((SECONDS - began)) -gt "$limit" ]; then
      timedout=1
      kill_tree "$p"
      break
    fi
    sleep 0.2 2>/dev/null || sleep 1
    waited=$((waited + 1))
  done
  wait "$p" 2>/dev/null
  rc=$?
  [ "$timedout" -eq 1 ] && return 124
  return "$rc"
}

step() {
  local what=$1 limit=$2 out=$3 began=$SECONDS rc
  shift 3
  note "[recovery] $what (limit ${limit}s)"
  bounded "$limit" "$out" "$@"
  rc=$?
  head -n 5 "$out" | tee -a "$LOG" > /dev/null
  if [ "$rc" -eq 124 ]; then
    note "[recovery] $what: no answer after ${limit}s, stopped"
  else
    note "[recovery] $what: exit $rc after $((SECONDS - began))s"
  fi
  return "$rc"
}

fresh_simulator() {
  local old=$UDID new
  [ -n "$old" ] || return 0
  # The shutdown can outlive this script, whose exit removes $work, so it must not open anything there.
  ( bounded "$SHUTDOWN_SECONDS" /dev/null $SIMCTL shutdown "$old" ) > /dev/null 2>&1 < /dev/null &
  note "[recovery] old simulator $old: shutdown started in the background (limit ${SHUTDOWN_SECONDS}s), not waited for"
  [ -n "$DEVICE_TYPE" ] && [ -n "$RUNTIME" ] || giveup "no device type or runtime to make a fresh simulator from (WATCHDOG_DEVICE_TYPE, WATCHDOG_RUNTIME)"
  step "creating a fresh simulator" "$CREATE_SECONDS" "$work/create.out" \
    $SIMCTL create "Ozen retry $attempt" "$DEVICE_TYPE" "$RUNTIME" \
    || giveup "could not create a fresh simulator within ${CREATE_SECONDS}s, so the run was not started again"
  new=$(tail -n 1 "$work/create.out" | tr -d '[:space:]')
  [ -n "$new" ] || giveup "creating a fresh simulator printed no id"
  step "starting simulator $new" "$BOOT_SECONDS" "$work/boot.out" $SIMCTL bootstatus "$new" -b \
    || giveup "the fresh simulator $new did not start within ${BOOT_SECONDS}s, so the run was not started again"
  if [ -n "$PREPARE" ]; then
    step "preparing simulator $new" "$PREPARE_SECONDS" "$work/prepare.out" $PREPARE "$new" \
      || giveup "could not prepare the fresh simulator $new within ${PREPARE_SECONDS}s, so the run was not started again"
  fi
  UDID=$new
}

stop_group() {
  local pgid=$1 i=0
  kill -TERM -- "-$pgid" 2>/dev/null
  while [ "$i" -lt 10 ] && kill -0 -- "-$pgid" 2>/dev/null; do
    sleep 1
    i=$((i + 1))
  done
  kill_tree "$pgid"
  sleep 1
  if kill -0 -- "-$pgid" 2>/dev/null; then
    note "[recovery] the stopped test run's processes did not end after KILL; leaving them"
  else
    note "[recovery] the stopped test run's processes are gone"
  fi
}

time_left() {
  [ "$TOTAL" -gt 0 ] || { echo 999999; return; }
  echo $((TOTAL - SECONDS))
}

command_done() {
  [ -e "$work/rc" ] || ! kill -0 "$1" 2>/dev/null
}

capture_tool() {
  local what=$1 limit=$2 lines=$3 left rc out="$work/capture.out"
  shift 3
  [ -n "$CAPTURE_TOOL" ] && limit=$CAPTURE_TOOL
  left=$((CAPTURE_END - SECONDS))
  if [ "$left" -le 0 ]; then echo "--- $what: skipped, the capture time is used up"; return; fi
  [ "$limit" -gt "$left" ] && limit=$left
  command -v "$1" > /dev/null 2>&1 || { echo "--- $what: not available on this machine"; return; }
  echo "--- $what (limit ${limit}s)"
  bounded "$limit" "$out" "$@"
  rc=$?
  tail -n "$lines" "$out"
  if [ "$rc" -eq 124 ]; then echo "--- $what: no answer after ${limit}s, stopped"; else echo "--- $what: exit $rc"; fi
}

lookup() {
  local out=$1 limit=5 left
  shift
  left=$((CAPTURE_END - SECONDS))
  : > "$out"
  [ "$left" -gt 0 ] || return 1
  [ "$limit" -gt "$left" ] && limit=$left
  bounded "$limit" "$out" "$@"
}

host_app_pid() {
  local out="$work/pid.out" p=""
  if [ -n "$UDID" ]; then
    lookup "$out" pgrep -f "Devices/$UDID/.*Ozen\\.app/Ozen( |\$)"
    p=$(head -n 1 "$out" | tr -d '[:space:]')
  fi
  if [ -z "$p" ]; then
    lookup "$out" pgrep -f "Ozen\\.app/Ozen( |\$)"
    p=$(head -n 1 "$out" | tr -d '[:space:]')
  fi
  if [ -z "$p" ] && [ -n "$UDID" ]; then
    lookup "$out" $CAPTURE_SIMCTL spawn "$UDID" launchctl list
    p=$(awk '/[Oo]zen/ && $1 ~ /^[0-9]+$/ { print $1; exit }' "$out")
  fi
  echo "$p"
}

capture_stall() {
  local budget=$CAPTURE pid held="$work/stall-capture.txt"
  if [ "$TOTAL" -gt 0 ] && [ "$(time_left)" -lt "$budget" ]; then budget=$(time_left); fi
  if [ "$CAPTURE" -le 0 ]; then
    note "===== stall capture skipped: it is turned off (WATCHDOG_CAPTURE_SECONDS=$CAPTURE) ====="
    return
  fi
  if [ "$budget" -le 0 ]; then
    note "===== stall capture skipped: the time budget is used up ====="
    return
  fi
  CAPTURE_END=$((SECONDS + budget))
  {
    echo "===== stall capture begin (at most ${budget}s) ====="
    pid=$(host_app_pid)
    if [ -n "$pid" ]; then
      capture_tool "sample of the Ozen test app, pid $pid" 15 400 sample "$pid" 5
    else
      echo "--- sample: no Ozen process found in the simulator"
    fi
    capture_tool "top by cpu" 8 60 top -l 1 -o cpu -n 15
    capture_tool "vm_stat" 4 60 vm_stat
    capture_tool "memory_pressure" 4 60 memory_pressure -Q
    if [ -n "$UDID" ]; then
      capture_tool "log of the Ozen process, last 3 minutes" 20 200 $CAPTURE_SIMCTL spawn "$UDID" log show --last 3m --style compact --predicate 'process == "Ozen"'
    else
      capture_tool "log of the Ozen process, last 3 minutes" 20 200 log show --last 3m --style compact --predicate 'process == "Ozen"'
    fi
    echo "===== stall capture end ====="
  } > "$held" 2>&1
  # The test run keeps writing to $LOG during the capture, so the capture goes in as one block afterwards; the cleanup after a stall then removes only that block.
  cat "$held" >> "$LOG"
  head -n 1 "$held"
  tail -n 1 "$held"
}

# How a crash of the test app looks in the log. xcodebuild starts the app again and runs the other tests,
# so their summary says "passed", and only the exit code of an xcodebuild that does exit would tell.
CRASHED='function crashed() { return /^Restarting after unexpected exit|^([^ ]+\.swift:[0-9]+: )?Fatal error|Terminating app due to/ }'

finished_verdict() {
  tail -n +"$((ATTEMPT_START + 1))" "$LOG" | awk -v xct="$XCTEST_ONLY" "$CRASHED"'
    /^Test Suite .* started at/ { open++ }
    /^Test Case .* (passed|failed)/ { cases++ }
    xct == 1 && /^Test Suite .(All|Selected) tests. (passed|failed) at/ { xsummary = 1 }
    /^Test Suite .* (passed|failed) at/ { open-- }
    /^✔ Test run with [1-9][0-9]* tests? .*passed/ { summary = 1 }
    /^━ Test run with [1-9][0-9]* tests? .*passed after .* with [1-9][0-9]* known issues?\.$/ { summary = 1 }
    /^✘ Test run with/ { summary = 1 }
    # Swift 6.1 marks known issues, and what passed with them, with the sign of a failure.
    /^✘/ && !/(recorded a|passed after .* with [1-9][0-9]*) known issues?/ { bad = 1 }
    /recorded an issue/ { bad = 1 }
    /Executed [0-9]+ tests?, with [1-9][0-9]* failures?/ { bad = 1 }
    /^Test (Case|Suite) .* failed/ { bad = 1 }
    crashed() { bad = 1 }
    END {
      if (xsummary && (cases > 0 || bad)) summary = 1
      if (summary && open <= 0) print (bad ? "fail" : "pass")
    }'
}

run_attempt() {
  local n=$1 args=() a pid pgid producer last size quiet tick gap pause_note i verdict="" finished_at=0 changed=1 v stopped=0
  for a in "$@"; do a=${a//@ATTEMPT@/$n}; args+=("${a//@UDID@/$UDID}"); done
  args=("${args[@]:1}")
  rm -f "$work/rc"
  { "${args[@]}" 2>&1; echo $? > "$work/rc"; } | tee -a "$LOG" | $PRETTY &
  pid=$!
  pgid=$(jobs -p | tail -n 1)
  producer=${pgid:-$pid}
  CURRENT_GROUP=$pgid
  last=$(wc -c < "$LOG" | tr -d ' ')
  quiet=$SECONDS
  STALL_LIMIT=$STARTUP_SILENCE
  STALLED=0
  FINISHED=""
  while ! command_done "$producer"; do
    tick=$SECONDS
    sleep "$POLL"
    gap=$((SECONDS - tick))
    if [ "$gap" -gt $((POLL + PAUSE)) ]; then
      pause_note="===== the runner paused: a ${POLL}s wait took ${gap}s ====="
      note "$pause_note"
      # Only test output resets the silence clock. Account for our own
      # ASCII line and its newline even if xcodebuild wrote at the same time.
      last=$((last + ${#pause_note} + 1))
    fi
    command_done "$producer" && break
    size=$(wc -c < "$LOG" | tr -d ' ')
    if [ "$size" != "$last" ]; then
      last=$size
      quiet=$SECONDS
      changed=1
    fi
    if [ "$changed" -eq 1 ]; then
      changed=0
      if [ "$STALL_LIMIT" != "$SILENCE" ] && tail -n +"$((ATTEMPT_START + 1))" "$LOG" | grep -qE '^(Test (Suite|Case) .* started|◇ (Test|Suite) )'; then
        STALL_LIMIT=$SILENCE
      fi
      v=$(finished_verdict)
      [ "$v" = "$verdict" ] || finished_at=$SECONDS
      verdict=$v
    fi
    if [ -n "$verdict" ]; then
      if [ $((SECONDS - finished_at)) -ge "$GRACE" ]; then
        FINISHED=$verdict
        if [ "$verdict" = pass ]; then
          note "===== all tests passed; xcodebuild did not exit within ${GRACE}s after, stopped it ====="
        else
          note "===== the tests ran to the end with failures; xcodebuild did not exit within ${GRACE}s after, stopped it ====="
        fi
        [ -n "$pgid" ] && stop_group "$pgid"
        break
      fi
      continue
    fi
    [ $((SECONDS - quiet)) -ge "$STALL_LIMIT" ] && STALLED=1
    [ "$TOTAL" -gt 0 ] && [ "$SECONDS" -ge "$TOTAL" ] && STALLED=2
    if [ "$STALLED" -ne 0 ]; then
      [ "$STALLED" -eq 1 ] && capture_stall
      # An exit code written after this stop is the stop's, not the test command's: on a Mac the signal
      # can end the command and let its shell write that code before the shell itself is stopped.
      [ -e "$work/rc" ] || stopped=1
      [ -n "$pgid" ] && stop_group "$pgid"
      break
    fi
  done
  i=0
  while [ "$i" -lt "$FORMATTER_WAIT" ] && kill -0 "$pid" 2>/dev/null; do sleep 1; i=$((i + 1)); done
  if [ -n "$pgid" ] && kill -0 -- "-$pgid" 2>/dev/null; then
    note "[recovery] the test run or its output formatter was still running after the command ended; stopping it"
    stop_group "$pgid"
  fi
  wait "$pid" 2>/dev/null
  CURRENT_GROUP=""
  if [ -n "$FINISHED" ]; then
    STALLED=0
    STATUS=0
    [ "$FINISHED" = pass ] || STATUS=65
  elif [ "$stopped" -eq 0 ] && [ -s "$work/rc" ]; then
    STATUS=$(cat "$work/rc")
    STALLED=0
  else
    STATUS=1
  fi
}

first_unfinished() {
  awk '/never finished \(latest first\)/ { getline; sub(/^  /, ""); sub(/  \(x[0-9]+\)$/, ""); print; exit }' "$1"
}

# Every failure in a stopped attempt's log, one name a line. A known issue is not one: its lines say
# "recorded a known issue" and "passed after ... with 1 known issue".
failed_tests() {
  awk "$CRASHED"'
    function add(s) { if (s != "" && !(s in seen)) { seen[s] = 1; print s } }
    /recorded an issue/ {
      s = $0; sub(/ recorded an issue.*/, "", s); sub(/.*✘ Test /, "", s); add(s); next
    }
    /✘ (Test|Suite) .* failed after/ {
      s = $0; sub(/ failed after.*/, "", s); sub(/.*✘ (Test )?/, "", s)
      if (s !~ /^run with/) add(s)
      next
    }
    /Test Case .* failed \(/ {
      s = $0; sub(/ failed \(.*/, "", s); sub(/.*Test Case /, "", s); add(s); next
    }
    /\.swift:[0-9]+: error: -\[/ {
      s = $0; sub(/.*: error: /, "", s); sub(/\] : .*/, "]", s); add("\047" s "\047"); next
    }
    crashed() { add("the test app crashed or ran out of time") }
    /^✘/ && !/known issue/ { other = 1 }
    /Executed [0-9]+ tests?, with [1-9][0-9]* failures?/ { other = 1 }
    END { for (s in seen) exit; if (other) print "a failure whose test the log does not name" }' "$1"
}

previous=""
attempt=1
while [ "$attempt" -le "$ATTEMPTS" ]; do
  note "===== xcodebuild test attempt $attempt of $ATTEMPTS on ${UDID:-the default destination} (stall watchdog: ${STARTUP_SILENCE}s without output before tests, ${SILENCE}s during tests) ====="
  start=$(wc -l < "$LOG" | tr -d ' ')
  ATTEMPT_START=$start
  run_attempt "$attempt" "$@"
  [ "$STALLED" -eq 0 ] && exit "$STATUS"
  if [ "$STALLED" -eq 2 ]; then
    note "===== attempt $attempt cut off: the time budget of ${TOTAL}s is used up, test run killed ====="
  else
    note "===== attempt $attempt stalled: no output for ${STALL_LIMIT}s, test run killed ====="
  fi
  tail -n +"$((start + 1))" "$LOG" | sed '/^===== stall capture begin/,/^===== stall capture end/d' > "$work/attempt.log"
  bash "$here/unfinished-tests.sh" "$work/attempt.log" > "$work/unfinished.txt"
  head -n 12 "$work/unfinished.txt"
  current=$(first_unfinished "$work/unfinished.txt")
  failed_tests "$work/attempt.log" > "$work/failed.txt"
  if [ -s "$work/failed.txt" ]; then
    note "===== not run again: a test had already failed when attempt $attempt was stopped ====="
    head -n 20 "$work/failed.txt" | sed 's/^/  /' | tee -a "$LOG"
    exit 65
  fi
  [ "$STALLED" -eq 2 ] && giveup "the time budget of ${TOTAL}s ran out in attempt $attempt (last unfinished: ${current:-none started}); stopped here so the log is kept and named"
  if [ -n "$current" ] && [ "$current" = "$previous" ]; then
    echo "Unfinished in both attempts: $current" >&2
    echo "The same test stalled twice, so this is a real hang in that test, not the runner." >&2
    exit 1
  fi
  previous=$current
  if [ "$attempt" -ge "$ATTEMPTS" ]; then
    echo "The test run stalled in all $ATTEMPTS attempts (last unfinished: ${current:-none started}); giving up." >&2
    exit 1
  fi
  [ "$(time_left)" -ge "$MIN_ATTEMPT" ] || giveup "attempt $attempt stalled and only $(time_left)s of the ${TOTAL}s budget are left, less than the ${MIN_ATTEMPT}s a run needs (last unfinished: ${current:-none started})"
  fresh_simulator
  [ "$(time_left)" -ge "$MIN_ATTEMPT" ] || giveup "the fresh simulator took until only $(time_left)s of the ${TOTAL}s budget were left, less than the ${MIN_ATTEMPT}s a run needs"
  attempt=$((attempt + 1))
done
