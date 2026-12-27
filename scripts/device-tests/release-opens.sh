#!/bin/bash
set -u
APP=com.arbelonson.ozen
APK=${1:?usage: release-opens.sh APK [seconds] [older APK to update from]}
SECONDS_OPEN=${2:-20}
OLDER=${3:-}
SIGNER=$(ls "${ANDROID_HOME:?}"/build-tools/*/apksigner | sort -V | tail -n 1)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

if ! "$SIGNER" verify "$APK" > /dev/null 2>&1; then
  key=$HOME/.android/debug.keystore
  [ -f "$key" ] || key=${ANDROID_USER_HOME:-$HOME/.android}/debug.keystore
  "$SIGNER" sign --ks "$key" --ks-pass pass:android --out "$work/signed.apk" "$APK" || exit 1
  APK=$work/signed.apk
fi

opened() {
  adb logcat -c
  adb shell am start -W -n $APP/.MainActivity > /dev/null
  sleep "$SECONDS_OPEN"
  adb shell input keyevent KEYCODE_SHIFT_LEFT
  sleep 7
  adb logcat -d > "$work/log"
  crash=$(grep -A 14 -E "Process: $APP,|ANR in $APP( |$)|>>> $APP <<<" "$work/log" | cut -c1-300 | head -n 30)
  front=$(adb shell dumpsys activity activities | grep -E 'ResumedActivity' | grep -c "$APP/")
  if [ -n "$crash" ] || [ -z "$(adb shell pidof $APP | tr -d '\r')" ] || [ "$front" = 0 ]; then
    echo "FAIL: the release app does not stay open $1" >&2
    echo "$crash" >&2
    exit 1
  fi
  echo "ok: the release app stays open $1"
}

adb uninstall $APP.test > /dev/null 2>&1
adb uninstall $APP > /dev/null 2>&1
if [ -n "$OLDER" ]; then
  adb install "$OLDER" || exit 1
  adb install -r "$APK" || { echo "FAIL: it does not install over the older version" >&2; exit 1; }
  opened "after the update"
  adb uninstall $APP > /dev/null 2>&1
fi
adb install "$APK" || exit 1
opened "the first time"
adb shell am force-stop $APP
opened "the second time"
adb uninstall $APP > /dev/null 2>&1
