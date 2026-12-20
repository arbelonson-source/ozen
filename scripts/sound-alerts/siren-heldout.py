import collections
import csv
import importlib.util
import multiprocessing
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
SPEC = importlib.util.spec_from_file_location("tone_siren_prototype", os.path.join(HERE, "tone-siren-prototype.py"))
proto = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(proto)

LEVEL = -35
ROWS = ((25, 4), (20, 4), (25, 3))
LOOP_SECONDS = 24


def runs(path, cache, name, loop=0):
    found = proto.cached(path, cache, name, loop)
    if found is None:
        return None
    return tuple(proto.repeated_sweeps(found, snr, LEVEL) for snr, _ in ROWS)


def fires(counts, row):
    return counts is not None and counts[row] >= ROWS[row][1]


def work(job):
    return job[0], runs(*job[1:])


def read(path):
    with open(path) as handle:
        return list(csv.DictReader(handle, delimiter="\t"))


def measure(jobs, serial=False):
    if serial:
        return dict(map(work, jobs))
    with multiprocessing.Pool(max(1, (os.cpu_count() or 2) // 2)) as pool:
        return dict(pool.imap_unordered(work, jobs, chunksize=8))


def label(row):
    return "%d runs, SNR %d dB" % (ROWS[row][1], ROWS[row][0])


def siren_table(mixed, cache, titles, serial=False):
    rows = [r for r in read(os.path.join(mixed, "index.tsv")) if r["label"] == "alarm"]
    result = measure([(r["name"], os.path.join(mixed, r["name"] + ".pcm"), cache, r["name"]) for r in rows], serial)
    table = collections.defaultdict(lambda: [{"alone": 0, "bg0": 0, "bg-6": 0} for _ in ROWS])
    sizes = collections.Counter(r["kind"][6:] for r in rows if r["kind"] != "alarm-alone")
    for r in rows:
        kind = "alone" if r["kind"] == "alarm-alone" else r["kind"][6:]
        for row in range(len(ROWS)):
            table[r["source"][:-4]][row][kind] += fires(result[r["name"]], row)
    per = sizes["bg0"] // max(1, len({r["source"] for r in rows}))
    print("== held-out sirens, tests where the rule alerts (%s; equal loudness and 6 dB below, each over %d backgrounds)" % (label(0), per))
    print("%-24s %-52s %5s %7s %7s" % ("siren", "what", "alone", "equal", "-6 dB"))
    for stem in sorted(table):
        t = table[stem][0]
        print("%-24s %-52s %5s %4d/%-2d %4d/%-2d" % (stem, titles.get(stem, "")[:52], "yes" if t["alone"] else "no", t["bg0"], per, t["bg-6"], per))
    for row in range(len(ROWS)):
        alone = [s for s in table if table[s][row]["alone"]]
        most = [s for s in table if table[s][row]["bg0"] * 2 > per]
        print("%s: heard alone %d of %d sirens, equal loudness %d of %d tests (most heard for %d sirens), 6 dB below %d of %d tests" % (
            label(row), len(alone), len(table), sum(t[row]["bg0"] for t in table.values()), per * len(table), len(most), sum(t[row]["bg-6"] for t in table.values()), per * len(table)))
        print("  heard alone:", " ".join(sorted(alone)) or "none")


def false_alerts(nonalarm, speech, cache, serial=False):
    rows = read(os.path.join(nonalarm, "index.tsv"))
    plain = [(r["name"], os.path.join(nonalarm, r["name"] + ".pcm"), cache, r["name"]) for r in rows]
    looped = [(r["name"] + "-loop", os.path.join(nonalarm, r["name"] + ".pcm"), cache, r["name"] + "-loop24", LOOP_SECONDS) for r in rows if r["kind"] == "other-alone"]
    voices = [("speech-" + n, os.path.join(speech, n), cache, "speech-" + n[:-4]) for n in sorted(os.listdir(speech)) if n.endswith(".pcm")]
    result = measure(plain + looped + voices, serial)
    print("== false alerts")
    for row in range(len(ROWS)):
        parts = []
        for name, group in (("non-alarm tests", plain), ("clips looped to %d s" % LOOP_SECONDS, looped), ("speech recordings", voices)):
            measured = [j for j in group if result[j[0]] is not None]
            bad = sorted(j[0] for j in measured if fires(result[j[0]], row))
            text = "%s %d of %d measured" % (name, len(bad), len(measured))
            if len(measured) < len(group):
                text += ", %d too short to measure" % (len(group) - len(measured))
            parts.append(text + (" %s" % bad[:8] if bad else ""))
        print("%s: %s" % (label(row), "; ".join(parts)))


def main(mixed, nonalarm, speech, cache, manifest):
    os.makedirs(cache, exist_ok=True)
    titles = {r["stem"]: r["kind"] for r in read(manifest)}
    siren_table(mixed, cache, titles)
    false_alerts(nonalarm, speech, cache)


if __name__ == "__main__":
    main(*sys.argv[1:6])
