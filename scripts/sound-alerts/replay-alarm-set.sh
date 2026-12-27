#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "$here/../.." && pwd)"
phone="${1:?android or iphone}"
detector="${4:-smoke}"
mixed="$(realpath "${2:?folder of mixed clips}")"
out="$(realpath -m "${3:?result file}")"
case "$phone" in
  android)
    cd "$root/android"
    task=replaySmokeAlarm
    [ "$detector" = monoxide ] && task=replayCarbonMonoxide
    ./gradlew --no-daemon --max-workers=2 -Dorg.gradle.jvmargs=-Xmx2g -q ":core:$task" -PreplayDir="$mixed" -PreplayOut="$out"
    ;;
  iphone)
    cd "$here/replay-swift"
    swift run -c release SmokeAlarmReplay "$mixed" "$out" "$detector"
    ;;
  *)
    echo "unknown phone: $phone" >&2
    exit 2
    ;;
esac
