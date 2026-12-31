import array
import math
import sys
import wave


if sys.argv[1:] == ["filter"]:
    audio = array.array("h", open("/tmp/received", "rb").read())
    assert len(audio) > 80000
    block = audio[32000:48000]

    def amplitude(hz):
        phase = 2 * math.pi * hz / 16000
        return math.hypot(
            sum(x * math.cos(i * phase) for i, x in enumerate(block)),
            sum(x * math.sin(i * phase) for i, x in enumerate(block)),
        ) / 8000

    voice, image = amplitude(3000), amplitude(5000)
    print("3 kHz tone", round(voice), "5 kHz image", round(image))
    assert voice > 7000 and image < 100
    sys.exit(0)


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
