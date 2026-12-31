import asyncio
import audioop
import math
import re
import socket
import struct
import sys
import wave
from matrix import Provider


async def call(mode):
    p = Provider(password=">word" if mode == "leading" else r">p#;\*word" if mode == "symbols" else "fixture")
    p.sock.close()
    p.sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    p.sock.bind(("172.29.92.3", 5060))
    p.sock.setblocking(False)
    task = asyncio.create_task(p.run())
    while not hasattr(p, "contact"):
        await asyncio.sleep(.05)
    await asyncio.sleep(1)
    p.request("INVITE", body=p.sdp(formats="0 8 101"))
    while True:
        p.new.clear()
        answer = next((m for _, m in p.got if m.startswith("SIP/2.0") and m[8] != "1"), None)
        if answer:
            break
        await p.new.wait()
    print(answer.splitlines()[0])
    p.request("ACK", tag=";tag=" + p.h(answer, "To").split(";tag=")[1])
    if mode in ("ignore", "filter"):
        print(re.search("m=audio .*", answer)[0])
        loop = asyncio.get_running_loop()
        _, dst = await loop.sock_recvfrom(p.media, 2048)
        with wave.open("/tmp/00.wav") as f:
            raw = audioop.lin2ulaw(audioop.ratecv(f.readframes(f.getnframes()), 2, 1, 16000, 8000, None)[0], 2)
        if mode == "filter":
            tone = [int(10000 * math.sin(2 * math.pi * 3000 * i / 8000)) for i in range(160)]
            raw = audioop.lin2ulaw(struct.pack("<160h", *tone), 2) * 350
        start = loop.time()
        for i in range(len(raw) // 160):
            p.media.sendto(struct.pack("!BBHII", 128, 0, i, i * 160, 77) + raw[i*160:i*160+160], dst)
            await asyncio.sleep(start + (i+1)*.02 - loop.time())
        await asyncio.sleep(.2)
        p.request("BYE", n=2, tag=";tag=" + p.h(answer, "To").split(";tag=")[1])
    task.cancel()


asyncio.run(asyncio.wait_for(call(sys.argv[1]), 18))
