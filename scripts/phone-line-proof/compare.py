import array
import math
import wave


def samples(raw):
    return array.array("h", raw)[::2]


with wave.open("/tmp/00.wav") as f:
    original = samples(f.readframes(f.getnframes()))
received = samples(open("/tmp/received", "rb").read())


def score(offset, step):
    start = max(0, -offset)
    stop = min(len(received) - offset, len(original))
    x = original[start:stop:step]
    y = received[start + offset : stop + offset : step]
    return sum(a * b for a, b in zip(x, y)) / max(
        1, math.sqrt(sum(a * a for a in x) * sum(b * b for b in y))
    )


best = max(range(-12000, 12000, 4), key=lambda d: score(d, 65))
best = max(range(best - 8, best + 9), key=lambda d: score(d, 4))
print(
    "Hebrew speech, seconds received",
    len(received) / 8000,
    "correlation",
    round(score(best, 1), 3),
    "offset",
    best,
)

assert len(received) >= 48000 and score(best, 1) > 0.80
