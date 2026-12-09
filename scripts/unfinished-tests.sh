#!/bin/bash
set -u
LOG="${1:-xcodebuild-raw.log}"
[ -f "$LOG" ] || { echo "no log at $LOG"; exit 0; }

awk '
function name(line, marker,   s, i) {
  i = index(line, marker)
  if (i == 0) return ""
  s = substr(line, i + length(marker))
  return s
}
/^[^ ]* *Test "/ || /^◇ Test "/ || /^✔ Test "/ || /^✘ Test "/ || /^↩ Test "/ {
  s = name($0, "Test \"")
  if ($0 ~ /" started\.$/) {
    sub(/" started\.$/, "", s)
    open[s] = ++n
    started++
  } else if (match(s, /" (passed after|failed after|skipped|with [0-9]+ test case)/)) {
    s = substr(s, 1, RSTART - 1)
    if (s in open) { delete open[s]; finished++ }
  }
  next
}
/Test Case .* started\.$/ {
  s = $0; sub(/.*Test Case /, "", s); sub(/ started\.$/, "", s)
  open[s] = ++n; started++
  next
}
/Test Case .* (passed|failed) \(/ {
  s = $0; sub(/.*Test Case /, "", s); sub(/ (passed|failed) \(.*$/, "", s)
  if (s in open) { delete open[s]; finished++ }
  next
}
END {
  print "tests started: " started + 0 ", finished: " finished + 0
  left = 0
  for (k in open) left++
  if (started == 0) {
    print "NO TEST HAD STARTED: the test runner never connected, so this is the runner or the simulator, not a test."
  } else if (left == 0) {
    print "Every test that started also finished."
  } else {
    print left " test(s) started and never finished (latest first):"
    while (left > 0) {
      best = ""; bn = 0
      for (k in open) if (open[k] > bn) { bn = open[k]; best = k }
      print "  " best
      delete open[best]; left--
    }
  }
}' "$LOG"

grep -nE "hung before establishing connection|encountered an error|Test runner.*(crashed|exited)|Restarting after unexpected exit|Terminating app|exceeded its execution time allowance|timed out" "$LOG" | cut -c1-300 | head -20 || true
