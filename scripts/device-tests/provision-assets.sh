#!/usr/bin/env bash
set -eu
MODELS_DIR=${OZEN_MODELS_DIR:-$HOME/ozen-models}
READING_DIR=${OZEN_READING_DIR:-$HOME/ozen-reading}
SOURCE_DIR=${OZEN_READING_SOURCE_DIR:-$HOME/ozen-reading-source}
MODELS_DIR=${MODELS_DIR%/}
READING_DIR=${READING_DIR%/}
HERE=$(cd "$(dirname "$0")" && pwd)

MODELS=(
  ggml-base-q5_1.bin
  https://huggingface.co/ggerganov/whisper.cpp/resolve/5359861c739e955e79d9a303bcbc70fb988958b1/ggml-base-q5_1.bin
  422f1ae452ade6f30a004d7e5c6a43195e4433bc370bf23fac9cc591f01a8898
  ggml-small-q5_1.bin
  https://huggingface.co/ggerganov/whisper.cpp/resolve/5359861c739e955e79d9a303bcbc70fb988958b1/ggml-small-q5_1.bin
  ae85e4a935d7a567bd102fe55afc16bb595bdb618e11b2fc7591bc08120411bb
  ggml-ozen-a3-q5_0.bin
  https://github.com/arbelonson-source/ozen-models/releases/download/model-ozen-turbo-hebrew-a3-ggml-q5_0-1/ggml-ozen-a3-q5_0.bin
  c74b66691f8f97b4a38d43b5d8ee4ec1b32b3951a99520250f36883822c910af
)
READING=(
  https://archive.org/download/in_winter_ol_librivox/inwinter_01_brenner_64kb.mp3
  f05c7e091a6b32290a545802f6bc4222664812e417bbf030300954a4a0195f7e
  38.6
  102.6
)

mkdir -p "$MODELS_DIR"
set -- "${MODELS[@]}"
while [ $# -ge 3 ]; do
  file="$MODELS_DIR/$1"
  if echo "$3  $file" | sha256sum --check --status 2> /dev/null; then
    echo "$1: present, checksum OK"
  else
    part="$file.part"
    curl --fail --location --silent --show-error --retry 3 -o "$part" "$2" || { rm -f "$part"; exit 1; }
    echo "$3  $part" | sha256sum --check --status || { echo "$1: checksum differs"; rm -f "$part"; exit 1; }
    mv "$part" "$file"
    echo "$1: downloaded, checksum OK"
  fi
  shift 3
done

set -- "${READING[@]}"
if [ -s "$READING_DIR/clip.wav" ] && cmp -s "$HERE/../device-test-reading/there.txt" "$READING_DIR/clip.txt"; then
  echo "reading: present"
  exit 0
fi
mkdir -p "$SOURCE_DIR"
mp3="$SOURCE_DIR/reading.mp3"
if ! echo "$2  $mp3" | sha256sum --check --status 2> /dev/null; then
  if ! curl --fail --location --silent --show-error --retry 3 -o "$mp3" "$1"; then
    echo "::warning::archive.org did not answer, so the tests that caption a recording are skipped"
    exit 0
  fi
  echo "$2  $mp3" | sha256sum --check --status || { echo "reading: checksum differs"; exit 1; }
fi
if ! command -v ffmpeg > /dev/null; then
  echo "::warning::ffmpeg is missing, so the tests that caption a recording are skipped"
  exit 0
fi
next="$READING_DIR.next"
rm -rf "$next"
mkdir -p "$next"
ffmpeg -v error -y -i "$mp3" -ss "$3" -to "$4" -ac 1 -ar 16000 -c:a pcm_s16le "$next/clip.wav" || exit 1
cp "$HERE/../device-test-reading/there.txt" "$next/clip.txt"
rm -rf "$READING_DIR"
mv "$next" "$READING_DIR"
echo "reading: made"
ls -l "$READING_DIR"
