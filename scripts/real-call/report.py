#!/usr/bin/env python3
"""What a run of the real call measured, from its events.jsonl.

  report.py <run folder> <clips folder with refs.jsonl>

One clock for all sides: the caller, the computer, the network and what the
phone's screen showed. The screen is read a few times a second, so a time on
the screen is late by up to about a third of a second, never early.
"""
import itertools
import json
import re
import subprocess
import sys
import wave
from pathlib import Path

import numpy as np

WER = Path(__file__).resolve().parents[1] / "model-release" / "wer.py"
RATE = 16_000
AROUND = re.compile(r"^(מסומנת כחשובה\. |ייתכן שלא נשמעה נכון\. )*(?:[^:]{1,60}\(בשיחה\): |הצד השני בשיחה: |דובר \d+: )?")
DOUBTS = re.compile(r" מילים שאולי לא נשמעו נכון: .*$")


def words_of(line):
    return DOUBTS.sub("", AROUND.sub("", line)).strip()


def bare(text):
    return re.sub(r"[^\w\s]", "", text).split()


def seconds(a, b):
    return "?" if a is None or b is None else f"{b['at'] - a['at']:.1f} s"


def first(events, what, who=None, after=0.0, before=float("inf"), **more):
    return next((e for e in events if after <= e["at"] < before and e["what"] == what and who in (None, e["who"])
                 and all(e.get(k) == v for k, v in more.items())), None)


def tests(events):
    current, found = None, {}
    for event in events:
        if event["what"] == "begins" and event["who"] == "phone":
            current = found.setdefault(event["test"].split()[-1].strip("]"), [])
        if current is not None:
            current.append(event)
    return found


def when_words_came(events, spoken, ref):
    """When the screen changed for the first time after a clip began, right
    or wrong; and when it had all of the clip's words that it would ever
    have."""
    wanted = set(bare(ref))
    begins = spoken["at"] + spoken["begins_in"]
    ends = spoken["at"] + spoken["ends_in"]
    seen = [(e["at"], list(map(words_of, e["lines"]))) for e in events if e["what"] == "sees words"]
    counted = [(at, len(wanted & set(bare(" ".join(lines))))) for at, lines in seen]
    before = max([n for at, n in counted if at < begins] or [0])
    best = max([n for at, n in counted if at >= begins] or [0])
    if best <= before:
        return None, None, 0, len(wanted)
    every = next(at for at, n in counted if at >= begins and n == best)
    rows = max([len(lines) for at, lines in seen if at < begins] or [0])
    some = next(at for at, lines in seen if at >= begins and (len(lines) > rows or at == every))
    return some - begins, every - ends, best, len(wanted)


def calls(events, refs):
    for call in (e for e in events if e["what"] == "calls"):
        who, start = call["who"], call["at"]
        over = first(events, "is off the line", who, after=start)
        end = over["at"] + 3 if over else float("inf")
        inside = [e for e in events if start <= e["at"] < end]
        ring, tap = first(inside, "sees it ring", "phone"), first(inside, "is about to: answers", "phone")
        print(f"  {who}: call to ring on the screen {seconds(call, ring)}; Answer to connected: "
              f"caller {seconds(tap, first(inside, 'connected', who))}, screen {seconds(tap, first(inside, 'sees it is connected', 'phone') or first(inside, 'sees the simple screen', 'phone'))}"
              f"; ended: {(first(inside, 'ended', who) or first(inside, 'is off the line', who) or {}).get('reason', '?')}")
        if first(inside, "connected", who) and not first(inside, "first sound from the phone", who):
            print(f"    {who} heard nothing at all from the phone")
        spoken(inside, who, refs)


def spoken(events, who, refs):
    said = [e for e in events if e["who"] == who and e["what"] == "speaks"]
    if len(said) > 12:
        return lag_over_time(events, who, said, refs)
    for clip in (clip for clip in said if clip["clip"] in refs):
        some, every, got, of = when_words_came(events, clip, refs[clip["clip"]])
        if some is None:
            print(f"    clip {clip['clip']}: none of its {of} words came to the screen")
        else:
            print(f"    clip {clip['clip']}: something on the screen {some:.1f} s after it began, all {every:+.1f} s from its end ({got} of {of} words)")


def lag_over_time(events, who, said, refs):
    """For a long call, from what the caller's page was told, which holds
    only the latest lines, so a clip said again counts anew."""
    told = [{"at": e["at"], "what": "sees words", "lines": [e["text"]]} for e in events if e["who"] == who and e["what"] == "heard"]
    began, lags = said[0]["at"], []
    for clip, after in itertools.pairwise(said):
        # Not much longer: the next sentences share words with this one.
        around = [e for e in told if clip["at"] - 1 <= e["at"] < after["at"] + 3]
        _, every, got, _ = when_words_came(around, clip, refs[clip["clip"]])
        lags.append((clip["at"] - began, every, got))
    for start in range(0, int(lags[-1][0]) + 1, 300):
        part = sorted(lag for at, lag, _ in lags if start <= at < start + 300 and lag is not None)
        lost = sum(lag is None for at, lag, _ in lags if start <= at < start + 300)
        if part:
            print(f"    minutes {start // 60} to {start // 60 + 5}: {len(part)} sentences, all their words {part[len(part) // 2]:.1f} s from the end (middle one), {part[-1]:.1f} s at worst; {lost} without words")


def whole_text(events):
    """The screen lists only the rows in view. Each look at it is the end of
    the text so far, with the newest rows perhaps written anew."""
    text = []
    for event in (e for e in events if e["what"] == "sees words"):
        seen = event["lines"]
        for skipped, line in enumerate(seen):
            if line in text:
                at = len(text) - 1 - text[::-1].index(line)
                text = text[:max(0, at - skipped)] + seen
                break
        else:
            text = text[:-1] + seen if text and seen and len(seen) == 1 else text + seen
    return text


def still_there(before, now):
    """How many of the first rows were on the screen already."""
    return next((size for size in range(min(len(before), len(now)), 0, -1) if before[-size:] == now[:size]), 0)


def accuracy(name, lines, refs, said, folder):
    """All clips as one text, because lines on the screen don't end where
    clips do."""
    out = folder / f"accuracy-{name}"
    out.mkdir(exist_ok=True)
    (out / "all.txt").write_text(" ".join(map(words_of, lines)), encoding="utf-8")
    (out / "refs.jsonl").write_text(json.dumps({"file": "all.wav", "ref": " ".join(refs[c] for c in said), "seconds": 0}, ensure_ascii=False) + "\n", encoding="utf-8")
    printed = subprocess.run([sys.executable, str(WER), str(out), "100", "--refs", str(out / "refs.jsonl")], capture_output=True, text=True, check=False).stdout
    total = [line for line in printed.splitlines() if line.startswith("total")]
    print(f"  {name}: " + "; ".join(line.removeprefix("total: ") for line in total))
    print("    " + " | ".join(map(words_of, lines)))


def pcm(path):
    with wave.open(str(path)) as f:
        return np.frombuffer(f.readframes(f.getnframes()), "<i2").astype(float)


def sound_back(folder, clips, events):
    """The person's own voice as the caller got it: is it the same sound,
    and how late. False when the caller got something said while muted."""
    is_private = True
    for path in sorted(folder.glob("heard-by-*.wav")):
        who, heard = path.stem.removeprefix("heard-by-").rpartition("-")[0], pcm(path)
        arrivals = json.loads(path.with_suffix(".json").read_text())
        ends = np.cumsum([size // 2 for _, size in arrivals])
        began = arrivals[0][0]
        for event in (e for e in events if e["who"] == "room" and e["what"] == "speaks" and began - 1 <= e["at"] <= arrivals[-1][0]):
            if "+" in event["clip"]:
                is_private &= passed(who, heard, arrivals, pcm(folder / f"joined-{event['clip'].replace(':', '_')}.wav"), event, events)
                continue
            clip = pcm(clips / f"{event['clip']}.wav")
            # The same words may come again later: only what came in time counts.
            times = [at for at, _ in arrivals]
            since, until = (int(np.searchsorted(times, at)) for at in (event["at"] - 0.5, event["at"] + len(clip) / 16000 + 5))
            offset = int(ends[since - 1]) if since else 0
            # The line may open a moment after the sentence begins.
            sound = np.concatenate([np.zeros(16000), heard[offset:int(ends[until - 1])]])
            if len(sound) < len(clip):
                print(f"  {who} never heard clip {event['clip']} from the room (only {len(sound) / 16000 - 1:.1f} s came meanwhile)")
                continue
            size = 1 << (len(sound) + len(clip)).bit_length()
            product = np.fft.irfft(np.fft.rfft(sound, size) * np.conj(np.fft.rfft(clip, size)), size)[:len(sound) - len(clip) + 1]
            loudness = np.concatenate([[0], np.cumsum(sound ** 2)])
            at = int(np.argmax(product / np.sqrt(np.maximum(loudness[len(clip):] - loudness[:-len(clip)], len(clip)))))
            likeness = np.corrcoef(sound[at:at + len(clip)], clip)[0, 1]
            at += offset - 16000
            if likeness < 0.5:
                print(f"  {who} never heard clip {event['clip']} from the room (likeness {likeness:.2f})")
                continue
            missing = max(0, offset - at) / 16000
            arrived = arrivals[int(np.searchsorted(ends, max(at, offset), side="right"))][0] - missing
            print(f"  {who} heard clip {event['clip']} from the room, likeness {likeness:.3f}, {arrived - event['at']:.2f} s late" + (f", without its first {missing:.1f} s" if missing > 0.05 else ""))
    return is_private


def passed(who, heard, arrivals, said, event, events):
    """Which seconds of a long stretch in the room came through, for a mute in
    the middle of it, and when the first sound after the unmute was said."""
    step, size = 3200, 1 << (len(said) + 3200).bit_length()
    room = np.fft.rfft(said, size)
    sums, squares = (np.concatenate([[0], np.cumsum(x)]) for x in (said, said ** 2))
    spread = np.sqrt(np.maximum(squares[step:] - squares[:-step] - (sums[step:] - sums[:-step]) ** 2 / step, 1))
    times, ends = np.array([at for at, _ in arrivals]), np.cumsum([size // 2 for _, size in arrivals])
    until = event["at"] + len(said) / 16000 + 3
    stretches = np.split(np.arange(len(times)), np.flatnonzero(np.diff(times) > 0.5) + 1)
    parts = []
    for frames in stretches:
        frames = frames[(times[frames] >= event["at"]) & (times[frames] <= until)]
        if not len(frames):
            continue
        begins, places = int(ends[frames[0] - 1]) if frames[0] else 0, []
        for start in range(begins, int(ends[frames[-1]]) - step, step):
            piece = heard[start:start + step] - heard[start:start + step].mean()
            if piece.std() < 4:
                continue
            likeness = np.fft.irfft(room * np.conj(np.fft.rfft(piece, size)), size)[:len(spread)] / spread / np.linalg.norm(piece)
            if likeness.max() > 0.9:
                arrived = times[int(np.searchsorted(ends, start, side="right"))]
                places.append((int(np.argmax(likeness)) - start, arrived - int(np.argmax(likeness)) / 16000))
        if places:
            parts.append(((begins + places[0][0]) / 16000, (int(ends[frames[-1]]) + places[-1][0]) / 16000, min(lag for _, lag in places)))
    print(f"  {who} heard of {event['clip']} ({len(said) / 16000:.1f} s): " + (", ".join(f"{max(a, 0):.1f} to {b:.1f} s" for a, b, _ in parts) or "nothing"))
    opened = [e for e in events if e["what"] == "opens Ozen" and e["at"] < event["at"]][-1:]
    options = opened[0]["with"] if opened else []
    late = float(options[options.index("-uiTestMicrophoneDelay") + 1]) if "-uiTestMicrophoneDelay" in options else 0
    unmutes = [e["at"] for e in events if e["what"] == "is about to: unmutes in the middle" and event["at"] < e["at"] < until]
    if not unmutes or len(parts) < 2:
        return True
    began, _, lag = parts[-1]
    after = began + lag - late - unmutes[0]
    print(f"    the first sound after the unmute was said {after:.1f} s after the finger went for the button" + ("" if after > 0 else ": THE CALLER HEARD MUTED WORDS"))
    return after > 0


def main():
    folder, clips = Path(sys.argv[1]), Path(sys.argv[2])
    events = [json.loads(line) for line in (folder / "events.jsonl").read_text(encoding="utf-8").splitlines()]
    refs = {Path(row["file"]).stem: row["ref"] for row in map(json.loads, (clips / "refs.jsonl").read_text(encoding="utf-8").splitlines())}
    for name, inside in tests(events).items():
        print(f"{name} (load {inside[0].get('load', '?')})")
        calls(inside, refs)
        for done in (e for e in inside if e["what"] == "compared"):
            began = first(inside, "compares", path=done["path"])
            part = [e for e in inside if began["at"] <= e["at"] <= done["at"]]
            who = "room" if done["path"] == "microphone" else "dana"
            said = [e["clip"] for e in part if e["who"] == who and e["what"] == "speaks"]
            if who == "room":
                spoken(part, who, refs)
            earlier = [e["lines"] for e in inside if e["what"] == "sees words" and e["at"] < began["at"]]
            text = whole_text(part)
            accuracy(done["path"], text[still_there(earlier[-1] if earlier else [], text):], refs, said, folder)
    print("the person's voice")
    is_private = sound_back(folder, clips, events)
    for event in events:
        if event["what"] in ("sees, while the network is down", "sees, while the network is back", "after the network was away", "the next call",
                             "sees, while the computer is off", "sees, while the computer is on again", "a request failed"):
            print("  " + json.dumps({k: v for k, v in event.items() if k not in ("at", "who")}, ensure_ascii=False)[:400])
    sys.exit(0 if is_private else 1)


if __name__ == "__main__":
    main()
