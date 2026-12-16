#!/bin/bash
set -u
LOG="${1:-xcodebuild-raw.log}"
[ -f "$LOG" ] || { echo "no log at $LOG"; exit 0; }

awk '
function ended(s, quoted) {
  if (quoted) return match(s, /" (passed after|failed after|skipped|with [0-9]+ test cases?)/)
  return match(s, / (passed after|failed after|skipped|with [0-9]+ test cases?)/)
}
held != "" {
  if ($0 ~ /(◇|✔|✘|↩) Test |Test Case /) held = ""
  else { $0 = held " " $0; held = "" }
}
/(✔|✘|↩) Test "/ && !/" (passed after|failed after|skipped|with [0-9]+ test cases?)/ && !/ started\.$/ {
  held = $0
  sub(/ [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9] [0-9:.]+[+-][0-9][0-9][0-9][0-9] .*$/, "", held)
  next
}
match($0, /(◇|✔|✘|↩) Test /) {
  s = substr($0, RSTART + RLENGTH)
  if (s ~ /^run / || s ~ /^case passing /) next
  if (s ~ / started\.$/) {
    sub(/ started\.$/, "", s)
    opened[s]++
    order[s] = ++n
    started++
  } else if (ended(s, substr(s, 1, 1) == "\"")) {
    s = substr(s, 1, RSTART - 1 + (substr(s, 1, 1) == "\""))
    if (s in opened) { closed[s]++; finished++ }
  }
  next
}
/Test Case .* started\.$/ {
  s = $0; sub(/.*Test Case /, "", s); sub(/ started\.$/, "", s)
  opened[s]++; order[s] = ++n; started++
  next
}
/Test Case .* (passed|failed) \(/ {
  s = $0; sub(/.*Test Case /, "", s); sub(/ (passed|failed) \(.*$/, "", s)
  if (s in opened) { closed[s]++; finished++ }
  next
}
/\*\* (TEST )?BUILD FAILED \*\*/ || /\.swift:[0-9]+:[0-9]+: error:/ { buildFailed = 1 }
/hung before establishing connection|test runner.*(hung|crashed|never)|unable to connect to "com\.apple\.instruments/ { runnerHung = 1 }
/Testing started|Test Suite .* started|Test run started|Test session results/ { banner = 1 }
END {
  print "tests started: " started + 0 ", finished: " finished + 0
  left = 0
  for (k in opened) { r = opened[k] - closed[k]; if (r > 0) left += r }
  if (started == 0) {
    if (buildFailed) {
      print "NO TEST HAD STARTED: the build failed, so no test ran."
    } else if (runnerHung) {
      print "NO TEST HAD STARTED: the test runner hung or never connected, so this is the runner or the simulator, not a test."
    } else if (!banner) {
      print "NO TEST HAD STARTED: the log has no test start at all, so the build did not reach the tests."
    } else {
      print "NO TEST HAD STARTED: the tests began but none reported; the cause is not in this log."
    }
  } else if (left == 0) {
    print "Every test that started also finished."
  } else {
    print left " test(s) started and never finished (latest first):"
    while (1) {
      best = ""; bn = 0
      for (k in opened) if (opened[k] - closed[k] > 0 && order[k] > bn) { bn = order[k]; best = k }
      if (best == "") break
      print "  " best (opened[best] - closed[best] > 1 ? "  (x" opened[best] - closed[best] ")" : "")
      closed[best] = opened[best]
    }
  }
}' "$LOG"

grep -nE "hung before establishing connection|encountered an error|Test runner.*(crashed|exited)|Restarting after unexpected exit|Terminating app|exceeded its execution time allowance|timed out|BUILD FAILED|: error:" "$LOG" | cut -c1-300 | head -20 || true
