#!/usr/bin/env bash
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
work=${WORK:-$HOME/Library/Caches/ozen-real-call}
model=ivrit-ai/whisper-large-v3-turbo-ct2
port=${PORT:-18700}
app=com.arbelonson.ozen.Ozen
run=$work/runs/$(date +%Y%m%d-%H%M%S)
mkdir -p "$run/pictures"

if [ ! -x "$work/venv/bin/python" ]; then
  "${PYTHON:-python3.13}" -m venv "$work/venv" || exit 1
  "$work/venv/bin/pip" install -q --no-cache-dir -r "$root/server/requirements.txt" || exit 1
fi
export HF_HOME=${HF_HOME:-$work/models} PYTHONDONTWRITEBYTECODE=1
"$work/venv/bin/python" -c "from faster_whisper.utils import download_model; download_model('$model')" > "$run/model.log" 2>&1 || { tail -5 "$run/model.log"; exit 1; }

udid=${SIMULATOR:-$(xcrun simctl list devices available -j | jq -r '[.devices|to_entries[]|select(.key|test("iOS-[0-9]+-[0-9]+$"))|{v:(.key|capture("iOS-(?<a>[0-9]+)-(?<b>[0-9]+)$")|(.a|tonumber)*1000+(.b|tonumber)),d:[.value[]|select(.name|test("^iPhone (?!Duo)"))]}|select(.d|length>0)]|sort_by(.v)|last|.d[0].udid')}
[ -n "$udid" ] && [ "$udid" != null ] || { echo "no iPhone simulator"; exit 1; }
xcode=(-project "$root/Ozen.xcodeproj" -scheme OzenUITests -destination "platform=iOS Simulator,id=$udid"
  -derivedDataPath "${DERIVED:-$work/build}" ${PACKAGES:+-clonedSourcePackagesDirPath "$PACKAGES"}
  ${SETTINGS:-})
if [ -z "${SKIP_BUILD:-}" ]; then
  (cd "$root" && xcodegen generate > /dev/null) || exit 1
  xcodebuild build-for-testing "${xcode[@]}" > "$run/build.log" 2>&1 || { grep -E 'error:' "$run/build.log" | sort -u | head -20; exit 1; }
fi

home=
finish() {
  [ -n "$home" ] && kill "$home" 2> /dev/null && wait "$home" 2> /dev/null
  [ "${was_on:-1}" -eq 0 ] && xcrun simctl shutdown "$udid" 2> /dev/null
  [ -n "${CLEAN:-}" ] && rm -r "$work/venv" "$work/models" "$work/build" 2> /dev/null
}
trap finish EXIT
[ -n "${KEEP_APP:-}" ] || rm -rf "$work/home"
HF_HUB_OFFLINE=1 "$work/venv/bin/python" "$here/home.py" --work "$run" --home "$work/home" --clips "${CLIPS:-$root/scripts/model-release/clips}" --port "$port" --model "$model" --device "${DEVICE:-cpu}" > "$run/home.log" 2>&1 &
home=$!
for _ in $(seq 180); do grep -q '^ready' "$run/home.log" && break; kill -0 "$home" 2> /dev/null || break; sleep 1; done
grep -q '^ready' "$run/home.log" || { cat "$run/home.log"; exit 1; }

was_on=$(xcrun simctl list devices | grep "$udid" | grep -c Booted)
xcrun simctl bootstatus "$udid" -b > /dev/null 2>&1
if [ -z "${KEEP_APP:-}" ]; then
  xcrun simctl uninstall "$udid" "$app"
  xcrun simctl privacy "$udid" reset all "$app" 2> /dev/null
fi
only=()
for test in "$@"; do only+=("-only-testing:OzenUITests/RealCallUITests/$test"); done
if [ ${#only[@]} -eq 0 ]; then
  only=("-only-testing:OzenUITests/RealCallUITests")
  [ -n "${LONG:-}" ] || only+=("-skip-testing:OzenUITests/RealCallUITests/test12_AFifteenMinuteCall")
fi
TEST_RUNNER_OZEN_REAL_CALL_MINUTES="${MINUTES:-15}" TEST_RUNNER_OZEN_REAL_CALL="http://127.0.0.1:$port" \
  TEST_RUNNER_OZEN_REAL_CALL_PICTURES="$run/pictures" \
  xcodebuild test-without-building "${xcode[@]}" -testLanguage he -testRegion IL "${only[@]}" \
  -resultBundlePath "$run/recording.xcresult" -collect-test-diagnostics never -parallel-testing-enabled NO > "$run/tests.log" 2>&1
result=$?
grep -E "Test Case .*(passed|failed|skipped)|error:" "$run/tests.log" | sed "s#$root/##" | cut -c1-400
"$work/venv/bin/python" "$here/report.py" "$run" "${CLIPS:-$root/scripts/model-release/clips}" || [ $result -ne 0 ] || result=1
echo "everything from this run: $run"
exit $result
