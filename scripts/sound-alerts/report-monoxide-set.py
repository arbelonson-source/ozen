import csv
import sys


def rows(path):
    with open(path) as handle:
        return list(csv.DictReader(handle, delimiter="\t"))


def alerted(path):
    return {row["name"]: int(row["alerted"]) for row in rows(path)}


def percent(hit, total):
    return "%5.1f%% (%d/%d)" % (100 * hit / total, hit, total) if total else "n/a"


def main(co_index, mixed_index, runs):
    co = rows(co_index)
    mixed = rows(mixed_index)
    for item in runs:
        phone, files = item.split("=", 1)
        co_file, mixed_file, speech_file = (files.split(",") + [""])[:3]
        found = alerted(co_file)
        print("\n%s" % phone)
        print("Synthetic carbon monoxide alarms alerted")
        real = [r for r in co if not r["name"].startswith("x-")]
        for label, kind in (("alone", "alone"), ("with a background, equal loudness", "bg0"), ("alarm 6 dB below the background", "bg-6")):
            chosen = [r for r in real if r["kind"] == kind]
            print("- %s: %s" % (label, percent(sum(found[r["name"]] for r in chosen), len(chosen))))
        controls = [r for r in co if r["name"].startswith("x-")]
        print("Look-alike controls alerted (want 0): %d of %d" % (sum(found[r["name"]] for r in controls), len(controls)))
        other = alerted(mixed_file)
        fired = [r for r in mixed if other[r["name"]]]
        print("Recorded smoke alarm set (%d tests, %d real alarms, the rest not alarms) alerted: %d" % (
            len(mixed), sum(1 for r in mixed if r["kind"].startswith("alarm")), len(fired)))
        for r in fired[:20]:
            print("- %s [%s] %s" % (r["name"], r["label"], r["title"]))
        if speech_file:
            speech = alerted(speech_file)
            print("Speech recordings alerted: %d of %d" % (sum(speech.values()), len(speech)))


main(sys.argv[1], sys.argv[2], sys.argv[3:])
