#!/bin/bash
set -u
here=$(cd "$(dirname "$0")" && pwd)
LOG=${WATCHDOG_LOG:-xcodebuild-raw.log}
SILENCE=${WATCHDOG_SILENCE_SECONDS:-360}
ATTEMPTS=${WATCHDOG_ATTEMPTS:-2}
POLL=${WATCHDOG_POLL_SECONDS:-5}
UDID=${WATCHDOG_UDID:-}
SIMCTL=${WATCHDOG_SIMCTL:-xcrun simctl}
PRETTY=${WATCHDOG_PRETTY:-xcpretty}
[ $# -gt 0 ] || { echo "usage: $0 <test command> (@ATTEMPT@ in an argument becomes the attempt number)" >&2; exit 2; }
set -m
work=$(mktemp -d)
trap 'rm -r -f "$work"' EXIT

bounded() {
  local limit=$1 waited=0 p
  shift
  "$@" &
  p=$!
  while kill -0 "$p" 2>/dev/null; do
    [ "$waited" -ge "$limit" ] && { kill -KILL "$p" 2>/dev/null; break; }
    sleep 1
    waited=$((waited + 1))
  done
  wait "$p" 2>/dev/null
}

reset_simulator() {
  [ -n "$UDID" ] || return 0
  echo "Restarting simulator $UDID"
  bounded 90 $SIMCTL shutdown "$UDID"
  bounded 90 $SIMCTL boot "$UDID"
}

stop_group() {
  local pgid=$1 i=0
  kill -TERM -- "-$pgid" 2>/dev/null
  while [ "$i" -lt 10 ] && kill -0 -- "-$pgid" 2>/dev/null; do
    sleep 1
    i=$((i + 1))
  done
  kill -KILL -- "-$pgid" 2>/dev/null
  return 0
}

run_attempt() {
  local n=$1 args=() a pid pgid last size quiet
  for a in "$@"; do args+=("${a//@ATTEMPT@/$n}"); done
  args=("${args[@]:1}")
  rm -f "$work/rc"
  { "${args[@]}" 2>&1; echo $? > "$work/rc"; } | tee -a "$LOG" | $PRETTY &
  pid=$!
  pgid=$(jobs -p | tail -n 1)
  last=$(wc -c < "$LOG" | tr -d ' ')
  quiet=$SECONDS
  STALLED=0
  while kill -0 "$pid" 2>/dev/null; do
    sleep "$POLL"
    size=$(wc -c < "$LOG" | tr -d ' ')
    if [ "$size" != "$last" ]; then
      last=$size
      quiet=$SECONDS
    elif [ $((SECONDS - quiet)) -ge "$SILENCE" ]; then
      STALLED=1
      [ -n "$pgid" ] && stop_group "$pgid"
      break
    fi
  done
  wait "$pid" 2>/dev/null
  STATUS=$(cat "$work/rc" 2>/dev/null || echo 1)
}

first_unfinished() {
  awk '/never finished \(latest first\)/ { getline; sub(/^  /, ""); sub(/  \(x[0-9]+\)$/, ""); print; exit }' "$1"
}

previous=""
attempt=1
while [ "$attempt" -le "$ATTEMPTS" ]; do
  mark="===== xcodebuild test attempt $attempt of $ATTEMPTS (stall watchdog: ${SILENCE}s without output) ====="
  echo "$mark" | tee -a "$LOG"
  start=$(wc -l < "$LOG" | tr -d ' ')
  run_attempt "$attempt" "$@"
  [ "$STALLED" -eq 0 ] && exit "$STATUS"
  echo "===== attempt $attempt stalled: no output for ${SILENCE}s, test run killed =====" | tee -a "$LOG"
  tail -n +"$((start + 1))" "$LOG" > "$work/attempt.log"
  bash "$here/unfinished-tests.sh" "$work/attempt.log" > "$work/unfinished.txt"
  head -n 12 "$work/unfinished.txt"
  current=$(first_unfinished "$work/unfinished.txt")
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
  reset_simulator
  attempt=$((attempt + 1))
done
