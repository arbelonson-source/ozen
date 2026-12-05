#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "$here/../.." && pwd)"
phone="${1:?android or iphone}"
mixed="$(realpath "${2:?folder of mixed clips}")"
out="$(realpath -m "${3:?result file}")"
case "$phone" in
  android)
    cd "$root/android"
    ./gradlew --no-daemon --max-workers=2 -Dorg.gradle.jvmargs=-Xmx2g -q :core:replaySmokeAlarm -PreplayDir="$mixed" -PreplayOut="$out"
    ;;
  iphone)
    cd "$here/replay-swift"
    swift run -c release SmokeAlarmReplay "$mixed" "$out"
    ;;
  *)
    echo "unknown phone: $phone" >&2
    exit 2
    ;;
esac
