import csv
import json
import os
import sys
from collections import defaultdict


def main(yamnet, beat, manifest):
    best = defaultdict(float)
    with open(yamnet) as handle:
        for row in csv.DictReader(handle, delimiter="\t"):
            best[row["name"]] = max(best[row["name"]], float(row["smoke"]), float(row["fire_alarm"]))
    beats = {}
    with open(beat) as handle:
        for row in csv.DictReader(handle, delimiter="\t"):
            beats[row["name"]] = int(row["alerted"])
    expected = []
    with open(manifest) as handle:
        for line in handle:
            if line.strip():
                file = json.loads(line)["file"]
                expected.append(os.path.dirname(file) + "__" + os.path.splitext(os.path.basename(file))[0])
    missing = sorted(n for n in expected if n not in best or n not in beats)
    unexpected = sorted(n for n in set(best) | set(beats) if n not in expected)
    groups = defaultdict(list)
    for name in sorted(expected):
        folder, stem = name.split("__", 1)
        groups[(folder, stem.split("_")[0])].append((name, best.get(name, 0.0), beats.get(name, 0)))
    for floor in (0.6, 0.4):
        print("floor %.1f" % floor)
        for (folder, source), items in sorted(groups.items()):
            hit = [n for n, s, b in items if s >= floor or b]
            print("  %s %s: %d of %d Critical (classifier %d, beat %d)" % (
                folder, source, len(hit), len(items), sum(1 for n, s, b in items if s >= floor), sum(b for n, s, b in items)))
        for folder in ("alarms", "household"):
            items = [i for k, v in groups.items() if k[0] == folder for i in v]
            print("  TOTAL %s: %d of %d Critical" % (folder, sum(1 for n, s, b in items if s >= floor or b), len(items)))
    print("per clip (max smoke/fire score, beat)")
    for (folder, source), items in sorted(groups.items()):
        for n, s, b in items:
            print("  %-60s %.3f %d" % (n, s, b))
    for name in missing:
        print("MISSING from yamnet.tsv or beat.tsv: %s" % name)
    for name in unexpected:
        print("NOT IN THE MANIFEST: %s" % name)
    return 1 if missing or unexpected else 0


sys.exit(main(*sys.argv[1:4]))
