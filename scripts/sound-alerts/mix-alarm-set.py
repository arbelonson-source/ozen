import csv
import importlib.util
import os
import subprocess
import sys

import numpy

RATE = 16000
LONGEST = 30
SHORTEST = 24
LEVELS = (0, -6)
HERE = os.path.dirname(os.path.abspath(__file__))
MONOXIDE_BACKGROUNDS_PER_ALARM = 5
MONOXIDE_KINDS = {"alone": "monoxide-alone", "bg0": "monoxide+bg0", "bg-6": "monoxide+bg-6"}


def decode(path):
    command = ["ffmpeg", "-v", "error", "-i", path, "-ac", "1", "-ar", str(RATE), "-f", "s16le", "-"]
    raw = subprocess.run(command, check=True, capture_output=True).stdout
    return numpy.frombuffer(raw, dtype="<i2").astype(numpy.float64) / 32768


def rms(sound):
    return float(numpy.sqrt(numpy.mean(sound ** 2))) + 1e-9


def fit(sound, seconds):
    want = round(seconds * RATE)
    if len(sound) >= want:
        return sound[:want]
    return numpy.tile(sound, want // len(sound) + 1)[:want]


def three_beeps(sound):
    frame = 320
    count = len(sound) // frame
    window = numpy.hanning(frame)
    spectra = numpy.abs(numpy.fft.rfft(sound[:count * frame].reshape(count, frame) * window, axis=1)) ** 2
    freqs = numpy.fft.rfftfreq(frame, 1 / RATE)
    band = spectra[:, (freqs >= 2000) & (freqs <= 4500)].sum(axis=1)
    total = spectra.sum(axis=1) + 1e-12
    on = (band > 0.5 * total) & (band > 0.05 * band.max())
    runs, start = [], None
    for index, value in enumerate(list(on) + [False]):
        if value and start is None:
            start = index
        if not value and start is not None:
            runs.append((start * frame / RATE, index * frame / RATE))
            start = None
    beeps = [run for run in runs if 0.3 <= run[1] - run[0] <= 0.8]
    groups, current = [], []
    for beep in beeps:
        if current and beep[0] - current[-1][1] > 0.8:
            groups.append(current)
            current = []
        current.append(beep)
    groups.append(current)
    return sum(1 for group in groups if len(group) == 3) >= 2


def save(folder, name, sound):
    clipped = numpy.clip(sound, -1, 1)
    (clipped * 32767).astype("<i2").tofile(os.path.join(folder, name + ".pcm"))


def mix(alarm, background, level):
    background = fit(background, len(alarm) / RATE)
    background = background * rms(alarm) / rms(background) * 10 ** (-level / 20)
    both = alarm + background
    peak = numpy.abs(both).max()
    return both / peak * 0.95 if peak > 0.95 else both


def monoxide_rows(backgrounds, out):
    spec = importlib.util.spec_from_file_location("make_monoxide_set", os.path.join(HERE, "make-monoxide-set.py"))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    rows = []
    for name, variant, kind, other, title in module.build(backgrounds, out, MONOXIDE_BACKGROUNDS_PER_ALARM):
        control = variant.startswith("x-")
        rows.append([name, "monoxide-control" if control else MONOXIDE_KINDS[kind], "make-monoxide-set.py",
                     "monoxide-control" if control else "monoxide", other, "0", title])
    return rows


def main(clips, manifest, out):
    os.makedirs(out, exist_ok=True)
    with open(manifest) as handle:
        rows = list(csv.DictReader(handle, delimiter="\t"))
    sounds = {row["file"]: decode(os.path.join(clips, row["file"])) for row in rows}
    background = [row for row in rows if row["label"].startswith("bg-")]
    index = []

    def add(name, kind, row, other, three):
        index.append([name, kind, row["file"], row["label"], other, "1" if three else "0", row["title"]])

    for row in rows:
        label = row["label"]
        sound = sounds[row["file"]]
        stem = row["file"][:-4]
        if label.startswith("bg-"):
            continue
        if label == "alarm":
            three = three_beeps(sound)
            sound = fit(sound, max(SHORTEST, min(len(sound) / RATE, LONGEST)))
            save(out, stem + "-alone", sound)
            add(stem + "-alone", "alarm-alone", row, "", three)
            for other in background:
                for level in LEVELS:
                    name = "%s-%s-%d" % (stem, other["file"][:-4], -level)
                    save(out, name, mix(sound, sounds[other["file"]], level))
                    add(name, "alarm+bg%d" % level, row, other["file"], three)
        else:
            sound = sound[:LONGEST * RATE]
            if len(sound) < 3 * RATE:
                continue
            save(out, stem + "-alone", sound)
            add(stem + "-alone", "other-alone", row, "", False)
            other = background[int(stem) % len(background)]
            name = "%s-%s-0" % (stem, other["file"][:-4])
            save(out, name, mix(sound, sounds[other["file"]], 0))
            add(name, "other+bg0", row, other["file"], False)
    index += monoxide_rows([(row["file"][:-4], sounds[row["file"]]) for row in background], out)
    with open(os.path.join(out, "index.tsv"), "w") as handle:
        handle.write("name\tkind\tsource\tlabel\tbackground\tthree_beep\ttitle\n")
        for line in index:
            handle.write("\t".join(line) + "\n")


main(*sys.argv[1:4])
