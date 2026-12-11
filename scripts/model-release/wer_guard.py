#!/usr/bin/env python3
"""Fails when Android's words-wrong score got worse than the checked-in baseline.

  wer_guard.py compare <wer.txt> <hypotheses.jsonl> <baseline.json> [--listing he-clips.jsonl]
  wer_guard.py write   <wer.txt> <hypotheses.jsonl> <baseline.json> --commit <sha> [--date YYYY-MM-DD] [--listing he-clips.jsonl]

<wer.txt> is what wer.py printed for one model's run over the clips
(android-wer.sh leaves it in android/app/build/wer/<model>-pause0.7-app-he/),
<hypotheses.jsonl> is the same run's raw log lines. "compare" exits 1 when the
fair score rose by MAX_RISE points or more, when a clip of the baseline has no
result, or when the clips are not exactly the clip list (names and audio
checksums, scripts/model-release/test-speech/he-clips.jsonl) or their
normalised reference words are not the baseline's. It prints
every clip that got worse. "write" makes a baseline from a run; see
docs/android-wer-fleurs.md for when that is allowed.
"""
import datetime
import hashlib
import json
import re
import sys
from fractions import Fraction
from pathlib import Path

MAX_RISE = Fraction(2)
CLIP = re.compile(r"^(\S+\.wav):$")
COUNT = re.compile(r"^\s+(fair|literal): (\d+)/(\d+) words wrong$")
CLIP_SET = "scripts/model-release/test-speech/he-clips.jsonl"
LISTING = Path(__file__).parent / "test-speech" / "he-clips.jsonl"


def parse(text):
    clips, current = {}, None
    for line in text.splitlines():
        found = CLIP.match(line)
        if found:
            current = clips.setdefault(found.group(1), {})
            continue
        if current is None:
            continue
        found = COUNT.match(line)
        if found:
            current[found.group(1)] = (int(found.group(2)), int(found.group(3)))
            continue
        key, _, value = line.strip().partition(":")
        if key in ("expected", "heard"):
            current[key] = value.strip()
    return {name: c for name, c in clips.items() if "fair" in c and "literal" in c}


def heard_files(path, model, language):
    files = {}
    for line in Path(path).read_text(encoding="utf-8").splitlines():
        if line.strip():
            hypothesis = json.loads(line)
            if hypothesis["model"] == model and hypothesis["language"] == language:
                files[hypothesis["file"]] = hypothesis["text"]
    return files


def load_listing(path):
    rows = [json.loads(l) for l in Path(path).read_text(encoding="utf-8").splitlines() if l.strip()]
    return {row["file"]: row["sha256"] for row in rows}


def ref_hash(clip):
    return hashlib.sha256(clip.get("expected", "").encode("utf-8")).hexdigest()


def percent(clips, mode):
    words = sum(c[mode][1] for c in clips.values())
    return Fraction(100 * sum(c[mode][0] for c in clips.values()), words) if words else Fraction(0)


def compare(clips, heard, baseline, listing):
    problems, worse = [], []
    wanted = set(baseline["per_clip"])
    for name in sorted(wanted ^ set(listing)):
        problems.append(f"{name}: the baseline and the clip list ({CLIP_SET}) do not hold the same clips")
    for name in sorted(wanted & set(listing)):
        if baseline["per_clip"][name]["audio_sha256"] != listing[name]:
            problems.append(f"{name}: its audio checksum is not the baseline's: the clip changed")
    if problems:
        return problems, worse, None
    for name in sorted(wanted - set(heard)):
        problems.append(f"{name}: the run has no result for it (it never got there or its model was not the baseline's)")
    for name in sorted(wanted - set(clips)):
        problems.append(f"{name}: wer.py scored no line for it")
    for name in sorted(set(clips) - wanted):
        problems.append(f"{name}: scored, but not in the baseline: the clip set changed")
    if problems:
        return problems, worse, None
    for name in sorted(wanted):
        before, words = baseline["per_clip"][name]["fair"]
        now = clips[name]["fair"]
        if ref_hash(clips[name]) != baseline["per_clip"][name]["ref_sha256"]:
            problems.append(f"{name}: its reference words are not the baseline's: the reference changed")
        elif now[1] != words:
            problems.append(f"{name}: {now[1]} reference words, the baseline counted {words}: the references changed")
        elif now[0] > before:
            worse.append(f"{name}: {before} -> {now[0]} of {words} words wrong\n    expected: {clips[name].get('expected', '')}\n    heard:    {clips[name].get('heard', '')}")
    empty = sorted(name for name in wanted if not heard[name].strip())
    if len(empty) > baseline["empty_clips"]:
        problems.append(f"{len(empty)} clips came back with no text (baseline {baseline['empty_clips']}): {', '.join(empty)}")
    rise = percent(clips, "fair") - Fraction(baseline["fair_percent_exact"])
    if not problems and rise >= MAX_RISE:
        problems.append(f"fair words wrong rose {float(rise):.2f} points (limit {float(MAX_RISE):.1f}): {float(Fraction(baseline['fair_percent_exact'])):.2f}% -> {float(percent(clips, 'fair')):.2f}%")
    return problems, worse, rise


def baseline_from(clips, model, commit, date, listing_path=LISTING, empty=0):
    audio = load_listing(listing_path)
    fair, literal = percent(clips, "fair"), percent(clips, "literal")
    return {
        "model": model,
        "language": "he",
        "clip_set": CLIP_SET,
        "clips": len(clips),
        "empty_clips": empty,
        "fair_words": sum(c["fair"][1] for c in clips.values()),
        "fair_percent": round(float(fair), 1),
        "fair_percent_exact": str(fair),
        "literal_percent": round(float(literal), 1),
        "date": date,
        "commit": commit,
        "per_clip": {name: {"fair": list(c["fair"]), "ref_sha256": ref_hash(c), "audio_sha256": audio[name]} for name, c in sorted(clips.items())},
    }


def main(argv):
    if len(argv) < 5 or argv[1] not in ("compare", "write"):
        return __doc__
    clips = parse(Path(argv[2]).read_text(encoding="utf-8"))
    options = dict(zip(argv[5::2], argv[6::2]))
    listing_path = options.get("--listing", LISTING)
    listing = load_listing(listing_path)
    if argv[1] == "write":
        model = options.get("--model", "ggml-ozen-a3-q5_0.bin")
        if "--commit" not in options:
            return "write needs --commit <sha>"
        if set(clips) != set(listing) or set(heard_files(argv[3], model, "he")) != set(listing):
            return f"a baseline needs exactly the {len(listing)} clips of {CLIP_SET}, each with a result for {model}; got {len(clips)} scored"
        result = baseline_from(clips, model, options["--commit"], options.get("--date", datetime.date.today().isoformat()), listing_path, sum(1 for text in heard_files(argv[3], model, "he").values() if not text.strip()))
        Path(argv[4]).write_text(json.dumps(result, indent=1, sort_keys=True) + "\n", encoding="utf-8")
        print(f"baseline written: fair {result['fair_percent']}%, literal {result['literal_percent']}%")
        return 0
    baseline = json.loads(Path(argv[4]).read_text(encoding="utf-8"))
    problems, worse, rise = compare(clips, heard_files(argv[3], baseline["model"], baseline["language"]), baseline, listing)
    if rise is not None:
        print(f"{baseline['model']}: fair {float(percent(clips, 'fair')):.1f}% (baseline {baseline['fair_percent']}% of {baseline['date']}), literal {float(percent(clips, 'literal')):.1f}% (baseline {baseline['literal_percent']}%), change {float(rise):+.2f} points")
    for line in worse:
        print(f"worse: {line}")
    for line in problems:
        print(f"FAIL: {line}")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
