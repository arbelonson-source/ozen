#!/bin/bash
set -u
APP=com.arbelonson.ozen
STALL_MINUTES=${STALL_MINUTES:-20}
POLL_SECONDS=${POLL_SECONDS:-30}
OUT=app/build/instrument.txt
STACKS=app/build/stacks.txt

if [ "$SELECTORS" = all ]; then
  filter="-e package $APP -e notPackage $APP.whisper,$APP.tour"
else
  filter="-e class $SELECTORS"
fi

adb uninstall $APP.test > /dev/null 2>&1
adb uninstall $APP > /dev/null 2>&1
./gradlew -q :app:installDebug :app:installDebugAndroidTest -Pandroid.injected.build.abi=x86_64 || exit $?

MODELS_DIR=${OZEN_MODELS_DIR:-$HOME/ozen-models}
READING_DIR=${OZEN_READING_DIR:-$HOME/ozen-reading}
for model in "${MODELS_DIR%/}"/*.bin; do
  [ -f "$model" ] || continue
  case "$(basename "$model")" in *[!A-Za-z0-9._-]*) echo "skipping a file whose name is not plain letters, digits, dots, dashes or underscores: $model"; continue;; esac
  adb push "$model" /data/local/tmp/ && adb shell "run-as $APP sh -c 'mkdir -p files && cp /data/local/tmp/$(basename "$model") files/' && rm /data/local/tmp/$(basename "$model")" || exit 1
done
if [ -d "$MODELS_DIR/zipformer2-he" ]; then
  adb shell "run-as $APP mkdir -p files/zipformer2-he" || exit 1
  for item in encoder.int8.onnx decoder.int8.onnx joiner.int8.onnx tokens.txt; do
    adb push "$MODELS_DIR/zipformer2-he/$item" /data/local/tmp/ &&
      adb shell "run-as $APP cp /data/local/tmp/$item files/zipformer2-he/ && rm /data/local/tmp/$item" || exit 1
  done
fi
if [ -n "${OZEN_WER_CLIPS:-}" ] && [ -f "${OZEN_WER_CLIPS%/}/refs.jsonl" ]; then
  adb shell "run-as $APP sh -c 'rm -rf files/wer-clips; mkdir -p files/wer-clips'" || exit 1
  for clip in "${OZEN_WER_CLIPS%/}"/*.wav "${OZEN_WER_CLIPS%/}"/refs.jsonl; do
    case "$(basename "$clip")" in *[!A-Za-z0-9._-]*) echo "skipping a file whose name is not plain letters, digits, dots, dashes or underscores: $clip"; continue;; esac
    adb push "$clip" /data/local/tmp/ && adb shell "run-as $APP sh -c 'cp /data/local/tmp/$(basename "$clip") files/wer-clips/' && rm /data/local/tmp/$(basename "$clip")" || exit 1
  done
fi
for clip in "${READING_DIR%/}"/clip.wav "${READING_DIR%/}"/clip.txt; do
  [ -f "$clip" ] || continue
  case "$(basename "$clip")" in *[!A-Za-z0-9._-]*) echo "skipping a file whose name is not plain letters, digits, dots, dashes or underscores: $clip"; continue;; esac
  adb push "$clip" /data/local/tmp/ && adb shell "run-as $APP sh -c 'mkdir -p files/device-test && cp /data/local/tmp/$(basename "$clip") files/device-test/' && rm /data/local/tmp/$(basename "$clip")" || exit 1
done
{ adb shell "run-as $APP ls -l files" || echo "no files were copied into the app"; }
adb logcat -G 64M || echo "::warning::the log buffer stays at its default size, so logcat.txt keeps only the last minutes"
adb logcat -c || echo "::warning::the log could not be cleared, so logcat.txt may hold lines from an earlier run"

dump_stacks() {
  pid=$(timeout 30 adb shell pidof $APP | tr -d '\r' | awk '{print $1}')
  if [ -z "$pid" ]; then
    echo "the app process was not found" > "$STACKS"
    return
  fi
  sent=$(timeout 30 adb shell date +%s | tr -d '\r')
  timeout 30 adb shell run-as $APP kill -3 "$pid"
  sleep 10
  timeout 30 adb root > /dev/null 2>&1
  timeout 30 adb wait-for-device
  trace=$(timeout 30 adb shell 'ls -t /data/anr/* 2>/dev/null | head -n 1' | tr -d '\r')
  if [ -n "$trace" ] && [ "$(timeout 30 adb shell stat -c %Y "$trace" | tr -d '\r')" -lt "${sent:-0}" ] 2>/dev/null; then
    trace=""
  fi
  if [ -n "$trace" ]; then
    timeout 60 adb shell cat "$trace" > "$STACKS" 2>&1
  else
    echo "no thread dump could be taken (SIGQUIT left no trace file)" > "$STACKS"
  fi
  {
    echo
    echo "=== native stacks (debuggerd) ==="
    timeout 120 adb shell debuggerd "$pid" 2>&1
  } >> "$STACKS"
}

for _ in 1 2 3; do
  timeout 30 adb shell am broadcast -a android.intent.action.CLOSE_SYSTEM_DIALOGS > /dev/null 2>&1
  sleep 3
  focus=$(timeout 30 adb shell dumpsys window displays 2> /dev/null | grep -m 1 mCurrentFocus | tr -d '\r' | sed 's/^ *//')
  case "$focus" in *"Not Responding"* | *"Application Error"*) ;; *) break ;; esac
done
echo "Focused window before the tests: ${focus:-unknown}"
case "$focus" in *"Not Responding"* | *"Application Error"*)
  echo "::warning::a system box still holds the screen's focus ($focus), so the tests that read the clipboard will fail for that reason, not the app's" ;;
esac

mkdir -p app/build
rm -f "$STACKS"
timeout "${INSTRUMENT_MINUTES}m" adb shell am instrument -w -r $filter ${INSTRUMENT_ARGS:-} $APP.test/$APP.OzenTestRunner > "$OUT" &
run=$!
stalled=0
last=$(wc -c < "$OUT")
idle=0
stall_limit=$((STALL_MINUTES * 60))
while kill -0 "$run" 2> /dev/null; do
  sleep "$POLL_SECONDS"
  now=$(wc -c < "$OUT")
  if [ "$now" != "$last" ]; then
    last=$now
    idle=0
    continue
  fi
  idle=$((idle + POLL_SECONDS))
  if [ "$idle" -ge "$stall_limit" ] && kill -0 "$run" 2> /dev/null; then
    stalled=1
    dump_stacks
    echo "::error::no test output for $STALL_MINUTES minutes; thread stacks in stacks.txt"
    kill "$run" 2> /dev/null
    break
  fi
done
wait "$run"
status=$?
[ $status = 124 ] && echo "::error::the tests ran past $INSTRUMENT_MINUTES minutes and were stopped"
[ $stalled = 1 ] && [ $status = 0 ] && status=1
mkdir -p app/build/largest-text
adb pull /sdcard/Android/data/$APP/files/largest-text/. app/build/largest-text > /dev/null 2>&1 || true
adb logcat -d > app/build/logcat.txt
exit $status
