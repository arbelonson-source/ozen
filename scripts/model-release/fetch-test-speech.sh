#!/usr/bin/env bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
listing=$here/test-speech/he-clips.jsonl
folder=he
languages=he
if [ "${1:-}" = --other ]; then
  shift
  listing=$here/test-speech/other-clips.jsonl
  folder=other
  languages="am ar de en es fr hi pt ru uk zh"
fi
out=${1:-/srv/nas/Agents/night-shift/ozen/test-speech/$folder}
mkdir -p "$out"
for language in $languages; do
  case $language in
    he) config=he_il ;; am) config=am_et ;; ar) config=ar_eg ;; de) config=de_de ;; en) config=en_us ;; es) config=es_419 ;;
    fr) config=fr_fr ;; hi) config=hi_in ;; pt) config=pt_br ;; ru) config=ru_ru ;; uk) config=uk_ua ;; zh) config=cmn_hans_cn ;;
  esac
  cache=$out/../raw-$language
  [ "$language" != he ] || cache=${FLEURS_CACHE:-$cache}
  mkdir -p "$cache"
  if [ ! -s "$cache/test.tar.gz" ]; then
    curl -fL --retry 3 -o "$cache/test.tar.gz.part" "https://huggingface.co/datasets/google/fleurs/resolve/main/data/$config/audio/test.tar.gz"
    mv "$cache/test.tar.gz.part" "$cache/test.tar.gz"
  fi
done
python3 -I - "$listing" "$out" "${FLEURS_CACHE:-}" <<'PY'
import hashlib, json, subprocess, sys, tarfile
from pathlib import Path

listing, out, hebrew_cache = Path(sys.argv[1]), Path(sys.argv[2]), sys.argv[3]
clips = [json.loads(l) for l in listing.read_text(encoding="utf-8").splitlines() if l.strip()]
configs = {"he": "he_il", "am": "am_et", "ar": "ar_eg", "de": "de_de", "en": "en_us", "es": "es_419", "fr": "fr_fr",
           "hi": "hi_in", "pt": "pt_br", "ru": "ru_ru", "uk": "uk_ua", "zh": "cmn_hans_cn"}
raw = out / "source"
raw.mkdir(exist_ok=True)
for language in sorted({c.get("language", "he") for c in clips}):
    wanted = {c["source"] for c in clips if c.get("language", "he") == language}
    cache = Path(hebrew_cache) if language == "he" and hebrew_cache else out / ".." / f"raw-{language}"
    with tarfile.open(cache / "test.tar.gz") as tar:
        for member in tar:
            name = Path(member.name).name
            if name in wanted and member.isfile():
                (raw / name).write_bytes(tar.extractfile(member).read())
refs, manifest = [], []
for c in clips:
    language = c.get("language", "he")
    source = raw / c["source"]
    if not source.exists():
        raise SystemExit(f"{c['source']} is not in the FLEURS archive")
    digest = hashlib.sha256(source.read_bytes()).hexdigest()
    if digest != c["sha256"]:
        raise SystemExit(f"{c['source']}: checksum {digest} does not match {c['sha256']}")
    subprocess.run(["ffmpeg", "-nostdin", "-loglevel", "error", "-y", "-i", str(source),
                    "-ar", "16000", "-ac", "1", "-c:a", "pcm_s16le", str(out / c["file"])], check=True)
    named = {"language": c["language"]} if "language" in c else {}
    refs.append({"file": c["file"], **named, "ref": c["ref"], "seconds": c["seconds"]})
    manifest.append({"file": c["file"], "source": c["source"], "sha256": c["sha256"], "speaker": c["speaker"],
                     "licence": "CC-BY-4.0",
                     "attribution": f"Google FLEURS (Conneau et al., 2022), {configs[language]} test split, recording {c['source']}"})
(out / "refs.jsonl").write_text("".join(json.dumps(r, ensure_ascii=False) + "\n" for r in refs), encoding="utf-8")
(out / "manifest.json").write_text(json.dumps(manifest, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
print(f"{len(clips)} clips, {sum(c['seconds'] for c in clips) / 60:.1f} minutes in {out}")
PY
