#!/usr/bin/env bash
set -eu
CLIPS_DIR=${OZEN_WER_CLIPS:-$HOME/ozen-wer-clips}
SOURCE_DIR=${OZEN_WER_SOURCE_DIR:-$HOME/ozen-wer-source}
CLIPS_DIR=${CLIPS_DIR%/}
HERE=$(cd "$(dirname "$0")" && pwd)
LISTING=$HERE/../model-release/test-speech/he-clips.jsonl
stamp=$(sha256sum "$LISTING" | cut -d' ' -f1)

if [ -s "$CLIPS_DIR/refs.jsonl" ] && [ "$(cat "$CLIPS_DIR/listing.sha256" 2> /dev/null)" = "$stamp" ] \
  && [ "$(ls "$CLIPS_DIR"/*.wav 2> /dev/null | wc -l)" = "$(grep -c . "$LISTING")" ] \
  && [ "$(grep -c . "$CLIPS_DIR/files.sha256" 2> /dev/null)" = "$(($(grep -c . "$LISTING") + 1))" ] \
  && (cd "$CLIPS_DIR" && sha256sum --check --status files.sha256 2> /dev/null); then
  echo "wer clips: present"
  exit 0
fi
command -v ffmpeg > /dev/null || { echo "ffmpeg is missing: the words-wrong clips cannot be made"; exit 1; }
next="$CLIPS_DIR.next"
rm -rf "$next"
mkdir -p "$next" "$SOURCE_DIR"
FLEURS_CACHE=$SOURCE_DIR bash "$HERE/../model-release/fetch-test-speech.sh" "$next"
echo "$stamp" > "$next/listing.sha256"
(cd "$next" && sha256sum ./*.wav refs.jsonl | sed 's| \./| |' > files.sha256)
rm -rf "$CLIPS_DIR"
mv "$next" "$CLIPS_DIR"
echo "wer clips: made"
