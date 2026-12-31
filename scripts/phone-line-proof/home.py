import asyncio
import sys
import time
from pathlib import Path

from phone_line import PhoneLine


class Hub:
    def offer(self, source, name, number):
        print("ring", source, int(time.monotonic()), flush=True)
        return Caller()


class Caller:
    def __init__(self):
        self.frames = bytearray()

    async def __aiter__(self):
        yield {"type": "ringing"}
        path = Path("/tmp/delay")
        await asyncio.sleep(float(path.read_text()) if path.exists() else 0.5)
        yield {"type": "connected"}
        print("answer", int(time.monotonic()), flush=True)
        await asyncio.sleep(1400)

    def send_sound(self, frame):
        self.frames.extend(frame)
        del self.frames[:-480000]

    def hang_up(self):
        if self.frames:
            Path("/tmp/received").write_bytes(self.frames)
        print("end", len(self.frames), int(time.monotonic()), flush=True)


async def main():
    host = sys.argv[1]
    for _ in range(80):
        line = PhoneLine(
            (host, 5060),
            "alice",
            host,
            "fixture",
            Hub(),
            note_problem=lambda msg, kind: print(msg, flush=True),
        )
        try:
            await line.start()
            await asyncio.wait_for(line.login.wait(), 16)
            print("registered", line.valid_until > 0, flush=True)
            await line.lost.wait()
        finally:
            await line.close()
        await asyncio.sleep(2)


asyncio.run(main())
