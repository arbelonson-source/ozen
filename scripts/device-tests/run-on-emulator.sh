#!/usr/bin/env bash
set -u
usage="usage: run-on-emulator.sh [--reuse-emulator] <classes|all> [minutes]"
reuse=
if [ "${1:-}" = --reuse-emulator ]; then reuse=1; shift; fi
SELECTORS=${1:?$usage}
SELECTORS=$(printf '%s' "$SELECTORS" | tr -d ' ')
export SELECTORS INSTRUMENT_MINUTES=${2:-35}
PORT=5554
emu=
started_adb=

refuse() { echo "emulator already in use by another job: $1. Nothing was started or stopped. Wait for that job to end, or, if no other run of this script is going, pass --reuse-emulator to run on the running emulator."; exit 3; }
running() { pgrep -f '[e]mulator/qemu/|[e]mulator .*-avd ' > /dev/null 2>&1; }
attached() { adb devices 2> /dev/null | awk '$1 ~ /^emulator-/ { print $1 }'; }
mine() { ss -ltnpH "( sport = :$PORT )" 2> /dev/null | grep -q "pid=$emu,"; }

stop() {
  own=
  if [ -n "$emu" ] && kill -0 "$emu" 2> /dev/null; then
    if mine; then
      own=$ANDROID_SERIAL
      adb -s "$own" emu kill > /dev/null 2>&1
    else
      kill "$emu" 2> /dev/null
    fi
    for _ in $(seq 30); do kill -0 "$emu" 2> /dev/null || break; sleep 2; done
    kill "$emu" 2> /dev/null
  fi
  if [ -n "$started_adb" ] && ! running && ! attached | grep -qvx "$own"; then
    adb kill-server > /dev/null 2>&1
  fi
}

cd "$(dirname "$0")/../../android" || exit 2
mkdir -p app/build

exec 9> "${OZEN_EMULATOR_LOCK:-$HOME/.ozen-emulator.lock}"
flock -n 9 || refuse "another device-test run holds the lock"
[ -n "$reuse" ] || ! running || refuse "an emulator process is running"

trap stop EXIT
adb start-server > app/build/adb-start.log 2>&1 9>&-
grep -q 'daemon started' app/build/adb-start.log && started_adb=1
[ -n "$reuse" ] || [ -z "$(attached)" ] || refuse "$(attached | tr '\n' ' ')is attached"

started=$(date +%s)
./gradlew --no-daemon -q :app:assembleDebug :app:assembleDebugAndroidTest -Pandroid.injected.build.abi=x86_64 9>&- || exit $?
echo "== built in $(( $(date +%s) - started )) s"

found=$(attached)
if [ -n "$reuse" ] && [ -n "$found" ]; then
  printf '%s\n' "$found" | grep -qx "${ANDROID_SERIAL:-}" || ANDROID_SERIAL=$(printf '%s\n' "$found" | head -n 1)
  export ANDROID_SERIAL
  echo "== reusing $ANDROID_SERIAL; it is left running"
else
  [ -z "$found" ] && ! running || refuse "another job took it"
  export ANDROID_SERIAL=emulator-$PORT
  emulator -avd ozen-test -port $PORT -no-snapshot-save -no-window -gpu swiftshader_indirect -noaudio -no-boot-anim -camera-back none > app/build/emulator.log 2>&1 < /dev/null 9>&- &
  emu=$!
fi

booted=
for _ in $(seq 150); do
  [ -z "$emu" ] || kill -0 "$emu" 2> /dev/null || break
  { [ -z "$emu" ] || mine; } && [ "$(timeout 10 adb shell getprop sys.boot_completed 2> /dev/null | tr -d '\r')" = 1 ] && { booted=1; break; }
  sleep 2
done
[ -n "$booted" ] || { echo "the emulator did not boot"; tail -20 app/build/emulator.log; exit 1; }
for s in window_animation_scale transition_animation_scale animator_duration_scale; do
  adb shell settings put global "$s" 0.0
done
adb shell input keyevent 82
echo "== emulator up at $(( $(date +%s) - started )) s"
bash ../scripts/device-tests/run-instrument.sh 9>&-
rc=$?
out=app/build/instrument.txt
echo "== device tests: $(grep -c '^INSTRUMENTATION_STATUS_CODE: 0' "$out") passed, $(grep -c -E '^INSTRUMENTATION_STATUS_CODE: -[12]$' "$out") failed, $(grep -c -E '^INSTRUMENTATION_STATUS_CODE: -[34]$' "$out") skipped, exit $rc, $(( $(date +%s) - started )) s in all"
grep -E '^(OK \(|Tests run|FAILURES|INSTRUMENTATION_FAILED)' "$out"
bash ../scripts/device-tests/check-instrument.sh "$out" skips-allowed || { [ $rc != 0 ] || rc=1; }
exit $rc
