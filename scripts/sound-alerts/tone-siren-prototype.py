import collections
import csv
import hashlib
import inspect
import os
import sys

import numpy

RATE = 16000
FRAME = 1024
HOP = 512
SECONDS = HOP / RATE
WINDOW = numpy.hanning(FRAME)
PITCH_LOW = 350
PITCH_HIGH = 4500
FREQS = numpy.fft.rfftfreq(FRAME, 1 / RATE)
BINS = numpy.flatnonzero((FREQS >= PITCH_LOW) & (FREQS <= PITCH_HIGH))
LOW, HIGH = int(BINS[0]), int(BINS[-1]) + 1


def decode(raw):
    return numpy.frombuffer(raw[:len(raw) // 2 * 2], dtype="<i2").astype(numpy.float64) / 32768


def features(sound):
    count = (len(sound) - FRAME) // HOP + 1
    if count <= 0:
        return None
    index = numpy.arange(FRAME)[None, :] + HOP * numpy.arange(count)[:, None]
    frames = sound[index]
    power = numpy.abs(numpy.fft.rfft(frames * WINDOW, axis=1)) ** 2
    level = 10 * numpy.log10((frames ** 2).mean(axis=1) + 1e-12)
    band = power[:, LOW:HIGH]
    peak = band.argmax(axis=1) + LOW
    around = numpy.zeros(count)
    pitch = numpy.zeros(count)
    for i in range(count):
        around[i] = power[i, peak[i] - 2:peak[i] + 3].sum()
        left, mid, right = (numpy.log(power[i, peak[i] + d] + 1e-20) for d in (-1, 0, 1))
        bend = left - 2 * mid + right
        shift = 0.5 * (left - right) / bend if bend < 0 else 0
        pitch[i] = (peak[i] + max(-1, min(1, shift))) * RATE / FRAME
    floor = numpy.median(band, axis=1) * 5 + 1e-20
    return {"level": level, "pitch": pitch, "snr": 10 * numpy.log10(around / floor + 1e-20)}


VERSION = hashlib.sha256((inspect.getsource(features) + repr((RATE, FRAME, HOP, LOW, HIGH))).encode()).hexdigest()[:16]


def cached(path, folder, name, loop=0):
    with open(path, "rb") as handle:
        raw = handle.read()
    digest = hashlib.sha256(("%s:%d:" % (VERSION, loop)).encode() + raw).hexdigest()[:20]
    target = os.path.join(folder, "%s-%s.npz" % (name, digest))
    if os.path.exists(target):
        with numpy.load(target) as stored:
            return {key: stored[key] for key in stored.files}
    sound = decode(raw)
    found = features(looped(sound, loop) if loop else sound)
    if found is not None:
        numpy.savez_compressed(target, **found)
    return found


def tonal(found, snr, level):
    return (found["snr"] >= snr) & (found["level"] >= level) & (found["pitch"] >= PITCH_LOW) & (found["pitch"] <= PITCH_HIGH)


def steadiest(found, snr, level, seconds):
    window = round(seconds / SECONDS)
    mask = tonal(found, snr, level).astype(float)
    if len(mask) < window:
        return mask.sum() / window
    total = numpy.concatenate([[0], numpy.cumsum(mask)])
    return ((total[window:] - total[:-window]) / window).max()


def smooth(line):
    return numpy.convolve(numpy.pad(line, 1, mode="edge"), numpy.ones(3) / 3, mode="valid")


def glides(found, snr, level):
    mask = tonal(found, snr, level)
    octaves = numpy.log2(numpy.maximum(found["pitch"], 1))
    pieces, start = [], None
    for i in range(len(mask) + 1):
        joined = i < len(mask) and mask[i] and (start is None or abs(octaves[i] - octaves[i - 1]) <= 0.06)
        if joined:
            start = i if start is None else start
            continue
        if start is not None and i - start >= 6:
            pieces.append((start, i - 1))
        start = i if i < len(mask) and mask[i] else None
    out = []
    for first, last in pieces:
        line = octaves[first:last + 1]
        line = smooth(line) if len(line) >= 3 else line
        begin, extreme, way = 0, line[0], 0
        runs = []
        for j in range(1, len(line)):
            if way >= 0 and line[j] > extreme:
                extreme = line[j]
                way = 1 if line[j] - line[begin] > 0.05 else way
            elif way <= 0 and line[j] < extreme:
                extreme = line[j]
                way = -1 if line[begin] - line[j] > 0.05 else way
            elif way == 1 and line[j] < extreme - 0.05 or way == -1 and line[j] > extreme + 0.05:
                runs.append((first + begin, first + j - 1, line[j - 1] - line[begin]))
                begin, extreme, way = j - 1, line[j], -way
        runs.append((first + begin, last, line[-1] - line[begin]))
        out += [(a, b) for a, b, size in runs if abs(size) >= 0.32]
    return out


def repeated_sweeps(found, snr, level):
    best, chain = 0, []
    for a, b in glides(found, snr, level):
        similar = chain and (a - chain[-1][1]) * SECONDS <= 0.4 and abs(numpy.log((b - a + 1) / (chain[-1][1] - chain[-1][0] + 1))) <= 0.35
        chain = chain + [(a, b)] if similar else [(a, b)]
        best = max(best, len(chain))
    return best


def looped(sound, seconds=24):
    want = round(seconds * RATE)
    if len(sound) >= want:
        return sound
    return numpy.tile(sound, want // len(sound) + 1)[:want]


def kind_of(found, three):
    if three:
        return "three-beep"
    mask = tonal(found, 25, -45)
    share = mask.mean()
    if share < 0.3:
        return "bell, buzzer or horn (no steady pitch)"
    pitches = found["pitch"][mask]
    if numpy.percentile(pitches, 90) / numpy.percentile(pitches, 10) >= 1.5:
        return "siren, sweep or two-tone"
    return "steady or pulsed tone"


def read(path):
    with open(path) as handle:
        return list(csv.DictReader(handle, delimiter="\t"))


def main(mixed, speech, iphone, android, cache):
    os.makedirs(cache, exist_ok=True)
    rows = read(os.path.join(mixed, "index.tsv"))
    heard = {"iphone": {r["name"]: r["alerted"] == "1" for r in read(iphone)},
             "android": {r["name"]: r["alerted"] == "1" for r in read(android)}}
    data = {r["name"]: cached(os.path.join(mixed, r["name"] + ".pcm"), cache, r["name"]) for r in rows}
    looping = {r["name"]: cached(os.path.join(mixed, r["name"] + ".pcm"), cache, r["name"] + "-loop24", 24) for r in rows if r["kind"] == "other-alone"}
    voices = [cached(os.path.join(speech, n), cache, "speech-" + n[:-4]) for n in sorted(os.listdir(speech)) if n.endswith(".pcm")]
    voices = [v for v in voices if v is not None]
    kinds = {r["source"]: kind_of(data[r["name"]], r["three_beep"] == "1" or r["source"] == "soundbible-2022.wav") for r in rows if r["kind"] == "alarm-alone"}
    alarms = [r for r in rows if r["label"] == "alarm"]
    others = [r for r in rows if r["label"] != "alarm"]
    print("== what each phone misses, by kind of recording (tests heard of tests)")
    table = collections.defaultdict(lambda: [0, 0, 0, 0])
    for r in alarms:
        t = table[kinds[r["source"]]]
        t[0] += 1
        t[1] += heard["iphone"][r["name"]]
        t[2] += heard["android"][r["name"]]
    recordings = collections.Counter(kinds.values())
    for kind, t in sorted(table.items()):
        print("%-42s %2d recordings %4d tests iPhone %4d Android %4d" % (kind, recordings[kind], t[0], t[1], t[2]))
    for kind in sorted(recordings):
        print("%s: %s" % (kind, " ".join(sorted(k[:-4] for k, v in kinds.items() if v == kind))))
    print("never heard by the iPhone:", sorted(s for s in kinds if not any(heard["iphone"][r["name"]] for r in alarms if r["source"] == s)))
    print("never heard by Android:", sorted(s for s in kinds if not any(heard["android"][r["name"]] for r in alarms if r["source"] == s)))
    points = [("steady tone 6 s", "steady", 35, -35, 6, 0.9), ("steady tone 6 s", "steady", 30, -35, 6, 0.9),
              ("steady tone 10 s", "steady", 40, -35, 10, 0.9), ("steady tone 10 s", "steady", 35, -35, 10, 0.97),
              ("steady tone 6 s", "steady", 30, -15, 6, 0.9), ("repeated sweeps (4)", "sweep", 25, -35, 4, 0),
              ("repeated sweeps (4)", "sweep", 20, -35, 4, 0), ("repeated sweeps (3)", "sweep", 25, -35, 3, 0)]
    print("\n== prototypes: tests the phone misses that the prototype hears / false alerts")
    for name, way, snr, level, need, share in points:
        def fires(found):
            if way == "steady":
                return steadiest(found, snr, level, need) >= share
            return repeated_sweeps(found, snr, level) >= need
        hit = [r for r in alarms if fires(data[r["name"]])]
        late = {p: [r for r in hit if not heard[p][r["name"]]] for p in heard}
        by_kind = collections.Counter(kinds[r["source"]] for r in late["iphone"])
        false = [r for r in others if fires(data[r["name"]])]
        clips = sorted({"%s %s" % (r["source"][:-4], r["title"][:28]) for r in false})
        stress = [r["name"] for r in others if r["kind"] == "other-alone" and fires(looping[r["name"]])]
        plain = sum(r["kind"] == "other-alone" for r in false)
        speaking = sum(fires(v) for v in voices)
        print("%s SNR %d dB, level %d dB%s: iPhone +%d of %d, Android +%d of %d (recordings %s) %s | false alerts %d %s | alone %d, looped to 24 s %d | speech %d of %d" % (
            name, snr, level, "" if way == "sweep" else ", at least %d%% of the window" % round(share * 100), len(late["iphone"]), sum(not heard["iphone"][r["name"]] for r in alarms),
            len(late["android"]), sum(not heard["android"][r["name"]] for r in alarms),
            " ".join(sorted({r["source"][:-4] for r in late["iphone"]})), dict(by_kind), len(false), clips, plain, len(stress), speaking, len(voices)))


if __name__ == "__main__":
    main(*sys.argv[1:6])
