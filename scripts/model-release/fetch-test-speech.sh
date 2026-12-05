#!/usr/bin/env bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
out=${1:-/srv/nas/Agents/night-shift/ozen/test-speech/he}
cache=${FLEURS_CACHE:-$out/../raw-he}
url=https://huggingface.co/datasets/google/fleurs/resolve/main/data/he_il/audio/test.tar.gz
mkdir -p "$out" "$cache"
if [ ! -s "$cache/test.tar.gz" ]; then
  curl -fL --retry 3 -o "$cache/test.tar.gz.part" "$url"
  mv "$cache/test.tar.gz.part" "$cache/test.tar.gz"
fi
python3 -I - "$here/test-speech/he-clips.jsonl" "$cache" "$out" <<'PY'
import hashlib, json, subprocess, sys, tarfile
from pathlib import Path

listing, cache, out = Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3])
clips = [json.loads(l) for l in listing.read_text(encoding="utf-8").splitlines() if l.strip()]
wanted = {c["source"]: c for c in clips}
raw = out / "source"
raw.mkdir(exist_ok=True)
with tarfile.open(cache / "test.tar.gz") as tar:
    for member in tar:
        name = Path(member.name).name
        if name in wanted and member.isfile():
            (raw / name).write_bytes(tar.extractfile(member).read())
refs, manifest = [], []
for c in clips:
    source = raw / c["source"]
    if not source.exists():
        raise SystemExit(f"{c['source']} is not in the FLEURS archive")
    digest = hashlib.sha256(source.read_bytes()).hexdigest()
    if digest != c["sha256"]:
        raise SystemExit(f"{c['source']}: checksum {digest} does not match {c['sha256']}")
    subprocess.run(["ffmpeg", "-nostdin", "-loglevel", "error", "-y", "-i", str(source),
                    "-ar", "16000", "-ac", "1", "-c:a", "pcm_s16le", str(out / c["file"])], check=True)
    refs.append({"file": c["file"], "ref": c["ref"], "seconds": c["seconds"]})
    manifest.append({"file": c["file"], "source": c["source"], "sha256": c["sha256"], "speaker": c["speaker"],
                     "licence": "CC-BY-4.0",
                     "attribution": "Google FLEURS (Conneau et al., 2022), he_il test split, recording " + c["source"]})
(out / "refs.jsonl").write_text("".join(json.dumps(r, ensure_ascii=False) + "\n" for r in refs), encoding="utf-8")
(out / "manifest.json").write_text(json.dumps(manifest, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
print(f"{len(clips)} clips, {sum(c['seconds'] for c in clips) / 60:.1f} minutes in {out}")
PY
