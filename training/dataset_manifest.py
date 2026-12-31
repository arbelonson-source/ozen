"""Writes down exactly what a model was trained on, and stops if any of it is
also in the exam.

    python dataset_manifest.py [--hub hf] [--out manifest.json]

For every set in datasets.json, from the copy download.py left: the revision,
the files, clip counts, hours and reasons for exclusions. Training follows
train_encoder.py. Every readable exam recording is checked against accepted
training clips. The run fails on identical audio file bytes. Re-encoded
copies can go undetected.

Commit the file beside the model it describes. The same revisions give the
same file, so a later run shows whether anything changed.
"""
import argparse, collections, glob, hashlib, io, json, os, sys
import pyarrow.parquet as pq, soundfile as sf

HERE = os.path.dirname(os.path.abspath(__file__))
COLUMNS = ("sentence", "text", "transcript")


def why_left_out(row, words, seconds):
    """What train_encoder.py's reader does to a row, in words."""
    extra = row.get("extra_data") or {}
    for flag in ("skipped", "unintelligible", "foreign_language", "too_long", "multiple_speakers"):
        if extra.get(flag):
            return flag
    if not words(next((row[c] for c in COLUMNS if row.get(c)), "")):
        return "no words"
    if seconds is None:
        return "unreadable sound"
    if not 0.5 < seconds <= 30:
        return "under half a second or over 30 seconds"
    return None


def read_set(folder, pattern, words, *, training):
    files = sorted(glob.glob(os.path.join(folder, pattern)))
    if not files:
        raise SystemExit(f"nothing matches {pattern} in {folder}")
    used, seconds_used, left_out, sounds = 0, 0.0, collections.Counter(), {}
    for path in files:
        for group in pq.ParquetFile(path).iter_batches(batch_size=64):
            for row in group.to_pylist():
                sound = (row.get("audio") or {}).get("bytes") or b""
                try:
                    seconds = sf.info(io.BytesIO(sound)).duration
                except Exception:
                    seconds = None
                if training:
                    reason = why_left_out(row, words, seconds)
                else:
                    reason = "unreadable sound" if seconds is None else None
                if reason:
                    left_out[reason] += 1
                    continue
                used += 1
                seconds_used += seconds
                sounds[hashlib.sha256(sound).hexdigest()] = f"{os.path.basename(path)}, clip {used + sum(left_out.values())}"
    counts = {"parquet_files": len(files), "clips": used, "hours": round(seconds_used / 3600, 2), "left_out": dict(sorted(left_out.items()))}
    return counts, sounds


def snapshot(hub, repo):
    home = os.path.join(hub, "datasets--" + repo.replace("/", "--"))
    found = sorted(glob.glob(os.path.join(home, "snapshots", "*")))
    if not found:
        raise SystemExit(f"{repo} is not in {hub}: run download.py first")
    if len(found) > 1:
        raise SystemExit(f"{repo} has {len(found)} versions in {hub}; training reads them all. Delete the ones not wanted.")
    return found[0]


def manifest(sets, hub, words):
    described, trained, held_out = [], {}, {}
    for item in sets:
        folder = snapshot(hub, item["repo"])
        training = item["use"] == "train"
        counts, sounds = read_set(folder, item["files"], words, training=training)
        described.append({**item, "revision": os.path.basename(folder), **counts})
        (trained if training else held_out).update({sound: f"{item['repo']} ({place})" for sound, place in sounds.items()})
    both = sorted((trained[sound], held_out[sound]) for sound in trained.keys() & held_out.keys())
    hours = sum(item["hours"] for item in described if item["use"] == "train")
    clips = sum(item["clips"] for item in described if item["use"] == "train")
    return {"training": {"clips": clips, "hours": round(hours, 2)}, "sets": described}, both


def main():
    p = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    p.add_argument("--hub", default=os.environ.get("HF_HUB_CACHE", os.path.join(HERE, "hf")))
    p.add_argument("--out", default=os.path.join(HERE, "manifest.json"))
    a = p.parse_args()
    from train_encoder import BIDI, STAMP
    with open(os.path.join(HERE, "datasets.json"), encoding="utf-8") as f:
        sets = json.load(f)["sets"]
    made, both = manifest(sets, a.hub, lambda text: " ".join(STAMP.sub(" ", BIDI.sub("", text)).split()))
    if both:
        for train, exam in both[:20]:
            print(f"{train} is also in the exam: {exam}", file=sys.stderr)
        raise SystemExit(f"{len(both)} training clips are in the exam; no manifest written")
    with open(a.out, "w", encoding="utf-8") as f:
        f.write(json.dumps(made, ensure_ascii=False, indent=1) + "\n")
    print(f"{made['training']['clips']} clips, {made['training']['hours']} hours of training speech: {a.out}")


if __name__ == "__main__":
    main()
