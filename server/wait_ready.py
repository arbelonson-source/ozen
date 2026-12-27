import asyncio
import json
import sys
import time

import websockets

USAGE = "usage: python wait_ready.py CODE_FILE [PORT [SECONDS]]"


def direct_connection(url):
    # No proxy for the local server, or the pairing code would go through
    # one. Only websockets 15 and later have the option; older ones use none.
    options = {"open_timeout": 5, "max_size": 2**22}
    try:
        newer = int(websockets.__version__.split(".")[0]) >= 15
    except ValueError:
        newer = False
    if newer:
        options["proxy"] = None
    return websockets.connect(url, **options)


def read_code(path):
    with open(path, encoding="utf-8-sig") as f:
        return f.read().strip()


async def answers(port, code):
    try:
        async with direct_connection(f"ws://127.0.0.1:{port}") as ws:
            await ws.send(json.dumps({"type": "hello", "version": 1, "token": code, "language": "he", "vocabulary": [],
                                      "purpose": "check"}))
            reply = json.loads(await asyncio.wait_for(ws.recv(), 10))
            return reply.get("type") == "ready"
    except (OSError, asyncio.TimeoutError, websockets.WebSocketException, ValueError):
        return False


async def wait(port, code, seconds, say=print, pause=3):
    start = time.monotonic()
    told = start
    while True:
        if await answers(port, code):
            return True
        now = time.monotonic()
        if now - start >= seconds:
            return False
        if now - told >= 30:
            told = now
            say(f"Still waiting for the server to answer ({int(now - start)} s)...")
        await asyncio.sleep(pause)


if __name__ == "__main__":
    if not 2 <= len(sys.argv) <= 4:
        raise SystemExit(USAGE)
    code = read_code(sys.argv[1])
    port = int(sys.argv[2]) if len(sys.argv) > 2 else 8765
    seconds = float(sys.argv[3]) if len(sys.argv) > 3 else 300
    sys.exit(0 if asyncio.run(wait(port, code, seconds, lambda text: print(text, flush=True))) else 1)
