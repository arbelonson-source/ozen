import csv
import os
import subprocess
import sys

import numpy

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from monoxide_picks import backgrounds_for

RATE = 16000
SECONDS = 30


def decode(path):
    command = ["ffmpeg", "-v", "error", "-i", path, "-ac", "1", "-ar", str(RATE), "-f", "s16le", "-"]
    raw = subprocess.run(command, check=True, capture_output=True).stdout
    return numpy.frombuffer(raw, dtype="<i2").astype(numpy.float64) / 32768


def fit(sound, seconds):
    want = round(seconds * RATE)
    if len(sound) >= want:
        return sound[:want]
    return numpy.tile(sound, want // len(sound) + 1)[:want]


def beep(hertz, seconds, wave):
    n = round(seconds * RATE)
    t = numpy.arange(n) / RATE
    if wave == "tone":
        s = numpy.sin(2 * numpy.pi * hertz * t)
        env = numpy.minimum(1, numpy.minimum(t, seconds - t) / 0.005)
        return s * env
    s = numpy.sin(2 * numpy.pi * hertz * t) + 0.3 * numpy.sin(2 * numpy.pi * 2 * hertz * t) + 0.1 * numpy.sin(2 * numpy.pi * 3 * hertz * t)
    env = numpy.minimum(1, t / 0.008) * numpy.exp(-numpy.maximum(0, t - 0.7 * seconds) / 0.012)
    return s * env / 1.4


def alarm(hertz, wave, on, off, pause, count=4, seconds=SECONDS):
    out = numpy.zeros(round(seconds * RATE))
    at = 0.0
    while at < seconds:
        for _ in range(count):
            b = beep(hertz, on, wave)
            start = round(at * RATE)
            end = min(len(out), start + len(b))
            if start < len(out):
                out[start:end] += b[:end - start]
            at += on + off
        at += pause - off
    return out * 0.3


def active_rms(sound):
    on = numpy.abs(sound) > 0.02 * numpy.abs(sound).max()
    return float(numpy.sqrt(numpy.mean(sound[on] ** 2)))


def mix(sound, background, level):
    background = fit(background, len(sound) / RATE)
    background = background * active_rms(sound) / (float(numpy.sqrt(numpy.mean(background ** 2))) + 1e-9) * 10 ** (-level / 20)
    both = sound + background
    peak = numpy.abs(both).max()
    return both / peak * 0.95 if peak > 0.95 else both


def save(folder, name, sound):
    (numpy.clip(sound, -1, 1) * 32767).astype("<i2").tofile(os.path.join(folder, name + ".pcm"))


def build(backgrounds, out, per_alarm=None):
    os.makedirs(out, exist_ok=True)
    timings = {"std": (0.10, 0.10, 5.0), "p4": (0.11, 0.09, 4.0), "fast10": (0.09, 0.09, 4.5)}
    rows = []
    number = 0
    for hertz in (2900, 3100, 3200, 3400, 3700):
        for wave in ("tone", "piezo"):
            for tname, (on, off, pause) in timings.items():
                name = "co-%d-%s-%s" % (hertz, wave, tname)
                title = "synthetic carbon monoxide alarm, %d Hz %s, %.2f s beeps %.2f s apart, %.1f s pause" % (hertz, wave, on, off, pause)
                sound = alarm(hertz, wave, on, off, pause)
                save(out, name + "-alone", sound)
                rows.append((name + "-alone", name, "alone", "", title))
                for picked in backgrounds_for(number, len(backgrounds), per_alarm):
                    bname, bg = backgrounds[picked]
                    for level in (0, -6):
                        n = "%s-%s-%d" % (name, bname, -level)
                        save(out, n, mix(sound, bg, level))
                        rows.append((n, name, "bg%d" % level, bname, title))
                number += 1
    extra = {"half-4": (0.5, 0.5, 2.0, 4), "t3-ctrl": (0.5, 0.5, 2.0, 3), "even-short": (0.1, 0.1, 0.1, 4)}
    for name, (on, off, pause, count) in extra.items():
        sound = alarm(3100, "tone", on, off, pause, count)
        save(out, "x-" + name + "-alone", sound)
        rows.append(("x-" + name + "-alone", "x-" + name, "alone", "", "look-alike control, 3100 Hz, %d beeps of %.1f s %.1f s apart" % (count, on, off)))
    return rows


def main(clips, manifest, out):
    with open(manifest) as handle:
        rows = list(csv.DictReader(handle, delimiter="\t"))
    backgrounds = [(row["file"][:-4], decode(os.path.join(clips, row["file"]))) for row in rows if row["label"].startswith("bg-")]
    index = build(backgrounds, out)
    with open(os.path.join(out, "index.tsv"), "w") as handle:
        handle.write("name\tvariant\tkind\n")
        for name, variant, kind, _, _ in index:
            handle.write("\t".join((name, variant, kind)) + "\n")


if __name__ == "__main__":
    main(*sys.argv[1:4])
