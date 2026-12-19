import argparse
import csv
import sys
from pathlib import Path

CURRENT = 0.6
FORWARDED = 0.3
SMOKE_BEAT_CONFIDENCE = 0.9
THRESHOLDS = (0.4, 0.5, 0.6, 0.7, 0.8, 0.9)
COLUMNS = ("alerted", "smoke_confidence", "smoke_label", "smoke_beat", "co_beat", "co_alerted")
CONDITIONS = (("alone", "alarm-alone"), ("equal loudness", "alarm+bg0"), ("6 dB below", "alarm+bg-6"))
TYPES = (
    ("fire drill", lambda r: r["source"].startswith("soundbible-2022")),
    ("three-beep", lambda r: r["three_beep"] == "1"),
    ("other alarms", lambda r: True),
)


def read(path):
    with open(path, newline="") as handle:
        return list(csv.DictReader((line for line in handle if not line.startswith("#")), delimiter="\t", quoting=csv.QUOTE_NONE))


def load(index_path, results_path):
    index = read(index_path)
    heard = {row["name"]: row for row in read(results_path)}
    missing = [r["name"] for r in index if r["name"] not in heard]
    if missing:
        sys.exit("no result for %d tests, first: %s" % (len(missing), ", ".join(missing[:5])))
    absent = [column for column in COLUMNS if heard and column not in next(iter(heard.values()))]
    if absent:
        sys.exit("the result file has no %s: it is from a replay before the confidence columns" % ", ".join(absent))
    tests = []
    for row in index:
        got = heard[row["name"]]
        tests.append(dict(row, confidence=float(got["smoke_confidence"]), top_label=got["smoke_label"], beat=got["smoke_beat"] == "1",
                          alerted=got["alerted"] == "1", co_beat=got["co_beat"] == "1", co_alerted=got["co_alerted"] == "1"))
    return tests


def alerts(test, threshold):
    return (test["beat"] and SMOKE_BEAT_CONFIDENCE >= threshold) or test["confidence"] >= threshold


def cell(tests, threshold):
    hits = sum(1 for t in tests if alerts(t, threshold))
    return "%d (%d%%)" % (hits, round(100 * hits / len(tests))) if hits else "0"


def table(title, first, groups, thresholds):
    heads = [">=%g%s" % (t, " (now)" if t == CURRENT else "") for t in thresholds]
    lines = ["", title, "", "| %s | tests | beat alone | %s |" % (first, " | ".join(heads)), "|---|---|---|" + "---|" * len(thresholds)]
    for label, tests in groups:
        if tests:
            cells = [cell(tests, t) for t in thresholds]
            lines.append("| %s | %d | %d | %s |" % (label, len(tests), sum(t["beat"] for t in tests), " | ".join(cells)))
    return lines


def report(tests, thresholds):
    real = [t for t in tests if t["kind"].startswith("alarm")]
    other = [t for t in tests if t["kind"].startswith("other")]
    groups = []
    taken = set()
    for name, belongs in TYPES:
        for condition, kind in CONDITIONS:
            rows = [t for t in real if t["kind"] == kind and belongs(t) and id(t) not in taken]
            taken.update(id(t) for t in rows)
            groups.append(("%s, %s" % (name, condition), rows))
    groups.append(("all real alarm tests", real))
    lines = table("Real alarm tests alerted (the beat detector, or Apple's classifier at or above the confidence)", "type, condition", groups, thresholds)
    labels = sorted({t["label"] for t in other})
    groups = [("alone", [t for t in other if t["kind"] == "other-alone"]), ("equal loudness", [t for t in other if t["kind"] == "other+bg0"]), ("all", other)]
    groups += [(label, [t for t in other if t["label"] == label]) for label in labels]
    lines += table("Non-alarm tests falsely alerted", "group", groups, thresholds)
    here = [t["name"] for t in tests if t["alerted"] != alerts(t, CURRENT)]
    if CURRENT in thresholds:
        note = " (differ: %s)" % ", ".join(here[:10]) if here else ""
        lines += ["", "recorded alerts agree with the %g rule on %d of %d tests%s" % (CURRENT, len(tests) - len(here), len(tests), note)]
    lines += ["", "carbon monoxide alerts: %d of %d real alarm tests, %d of %d non-alarm tests (the beat detector fired on %d and %d)" % (
        sum(t["co_alerted"] for t in real), len(real), sum(t["co_alerted"] for t in other), len(other),
        sum(t["co_beat"] for t in real), sum(t["co_beat"] for t in other))]
    monoxide = [t for t in tests if t["kind"].startswith("monoxide")]
    if monoxide:
        parts = []
        for label, kind in (("alone", "monoxide-alone"), ("equal loudness", "monoxide+bg0"), ("6 dB below", "monoxide+bg-6")):
            chosen = [t for t in monoxide if t["kind"] == kind]
            parts.append("%s %d of %d" % (label, sum(t["co_alerted"] for t in chosen), len(chosen)))
        controls = [t for t in monoxide if t["kind"] == "monoxide-control"]
        lines += ["", "carbon monoxide alarm tests alerted: %s; look-alike controls %d of %d" % (", ".join(parts), sum(t["co_alerted"] for t in controls), len(controls))]
    top = {}
    for t in tests:
        if t["confidence"] > 0:
            top[t["top_label"]] = top.get(t["top_label"], 0) + 1
    lines += ["", "tests where the classifier scored a smoke-alarm label at 0.3 or more, by its top label: " + (", ".join("%s %d" % item for item in sorted(top.items())) or "none")]
    return lines


def main():
    parser = argparse.ArgumentParser(description="Recall and false alerts of the iPhone replay at several classifier confidences")
    parser.add_argument("index", type=Path, help="index.tsv of the mixed clip folder")
    parser.add_argument("results", type=Path, help="the replay's result file (iphone-classifier.tsv)")
    parser.add_argument("--thresholds", type=float, nargs="+", default=list(THRESHOLDS))
    args = parser.parse_args()
    if min(args.thresholds) < FORWARDED:
        parser.error("the replay records no confidence below %g, so a threshold under it cannot be measured" % FORWARDED)
    print("\n".join(report(load(args.index, args.results), sorted(set(args.thresholds)))))
    return 0


sys.exit(main())
