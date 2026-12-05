import csv
import sys
from collections import defaultdict


def table(path):
    with open(path) as handle:
        return {row["name"]: row for row in csv.DictReader(handle, delimiter="\t")}


def percent(hit, total):
    return "%5.1f%% (%d/%d)" % (100 * hit / total, hit, total) if total else "n/a"


def main(index_path, results):
    with open(index_path) as handle:
        index = list(csv.DictReader(handle, delimiter="\t"))
    phones = {name: table(path) for name, path in (item.split("=", 1) for item in results)}
    lines = []
    cells = [
        ("alarm alone", lambda r: r["kind"] == "alarm-alone"),
        ("alarm + background, equal loudness", lambda r: r["kind"] == "alarm+bg0"),
        ("alarm 6 dB below background", lambda r: r["kind"] == "alarm+bg-6"),
    ]
    for scope, keep in (("all smoke-alarm clips", lambda r: True), ("three-beep clips", lambda r: r["three_beep"] == "1")):
        lines += ["", "Real alarms alerted, " + scope, "", "| condition | " + " | ".join(phones) + " |", "|---|" + "---|" * len(phones)]
        for label, test in cells:
            rows = [r for r in index if test(r) and keep(r)]
            cols = [percent(sum(int(p[r["name"]]["alerted"]) for r in rows), len(rows)) for p in phones.values()]
            lines.append("| %s | %s |" % (label, " | ".join(cols)))
    negative = [r for r in index if r["kind"].startswith("other")]
    lines += ["", "False alerts on non-alarm sounds", "", "| group | clips | " + " | ".join(phones) + " |", "|---|---|" + "---|" * len(phones)]
    groups = defaultdict(list)
    for r in negative:
        groups[r["label"]].append(r)
    for label in sorted(groups):
        rows = groups[label]
        cols = [str(sum(int(p[r["name"]]["alerted"]) for r in rows)) for p in phones.values()]
        lines.append("| %s | %d | %s |" % (label, len(rows), " | ".join(cols)))
    lines.append("| all | %d | %s |" % (len(negative), " | ".join(str(sum(int(p[r["name"]]["alerted"]) for r in negative)) for p in phones.values())))
    for phone, rows in phones.items():
        fired = [r for r in negative if int(rows[r["name"]]["alerted"])]
        lines += ["", "False alerts, %s: %d" % (phone, len(fired))]
        for r in fired:
            lines.append("- %s [%s] %s (%s)" % (r["source"], r["label"], r["title"], r["kind"]))
    if len(phones) > 1:
        first, second = list(phones.values())[:2]
        differ = [r["name"] for r in index if first[r["name"]]["alerted"] != second[r["name"]]["alerted"]]
        lines += ["", "Files where the two phones disagree: %d of %d" % (len(differ), len(index))]
        lines += ["- " + name for name in differ[:40]]
    print("\n".join(lines))


main(sys.argv[1], sys.argv[2:])
