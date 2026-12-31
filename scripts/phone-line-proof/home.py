import asyncio
import os
import sys
import time
from pathlib import Path

from phone_line import PhoneLine


mode = sys.argv[2] if len(sys.argv) > 2 else ""
stop = asyncio.Event()


class Hub:
    def offer(self, source, name, number):
        print("ring", source, int(time.monotonic()), flush=True)
        return Caller()


class Caller:
    def __init__(self):
        self.frames = bytearray()

    async def __aiter__(self):
        if mode in ("busy", "unavailable"):
            yield {"type": mode}
            return
        yield {"type": "ringing"}
        if mode in ("declined", "no_answer"):
            await asyncio.sleep(.2)
            yield {"type": "ended", "reason": mode}
            return
        path = Path("/tmp/delay")
        await asyncio.sleep(float(path.read_text()) if path.exists() else 0.5)
        yield {"type": "connected"}
        print("answer", int(time.monotonic()), flush=True)
        if mode in ("hangup", "stop", "crash"):
            await asyncio.sleep(0.7)
            if mode == "crash":
                os._exit(1)
            if mode == "stop":
                stop.set()
            else:
                yield {"type": "ended", "reason": "hung_up"}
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
    tls = "tls" in sys.argv
    for _ in range(80):
        line = PhoneLine(
            (host, 5061 if tls else 5060),
            "*123" if mode == "symbols" else "alice",
            "company.test" if tls else host,
            ">word" if mode == "leading" else r">p#;\*word" if mode == "symbols" else "incorrect" if mode == "wrong" else "fixture",
            Hub(),
            tls=True if tls else None,
            srtp=tls,
            note_problem=lambda msg, kind: print(msg, flush=True),
        )
        try:
            await line.start()
            await asyncio.wait_for(line.login.wait(), 15)
            if line.refused:
                return
            print("registered", line.valid_until > 0, flush=True)
            if mode == "orphan":
                line.process.kill()
                os._exit(1)
            if mode == "stop":
                await stop.wait()
                return
            await line.lost.wait()
        except asyncio.TimeoutError:
            print("Sign-in timed out")
        finally:
            await line.close()
        await asyncio.sleep(2)


asyncio.run(main())
