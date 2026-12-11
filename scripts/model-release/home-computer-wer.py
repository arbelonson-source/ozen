#!/usr/bin/env python3
import asyncio
import json
import sys
import time
from pathlib import Path

RATE = 16_000
CHUNK = 688
SILENCE_SECONDS = 1.5


def screen_lines(messages):
    shown = {}
    for m in messages:
        text = m["text"].strip()
        if text:
            shown[m["utterance"]] = text
    return [shown[number] for number in sorted(shown)]


async def stream(url, token, language, audio):
    import numpy as np
    import websockets

    messages = []
    async with websockets.connect(url, max_size=2**22) as ws:
        await ws.send(json.dumps({"type": "hello", "version": 1, "token": token, "language": language, "vocabulary": []}))
        reply = json.loads(await ws.recv())
        if reply.get("type") != "ready":
            raise SystemExit(f"server refused: {reply}")
        start = time.monotonic()

        async def send():
            padded = np.concatenate([audio, np.zeros(int(SILENCE_SECONDS * RATE), dtype=np.float32)])
            for i in range(0, len(padded), CHUNK):
                chunk = np.clip(padded[i:i + CHUNK], -1, 1)
                await ws.send((chunk * 32767).astype("<i2").tobytes())
                await asyncio.sleep(max(0.0, start + (i + CHUNK) / RATE - time.monotonic()))
            await ws.send(json.dumps({"type": "end"}))

        sender = asyncio.create_task(send())
        async for message in ws:
            msg = json.loads(message)
            if msg.get("type") == "error":
                raise SystemExit(f"server error: {msg}")
            if msg.get("type") == "text":
                msg["lag"] = round(time.monotonic() - (start + msg.get("end_s", 0)), 2)
                messages.append(msg)
        await sender
    return messages


def stale_reports(rows, out):
    names = [n for row in rows for n in (f"{row['file']}.json", f"{Path(row['file']).stem}.json")]
    return [n for n in names if (out / n).exists()]


async def main(url, token, clips, out, language="he"):
    clips, out = Path(clips), Path(out)
    out.mkdir(parents=True, exist_ok=True)
    rows = [json.loads(line) for line in (clips / "refs.jsonl").read_text(encoding="utf-8").splitlines() if line.strip()]
    stale = stale_reports(rows, out)
    if stale:
        raise SystemExit(f"{out} already holds report files wer.py would score instead of this run: {', '.join(stale[:5])}; use an empty folder")
    import soundfile as sf
    with open(out / "lines.jsonl", "w", encoding="utf-8") as log:
        for row in rows:
            audio, rate = sf.read(clips / row["file"], dtype="float32")
            if audio.ndim > 1:
                audio = audio.mean(1)
            if rate != RATE:
                raise SystemExit(f"{row['file']} is {rate} Hz; this needs 16 kHz mono")
            messages = await stream(url, token, language, audio)
            lines_on_screen = screen_lines(messages)
            name = Path(row["file"]).stem
            (out / f"{name}.txt").write_text(" ".join(lines_on_screen), encoding="utf-8")
            log.write(json.dumps({"clip": name, "messages": messages}, ensure_ascii=False) + "\n")
            log.flush()
            print(name, len(lines_on_screen), "lines:", " ".join(lines_on_screen), flush=True)


if __name__ == "__main__":
    if not 5 <= len(sys.argv) <= 6:
        raise SystemExit("usage: home-computer-wer.py ws://127.0.0.1:8791 CODE <clips-dir> <out-dir> [language]")
    asyncio.run(main(*sys.argv[1:]))
