#!/bin/bash
set -u
APP=com.arbelonson.ozen
APK=${1:?usage: release-opens.sh APK [seconds]}
SECONDS_OPEN=${2:-20}
SIGNER=$(ls "${ANDROID_HOME:?}"/build-tools/*/apksigner | sort -V | tail -n 1)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

if ! "$SIGNER" verify "$APK" > /dev/null 2>&1; then
  key=$HOME/.android/debug.keystore
  [ -f "$key" ] || key=${ANDROID_USER_HOME:-$HOME/.android}/debug.keystore
  "$SIGNER" sign --ks "$key" --ks-pass pass:android --out "$work/signed.apk" "$APK" || exit 1
  APK=$work/signed.apk
fi

adb uninstall $APP.test > /dev/null 2>&1
adb uninstall $APP > /dev/null 2>&1
adb install "$APK" || exit 1

opened() {
  adb logcat -c
  adb shell am start -W -n $APP/.MainActivity > /dev/null
  sleep "$SECONDS_OPEN"
  adb logcat -d > "$work/log"
  crash=$(grep -A 40 'FATAL EXCEPTION' "$work/log" | grep AndroidRuntime | cut -c1-300)
  front=$(adb shell dumpsys activity activities | grep -E 'ResumedActivity' | grep -c "$APP/")
  if [ -n "$crash" ] || [ -z "$(adb shell pidof $APP | tr -d '\r')" ] || [ "$front" = 0 ]; then
    echo "FAIL: the release app does not stay open $1" >&2
    echo "$crash" >&2
    exit 1
  fi
  echo "ok: the release app stays open $1"
}

opened "the first time"
adb shell am force-stop $APP
opened "the second time"
adb uninstall $APP > /dev/null 2>&1
