import csv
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
    groups = defaultdict(list)
    for name in sorted(best):
        folder, stem = name.split("__", 1)
        groups[(folder, name.split("__")[1].split("_")[0])].append((name, best[name], beats.get(name, 0)))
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


main(*sys.argv[1:4])
