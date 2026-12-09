#!/usr/bin/env python3
"""Fails when Android's words-wrong score got worse than the checked-in baseline.

  wer_guard.py compare <wer.txt> <hypotheses.jsonl> <baseline.json>
  wer_guard.py write   <wer.txt> <hypotheses.jsonl> <baseline.json> --commit <sha> [--date YYYY-MM-DD]

<wer.txt> is what wer.py printed for one model's run over the clips
(android-wer.sh leaves it in android/app/build/wer/<model>-pause0.7-app-he/),
<hypotheses.jsonl> is the same run's raw log lines. "compare" exits 1 when the
fair score rose by MAX_RISE points or more, when a clip of the baseline has no
result, or when the clips or their words are not the baseline's. It prints
every clip that got worse. "write" makes a baseline from a run; see
docs/android-wer-fleurs.md for when that is allowed.
"""
import datetime
import json
import re
import sys
from fractions import Fraction
from pathlib import Path

MAX_RISE = Fraction(2)
CLIP = re.compile(r"^(\S+\.wav):$")
COUNT = re.compile(r"^\s+(fair|literal): (\d+)/(\d+) words wrong$")
CLIP_SET = "scripts/model-release/test-speech/he-clips.jsonl"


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
    files = set()
    for line in Path(path).read_text(encoding="utf-8").splitlines():
        if line.strip():
            hypothesis = json.loads(line)
            if hypothesis["model"] == model and hypothesis["language"] == language:
                files.add(hypothesis["file"])
    return files


def percent(clips, mode):
    words = sum(c[mode][1] for c in clips.values())
    return Fraction(100 * sum(c[mode][0] for c in clips.values()), words) if words else Fraction(0)


def compare(clips, heard, baseline):
    problems, worse = [], []
    wanted = set(baseline["per_clip"])
    for name in sorted(wanted - heard):
        problems.append(f"{name}: the run has no result for it (it never got there or its model was not the baseline's)")
    for name in sorted(wanted - set(clips)):
        problems.append(f"{name}: wer.py scored no line for it")
    for name in sorted(set(clips) - wanted):
        problems.append(f"{name}: scored, but not in the baseline: the clip set changed")
    if problems:
        return problems, worse, None
    for name in sorted(wanted):
        before, words = baseline["per_clip"][name]
        now = clips[name]["fair"]
        if now[1] != words:
            problems.append(f"{name}: {now[1]} reference words, the baseline counted {words}: the references changed")
        elif now[0] > before:
            worse.append(f"{name}: {before} -> {now[0]} of {words} words wrong\n    expected: {clips[name].get('expected', '')}\n    heard:    {clips[name].get('heard', '')}")
    rise = percent(clips, "fair") - Fraction(baseline["fair_percent_exact"])
    if not problems and rise >= MAX_RISE:
        problems.append(f"fair words wrong rose {float(rise):.2f} points (limit {float(MAX_RISE):.1f}): {float(Fraction(baseline['fair_percent_exact'])):.2f}% -> {float(percent(clips, 'fair')):.2f}%")
    return problems, worse, rise


def baseline_from(clips, model, commit, date):
    fair, literal = percent(clips, "fair"), percent(clips, "literal")
    return {
        "model": model,
        "language": "he",
        "clip_set": CLIP_SET,
        "clips": len(clips),
        "fair_words": sum(c["fair"][1] for c in clips.values()),
        "fair_percent": round(float(fair), 1),
        "fair_percent_exact": str(fair),
        "literal_percent": round(float(literal), 1),
        "date": date,
        "commit": commit,
        "per_clip": {name: list(c["fair"]) for name, c in sorted(clips.items())},
    }


def main(argv):
    if len(argv) < 5 or argv[1] not in ("compare", "write"):
        return __doc__
    clips = parse(Path(argv[2]).read_text(encoding="utf-8"))
    if argv[1] == "write":
        options = dict(zip(argv[5::2], argv[6::2]))
        model = options.get("--model", "ggml-ozen-a3-q5_0.bin")
        if "--commit" not in options:
            return "write needs --commit <sha>"
        if len(clips) != 36 or heard_files(argv[3], model, "he") != set(clips):
            return f"a baseline needs all 36 clips with a result for {model}, got {len(clips)} scored"
        result = baseline_from(clips, model, options["--commit"], options.get("--date", datetime.date.today().isoformat()))
        Path(argv[4]).write_text(json.dumps(result, indent=1, sort_keys=True) + "\n", encoding="utf-8")
        print(f"baseline written: fair {result['fair_percent']}%, literal {result['literal_percent']}%")
        return 0
    baseline = json.loads(Path(argv[4]).read_text(encoding="utf-8"))
    problems, worse, rise = compare(clips, heard_files(argv[3], baseline["model"], baseline["language"]), baseline)
    if rise is not None:
        print(f"{baseline['model']}: fair {float(percent(clips, 'fair')):.1f}% (baseline {baseline['fair_percent']}% of {baseline['date']}), literal {float(percent(clips, 'literal')):.1f}% (baseline {baseline['literal_percent']}%), change {float(rise):+.2f} points")
    for line in worse:
        print(f"worse: {line}")
    for line in problems:
        print(f"FAIL: {line}")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
