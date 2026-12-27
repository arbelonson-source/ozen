#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "$here/../.." && pwd)"
command="${1:-compare}"
[ $# -gt 0 ] && shift
shared=/srv/nas/Agents/night-shift/ozen/alarm-set
clips="${OZEN_ALARM_SET:-$([ -d "$shared" ] && echo "$shared" || echo "$HOME/ozen-alarm-set")}"
venv="${OZEN_GUARD_VENV:-$HOME/.cache/ozen-sound-guard}"
work="$root/android/core/build/sound-guard"

[ -x "$venv/bin/python" ] || python3 -m venv "$venv"
"$venv/bin/pip" install -q -r "$here/requirements-guard.txt"
"$here/fetch-alarm-set.sh" "$clips"

mkdir -p "$work/mixed"
find "$work" -type f -delete
trap 'find "$work/mixed" -type f -delete' EXIT
"$venv/bin/python" -I "$here/mix-alarm-set.py" "$clips/clips" "$here/alarm-set.tsv" "$work/mixed"
"$venv/bin/python" -I "$here/replay-yamnet.py" "$root/android/app/src/main/assets/yamnet.tflite" \
  "$root/android/app/src/main/assets/yamnet_labels.txt" "$work/mixed" "$work/yamnet.tsv"
(cd "$root/android" && ./gradlew --no-daemon --max-workers=2 -Dorg.gradle.jvmargs=-Xmx2g -q :core:replaySoundAlerts \
  -PreplayDir="$work/mixed" -PreplayScores="$work/yamnet.tsv" -PreplayOut="$work/android.tsv")
"$here/replay-alarm-set.sh" iphone "$work/mixed" "$work/iphone.tsv"

status=0
"$venv/bin/python" -I "$here/sound_guard.py" "$command" "$work/mixed/index.tsv" "$work/android.tsv" "$work/iphone.tsv" \
  "$here/alarm-baseline.tsv" "$@" || status=$?
cp "$work/mixed/index.tsv" "$work/index.tsv"
exit "$status"
