#!/usr/bin/env bash
# Word error rate of Android's on-device speech engine, one command end to end.
# Run from a checkout on a machine with the emulator (a builder laptop):
#   /home/shrek/ozen-tools/env bash scripts/model-release/android-wer.sh [minutes]
# From anywhere else:
#   ~/.claude/night-shift/remote.sh -H builder-24gb -g android/app/build/wer-table.txt -- \
#     /home/shrek/ozen-tools/env bash scripts/model-release/android-wer.sh
# It puts the Base, Small and Ozen Hebrew models in ~/ozen-models (checksummed),
# runs WerBaselineDeviceTest, which feeds every clip of scripts/model-release/clips
# through the whole engine (voice check, finished-line pass, result filter) as live
# captions do, takes the hypotheses back out of the log, scores them with wer.py and
# prints model x language. With OZEN_WER_CLIPS (a folder of wav clips and their
# refs.jsonl), name the tests in WER_TESTS or give the minutes. A reference may
# name its "language" (default he); the table has one row per language. Turbo is
# downloaded only when WER_TESTS names a turbo test, and the 1.6 GB ivrit.ai file
# only when it names an ivrit test: point OZEN_MODELS_DIR away from ~/ozen-models
# then, or every later device test pushes them too. A test that names the ivrit.ai
# file and leaves no transcripts fails the run instead of being skipped.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
MODELS_DIR=${OZEN_MODELS_DIR:-$HOME/ozen-models}
MINUTES=${1:-90}
TESTS=${WER_TESTS:-com.arbelonson.ozen.whisper.WerBaselineDeviceTest}
REFS=$HERE/clips/refs.jsonl
if [ -n "${OZEN_WER_CLIPS:-}" ]; then
  OZEN_WER_CLIPS=$(cd "$OZEN_WER_CLIPS" && pwd) || exit 2
  export OZEN_WER_CLIPS
  REFS=$OZEN_WER_CLIPS/refs.jsonl
  [ -n "${WER_TESTS:-}" ] || [ $# -gt 0 ] || {
    echo "every test over the clips in OZEN_WER_CLIPS would take hours and be cut off at $MINUTES minutes: name the tests in WER_TESTS (about 30 minutes each for 36 clips) or give the minutes"
    exit 2
  }
fi
BUILD=$ROOT/android/app/build
OUT=$BUILD/wer
RELEASE=https://huggingface.co/ggerganov/whisper.cpp/resolve/5359861c739e955e79d9a303bcbc70fb988958b1

MODELS=(
  ggml-base-q5_1.bin "$RELEASE/ggml-base-q5_1.bin" 422f1ae452ade6f30a004d7e5c6a43195e4433bc370bf23fac9cc591f01a8898
  ggml-small-q5_1.bin "$RELEASE/ggml-small-q5_1.bin" ae85e4a935d7a567bd102fe55afc16bb595bdb618e11b2fc7591bc08120411bb
  ggml-ozen-a3-q5_0.bin https://github.com/arbelonson-source/ozen-models/releases/download/model-ozen-turbo-hebrew-a3-ggml-q5_0-1/ggml-ozen-a3-q5_0.bin c74b66691f8f97b4a38d43b5d8ee4ec1b32b3951a99520250f36883822c910af
)

case "${TESTS,,}" in
  *turbo*) MODELS+=(ggml-large-v3-turbo-q5_0.bin "$RELEASE/ggml-large-v3-turbo-q5_0.bin" 394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2) ;;
esac
case "${TESTS,,}" in
  *ivrit*) MODELS+=(ggml-ivrit-large-v3-turbo.bin https://huggingface.co/ivrit-ai/whisper-large-v3-turbo-ggml/resolve/2130c78e4a9cb4914cc4df91a1c3031407789705/ggml-model.bin c8090411113357097bfafc2b8e228ec1639fa7f5fe4ecb5d054ac0ccef8641b1) ;;
esac
required=()
for pair in ivrit:ggml-ivrit-large-v3-turbo.bin; do
  case "${TESTS,,}" in *"${pair%%:*}"*) required+=("${pair#*:}") ;; esac
done

mkdir -p "$MODELS_DIR"
set -- "${MODELS[@]}"
while [ $# -ge 3 ]; do
  file="$MODELS_DIR/$1"
  if echo "$3  $file" | sha256sum --check --status 2> /dev/null; then
    echo "$1: present, checksum OK"
  else
    curl --fail --location --silent --show-error --retry 3 -o "$file.part" "$2" || { rm -f "$file.part"; exit 1; }
    echo "$3  $file.part" | sha256sum --check --status || { echo "$1: checksum differs"; rm -f "$file.part"; exit 1; }
    mv "$file.part" "$file"
    echo "$1: downloaded, checksum OK"
  fi
  shift 3
done

cd "$ROOT" || exit 2
rm -f "$BUILD/logcat.txt" "$BUILD/instrument.txt"
started=$(date +%s)
if [ -n "${OZEN_DEVICE_TEST:-}" ]; then
  $OZEN_DEVICE_TEST "$TESTS" "$MINUTES"
else
  /home/shrek/ozen-tools/env bash "$ROOT/scripts/device-tests/run-on-emulator.sh" "$TESTS" "$MINUTES"
fi
status=$?
echo "== device run took $(( $(date +%s) - started )) s, exit $status"

rm -rf "$OUT"
mkdir -p "$OUT"
{
  grep -h ' OzenWer *: {' "$BUILD/logcat.txt" 2> /dev/null | sed 's/^.* OzenWer *: //'
  grep -h '^INSTRUMENTATION_STATUS: ozenwer={' "$BUILD/instrument.txt" 2> /dev/null | sed 's/^INSTRUMENTATION_STATUS: ozenwer=//' | tr -d '\r'
} | awk '!seen[$0]++' > "$OUT/hypotheses.jsonl"
[ -s "$OUT/hypotheses.jsonl" ] || { echo "no hypotheses in the log (exit $status)"; exit 1; }

grep -h ' OzenWerTok *: {' "$BUILD/logcat.txt" 2> /dev/null | sed 's/^.* OzenWerTok *: //' > "$OUT/tokens.jsonl"
[ $status = 0 ] || { echo "the device run failed (exit $status): not scoring it"; exit $status; }

expected=()
set -- "${MODELS[@]}"
while [ $# -ge 3 ]; do expected+=("$1"); shift 3; done

WER_REQUIRED="${required[*]:-}" python3 -I - "$OUT" "$HERE" "$REFS" "${expected[@]}" << 'PY' | tee "$BUILD/wer-table.txt"
import json, os, subprocess, sys
from pathlib import Path

out, here, refs_path = Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3])
rows = {}
for line in (out / "hypotheses.jsonl").read_text().splitlines():
    h = json.loads(line)
    rows.setdefault((h["model"], h["language"], h.get("pause", 0.7), h.get("variant", "app")), {})[h["file"]] = h["text"]
refs = [json.loads(l) for l in refs_path.read_text(encoding="utf-8").splitlines() if l.strip()]
missing = sorted(set(sys.argv[4:]) - {key[0] for key in rows})
lost = sorted(set(os.environ.get("WER_REQUIRED", "").split()) - {key[0] for key in rows})
if lost:
    sys.exit(f"no hypotheses for {lost}: the model was named in WER_TESTS but its test did not run (skipped or missing file)")
if missing and len(sys.argv) > 4 and not os.environ.get("WER_TESTS"):
    sys.exit(f"no hypotheses for {missing}: its device test did not run")
print("| model | variant | language | pause s | fair WER | fair words | literal WER | literal words | numbers WER | numbers words | clips | empty |")
print("|---|---|---|---|---|---|---|---|---|---|---|---|")
for (model, language, pause, variant), heard in sorted(rows.items()):
    folder = out / f"{model.removesuffix('.bin')}-pause{pause}-{variant}-{language}"
    folder.mkdir()
    for ref in [r for r in refs if r.get("language", "he") == language]:
        (folder / (Path(ref["file"]).stem + ".json")).write_text(json.dumps({"text": heard.get(ref["file"], "")}, ensure_ascii=False))
    spoken = [ref for ref in refs if ref.get("language", "he") == language]
    done = sum(1 for ref in spoken if ref["file"] in heard)
    empty = sum(1 for ref in spoken if ref["file"] in heard and not heard[ref["file"]])
    asked = folder / "refs.jsonl"
    asked.write_text("".join(json.dumps(ref, ensure_ascii=False) + "\n" for ref in spoken), encoding="utf-8")
    run = subprocess.run([sys.executable, "-I", str(here / "wer.py"), str(folder), "1000", "--refs", str(asked)], capture_output=True, text=True)
    (folder / "wer.txt").write_text(run.stdout)
    totals = {}
    for l in run.stdout.splitlines():
        if l.startswith("total:"):
            parts = l.split()
            totals[parts[-1].strip("()")] = (parts[1], parts[3])
    if set(totals) != {"fair", "literal", "numbers"}:
        sys.exit(f"wer.py gave no fair, literal and numbers totals for {model}: {run.stdout}{run.stderr}")
    print(f"| {model} | {variant} | {language} | {pause} | {totals['fair'][0]} | {totals['fair'][1]} | {totals['literal'][0]} | {totals['literal'][1]} | {totals['numbers'][0]} | {totals['numbers'][1]} | {done} of {len(spoken)} | {empty} |")
PY
scored=("${PIPESTATUS[@]}")
[ "${scored[1]}" = 0 ] || { echo "writing wer-table.txt failed (exit ${scored[1]})"; exit "${scored[1]}"; }
scored=${scored[0]}
[ "$scored" = 0 ] || { echo "scoring failed (exit $scored)"; exit "$scored"; }
