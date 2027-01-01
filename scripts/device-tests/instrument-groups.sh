#!/bin/bash
set -eu
app=com.arbelonson.ozen
run() {
  adb shell am instrument -w -r "$@" ${INSTRUMENT_ARGS:-} "$app.test/$app.OzenTestRunner"
}
case "$SELECTORS" in
  all|required)
    run -e class "$app.StartupWaitDeviceTest"
    run -e class "$app.whisper.ModelFileLoaderDeviceTest,$app.whisper.WhisperCppDeviceTest"
    if [ "$SELECTORS" = all ]; then
      run -e package "$app" -e notPackage "$app.whisper,$app.tour" -e notClass "$app.StartupWaitDeviceTest"
    fi ;;
  *) run -e class "$SELECTORS" ;;
esac
