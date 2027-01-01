#!/usr/bin/env bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
runner=${1:-$here/device-tests/run-on-emulator.sh}
tmp=$(mktemp -d)
trap 'for p in "$tmp"/*/state/pid-*; do [ -f "$p" ] && kill "$(cat "$p")" 2> /dev/null || true; done; rm -rf "$tmp"' EXIT
fail() { echo "FAIL: $1" >&2; echo "--- output:" >&2; cat "$case/out" >&2; echo "--- calls:" >&2; cat "$S/calls" >&2; exit 1; }

mkdir "$tmp/bin"
cat > "$tmp/bin/adb" <<'L'
#!/usr/bin/env bash
echo "adb $*" >> "$S/calls"
serial=${ANDROID_SERIAL:-}
[ "$1" = -s ] && { serial=$2; shift 2; }
start() { [ -e "$S/server" ] || { echo "* daemon not running; starting now at tcp:5037"; echo "* daemon started successfully"; touch "$S/server"; }; }
case "$*" in
  start-server) start ;;
  kill-server) rm -f "$S/server" ;;
  devices) start > /dev/null; echo "List of devices attached"; for d in "$S"/emulator-*; do [ -e "$d" ] && printf '%s\tdevice\n' "${d##*/}"; done ;;
  "emu kill") [ -n "$serial" ] || serial=$(cd "$S" && ls -d emulator-* | head -n 1); rm -f "$S/$serial"; [ -f "$S/pid-$serial" ] && kill "$(cat "$S/pid-$serial")" ;;
  "shell getprop sys.boot_completed") [ -e "$S/$serial" ] && echo 1 ;;
esac
exit 0
L
cat > "$tmp/bin/emulator" <<'L'
#!/usr/bin/env bash
echo "emulator $*" >> "$S/calls"
port=5554
while [ $# -gt 0 ]; do [ "$1" = -port ] && port=$2; shift; done
if [ -e "$S/port-taken" ]; then touch "$S/emulator-$port"; exit 1; fi
if [ -e "$S/start-fails" ]; then touch "$S/emulator-$port"; sleep 1; rm "$S/emulator-$port"; exit 1; fi
echo $$ > "$S/pid-emulator-$port"
touch "$S/emulator-$port"
exec sleep 60
L
printf '#!/usr/bin/env bash\n[ -e "$S/qemu" ]\n' > "$tmp/bin/pgrep"
cat > "$tmp/bin/ss" <<'L'
#!/usr/bin/env bash
args="$*"
port=${args##*:}
port=${port%% *}
[ -e "$S/emulator-$port" ] || exit 0
pid=1
[ -f "$S/pid-emulator-$port" ] && pid=$(cat "$S/pid-emulator-$port")
echo "LISTEN 0 4 127.0.0.1:$port 0.0.0.0:* users:((\"qemu-system-x86\",pid=$pid,fd=51))"
L
chmod +x "$tmp"/bin/*

setup() {
  case=$tmp/$1
  S=$case/state
  mkdir -p "$S" "$case/android" "$case/scripts/device-tests"
  : > "$S/calls"
  printf '#!/usr/bin/env bash\necho "gradlew $*" >> "$S/calls"\n' > "$case/android/gradlew"
  chmod +x "$case/android/gradlew"
  cp "$runner" "$case/scripts/device-tests/runner.sh"
  cp "$here/device-tests/check-instrument.sh" "$case/scripts/device-tests/"
  cat > "$case/scripts/device-tests/run-instrument.sh" <<'L'
echo "tests on $ANDROID_SERIAL" >> "$S/calls"
[ -e "$S/second" ] && touch "$S/emulator-5556"
if [ -e "$S/result" ]; then cat "$S/result"; else printf 'INSTRUMENTATION_STATUS_CODE: 0\nINSTRUMENTATION_CODE: -1\n'; fi > app/build/instrument.txt
L
}
asked=
run() {
  status=0
  (cd "$case" && env -u ANDROID_SERIAL ${asked:+ANDROID_SERIAL="$asked"} S="$S" HOME="$case" PATH="$tmp/bin:$PATH" timeout 90 bash scripts/device-tests/runner.sh "$@") > "$case/out" 2>&1 || status=$?
}
called() { grep -q -- "$1" "$S/calls"; }
refused() {
  [ "$status" != 0 ] || fail "$1: the run did not stop"
  grep -q "emulator already in use by another job" "$case/out" || fail "$1: no clear message"
  if called "emu kill"; then fail "$1: killed an emulator"; fi
  if called "kill-server"; then fail "$1: killed the adb server"; fi
  if called "^emulator "; then fail "$1: started an emulator"; fi
  if called "^tests on"; then fail "$1: ran the tests"; fi
  if called "^gradlew "; then fail "$1: built before refusing"; fi
}

setup attached
touch "$S/server" "$S/emulator-5554"
run all
refused "emulator already attached"
[ -e "$S/emulator-5554" ] || fail "the other job's emulator is gone"

setup booting
touch "$S/qemu"
run all
refused "emulator still booting"

setup locked
exec 8> "$case/.ozen-emulator.lock"
flock -n 8
run all
refused "another run holds the lock"
exec 8>&-

setup own
run all
[ "$status" = 0 ] || fail "own emulator: the run failed ($status)"
called "^gradlew .*:app:assembleDebug" || fail "own emulator: the app was not built"
called "^tests on emulator-5554$" || fail "own emulator: tests did not run on it"
called "^adb -s emulator-5554 emu kill$" || fail "own emulator: not killed by its serial"
if called "^adb emu kill"; then fail "own emulator: killed without a serial"; fi
called "kill-server" || fail "own adb server not stopped"

setup server
touch "$S/server"
run all
called "^adb -s emulator-5554 emu kill$" || fail "adb server already running: own emulator not killed"
if called "kill-server"; then fail "an adb server that was already running was killed"; fi
flock -n "$case/.ozen-emulator.lock" true || fail "the lock outlived the run"

setup second
touch "$S/second"
run all
called "^adb -s emulator-5554 emu kill$" || fail "second emulator: own emulator not killed"
if called "kill-server"; then fail "the adb server was killed under another emulator"; fi
[ -e "$S/emulator-5556" ] || fail "the other emulator is gone"

setup port-taken
touch "$S/port-taken"
run all
[ "$status" != 0 ] || fail "port taken by another job: the run passed"
if called "emu kill"; then fail "port taken by another job: killed another job's emulator"; fi
if called "kill-server"; then fail "port taken by another job: killed the adb server under another emulator"; fi

setup start-fails
touch "$S/start-fails"
run all
[ "$status" != 0 ] || fail "emulator that did not start: the run passed"
grep -q "the emulator did not boot" "$case/out" || fail "emulator that did not start: the failure was not reported"
if called "emu kill"; then fail "emulator that did not start: sent emu kill"; fi
if called "^tests on"; then fail "emulator that did not start: ran the tests"; fi
called "kill-server" || fail "emulator that did not start: its own adb server was left running"

setup reuse
touch "$S/server" "$S/qemu" "$S/emulator-5554"
run --reuse-emulator all
[ "$status" = 0 ] || fail "reuse: the run failed ($status)"
called "^tests on emulator-5554$" || fail "reuse: tests did not run"
if called "^emulator " || called "emu kill" || called "kill-server"; then fail "reuse: started or stopped something"; fi

setup reuse-nothing
touch "$S/server"
exec 8> "$case/.ozen-emulator.lock"
flock -n 8
run --reuse-emulator all
refused "reuse with nothing to reuse while another run holds the lock"
exec 8>&-

setup reuse-locked
touch "$S/server" "$S/qemu" "$S/emulator-5554"
exec 8> "$case/.ozen-emulator.lock"
flock -n 8
run --reuse-emulator all
refused "reuse while another run holds the lock"
exec 8>&-

setup reuse-launches
touch "$S/server"
run --reuse-emulator all
[ "$status" = 0 ] || fail "reuse with nothing to reuse: the run failed ($status)"
called "^tests on emulator-5554$" || fail "reuse with nothing to reuse: tests did not run"
called "^adb -s emulator-5554 emu kill$" || fail "reuse with nothing to reuse: left its own emulator running"

setup reuse-phone
touch "$S/server" "$S/qemu" "$S/emulator-5554"
asked=R5CT1234
run --reuse-emulator all
[ "$status" = 0 ] || fail "reuse with a phone's serial set: the run failed ($status)"
called "^tests on emulator-5554$" || fail "reuse with a phone's serial set: tests did not run on the emulator"

setup own-phone
asked=R5CT1234
run all
called "^tests on emulator-5554$" || fail "own emulator with a phone's serial set: tests did not run on the emulator"

setup reuse-chosen
touch "$S/server" "$S/qemu" "$S/emulator-5554" "$S/emulator-5556"
asked=emulator-5556
run --reuse-emulator all
called "^tests on emulator-5556$" || fail "reuse: the chosen emulator was not used"
asked=

result() {
  setup "result-$1"
  printf '%b' "$2" > "$S/result"
  run all
  called "^adb -s emulator-5554 emu kill$" || fail "$1: own emulator not killed"
}
done_line='INSTRUMENTATION_CODE: -1\n'
passed='INSTRUMENTATION_STATUS_CODE: 0\n'
for bad in "failed:${passed}INSTRUMENTATION_STATUS_CODE: -2\n$done_line" "errored:${passed}INSTRUMENTATION_STATUS_CODE: -1\n$done_line" "unfinished:$passed" "crashed:${passed}shortMsg=Process crashed.\n$done_line" "not-started:INSTRUMENTATION_FAILED: x\n" "nothing-passed:$done_line"; do
  result "${bad%%:*}" "${bad#*:}"
  [ "$status" != 0 ] || fail "${bad%%:*}: the run passed"
done
result skipped "${passed}INSTRUMENTATION_STATUS_CODE: -3\nINSTRUMENTATION_STATUS_CODE: -4\n$done_line"
[ "$status" = 0 ] || fail "skipped tests beside passing ones failed the run ($status)"

counts="$tmp/counts"
mkdir -p "$counts/app/build"
count_test() {
  local line code name status=0
  {
    for line in "${@:3}"; do
      code=${line##*:}
      name=${line%:*}
      printf 'INSTRUMENTATION_STATUS: class=Test\nINSTRUMENTATION_STATUS: test=%s\nINSTRUMENTATION_STATUS_CODE: %s\n' "$name" "$code"
    done
    echo "INSTRUMENTATION_CODE: -1"
  } > "$counts/app/build/instrument.txt"
  (cd "$counts" && SELECTORS="$1" python3 "$here/device-tests/count-tests.py") >"$counts/out" 2>&1 || status=$?
  if [ "$status" != "$2" ]; then
    cat "$counts/out" >&2
    echo "Wrong result for $*" >&2
    exit 1
  fi
}
count_test Test 0 pass:1 pass:0 skip:1 skip:-4
count_test Test 1 pass:1 pass:0 other:1
count_test Test 1 pass:1 pass:0 pass:1
count_test Test 1 skip:1 skip:-3
count_test 'Test#one' 1 one:1 one:-4 two:1 two:0
count_test 'Test#one' 0 one:1 one:0 two:1 two:-4

python3 "$here/device-tests/test-required.py"
echo "run-on-emulator: ok"
