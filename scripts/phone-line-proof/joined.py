"""Private company and phone for joined-call-proof.sh."""

import asyncio
import audioop
import contextlib
import json
import os
from pathlib import Path
import re
import secrets
import ssl
import struct
import sys
from time import monotonic as now
import wave

import numpy as np
import websockets

from matrix import Provider
from test_call_push import PushService, ec, serialization

IP = "172.29.95.3"
TOKEN = secrets.token_hex(16)
DEVICE = dict(type="device", push=secrets.token_hex(32), sandbox=True)
HOME = Path.home() / ".ozen-calls"


def tls():
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ctx.load_cert_chain("cert", "key")
    return ctx


class Apple(PushService):
    async def listen(self):
        self.push_folder = HOME
        key = ec.generate_private_key(ec.SECP256R1())
        self.private("test.p8", key.private_bytes(
            serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8, serialization.NoEncryption()))
        self.private("push.json", json.dumps(dict(key_file="test.p8", key_id="TESTKEY123",
                                                  team_id="TESTTEAM12", bundle_id="test.ozen")).encode())
        self.posts, self.answers, self.pings = self, [], 0
        self.wake = asyncio.Queue()
        ctx = tls()
        ctx.set_alpn_protocols(["h2"])
        return await asyncio.start_server(self.serve, "127.0.0.1", 443, ssl=ctx)

    def append(self, post):
        headers, body = post
        assert headers[":path"] == "/3/device/" + DEVICE["push"]
        self.wake.put_nowait((now(), body))

    async def serve(self, reader, writer):
        with contextlib.suppress(TimeoutError, ConnectionError):
            await super().serve(reader, writer)


class Company(Provider):
    def __init__(self):
        super().__init__(password=secrets.token_hex(16))
        self.sock.close()
        self.sock = self
        self.offline = False
        self.ready = asyncio.Event()
        self.events = asyncio.Queue()

    def udp(self):
        return super().udp(IP)

    def getsockname(self):
        return IP, 5061

    def via(self, m):
        return super().via(m).replace("203.0.113.9", IP)

    def sendto(self, data, addr):
        data = data.replace(b"172.29.92.3", IP.encode()).replace(b"SIP/2.0/UDP", b"SIP/2.0/TLS")
        data = data.replace(b":5061>", b":5061;transport=tls>")
        if data.startswith(b"SIP/2.0 200"):
            data = data.replace(b"expires=300", b"expires=60")
            self.ready.set()
        self.writer.write(data)

    async def serve(self, reader, writer):
        try:
            while not self.offline:
                line = await reader.readline()
                if not line:
                    return
                if not line.strip():
                    writer.write(b"\r\n")
                    continue
                m = (line + await reader.readuntil(b"\r\n\r\n")).decode()
                m += (await reader.readexactly(int(self.h(m, "Content-Length")))).decode()
                if m.startswith("REGISTER") and "Expires: 0" not in m:
                    self.writer = writer
                    self.addr = writer.get_extra_info("peername")
                    self.registers += 1
                    self.register(m)
                    continue
                if not m.startswith("SIP/"):
                    headers = "".join(f"{h}: {self.h(m, h)}\r\n" for h in
                                      ("Via", "From", "To", "Call-ID", "CSeq"))
                    writer.write(f"SIP/2.0 200 OK\r\n{headers}Content-Length: 0\r\n\r\n".encode())
                if m.startswith(("SIP/", "BYE")):
                    self.events.put_nowait(m)
        except (ConnectionError, asyncio.IncompleteReadError):
            pass
        finally:
            writer.close()

    async def expect(self, cid, pattern, seconds=8):
        async with asyncio.timeout(seconds):
            while True:
                m = await self.events.get()
                if self.h(m, "Call-ID") != cid:
                    continue
                if re.match(pattern, m):
                    return m
                if not m.startswith("SIP/2.0 1"):
                    raise AssertionError(m.splitlines()[0])

    def invite(self, hidden=False):
        cid = secrets.token_hex(8)
        self.request("INVITE", callid=cid, branch=cid, body=self.sdp(IP, "0 101"),
                     extra="Privacy: id\r\n" if hidden else "")
        return cid


async def send(ws, **frame):
    await ws.send(json.dumps(frame))


async def receive(ws, **fields):
    async for data in ws:
        if isinstance(data, str):
            frame = json.loads(data)
            if all(frame.get(k) == v for k, v in fields.items()):
                return frame
    raise EOFError


async def connect(purpose="calls"):
    ws = await websockets.connect("ws://127.0.0.1:8765", proxy=None)
    await send(ws, type="hello", token=TOKEN, purpose=purpose, version=1, language="he")
    await receive(ws, type="ready")
    return ws


class Lab:
    server = None

    def __init__(self, company, apple):
        self.p, self.apple = company, apple

    async def start(self):
        self.p.ready.clear()
        self.server = await asyncio.create_subprocess_exec(
            sys.executable, "-c", 'import call_push,runpy; call_push.HOST=dict.fromkeys([True,False],"push.test"); '
            'runpy.run_module("ozen_server",run_name="__main__")',
            "--host", "127.0.0.1", "--tls-port", "0", "--cert-dir", str(Path.home()),
            "--model", "/tmp/model", "--general-model", "", "--device", "cpu", "--compute-type", "int8",
            "--unload-after", "60", "--speech-gate", "0", env=dict(os.environ, OZEN_TOKEN=TOKEN),
            stdout=asyncio.subprocess.DEVNULL, stderr=asyncio.subprocess.DEVNULL)
        async with asyncio.timeout(45):
            while not self.p.ready.is_set():
                if self.server.returncode is not None:
                    raise RuntimeError("Server exited before signing in")
                await asyncio.sleep(.1)
            ws = await connect()
            await send(ws, **DEVICE)
            await receive(ws, type="call_status", line=True, push=True, phones=1)
            await ws.close()
        print("Signed in, paired, push ready")

    async def ring(self, hidden=False, asleep=False):
        began = now()
        self.cid = self.p.invite(hidden)
        try:
            pushed, body = await asyncio.wait_for(self.apple.wake.get(), 6)
        except TimeoutError:
            while not self.p.events.empty():
                print("Company received", self.p.events.get_nowait().splitlines()[0].split()[:2])
            print("Line status", json.loads((HOME / "status.json").read_text())["message"])
            raise
        number = "" if hidden else "0501234567"
        assert body["from"] == number
        self.call = body["call"]
        if asleep:
            return
        self.ws = await connect()
        frame = await asyncio.wait_for(receive(self.ws, id=self.call, state="ringing"), 6)
        assert frame["from"] == number
        print("Call to push %.1f ms, push to ringing %.1f ms" %
              ((pushed - began) * 1000, (now() - pushed) * 1000))
        await send(self.ws, **DEVICE)

    async def answer(self, hidden=False):
        await self.ring(hidden)
        self.accept = now()
        await send(self.ws, type="answer", id=self.call)
        await asyncio.wait_for(receive(self.ws, id=self.call, state="connected"), 6)
        m = await self.p.expect(self.cid, r"SIP/2.0 200")
        tag = ";" + self.p.h(m, "To").split(";")[-1]
        self.p.request("ACK", tag=tag, callid=self.cid, branch=self.cid+"a")
        self.port = int(re.search("m=audio (\\d+)", m)[1])

    async def hang(self):
        await send(self.ws, type="hang_up", id=self.call)
        await self.p.expect(self.cid, "BYE")
        await self.ws.close()
        print("Phone hung up")

    async def rejected(self, reason, asleep=False):
        await self.ring(asleep=asleep)
        if reason == "declined":
            await send(self.ws, type="decline", id=self.call)
        elif reason == "caller_left":
            self.p.request("CANCEL", callid=self.cid, branch=self.cid)
            await self.p.expect(self.cid, "SIP/2.0 200")
        code = {"caller_left": 487, "declined": 603, "no_answer": 480}[reason]
        reply = await self.p.expect(self.cid, f"SIP/2.0 {code}", 55 if reason == "no_answer" else 6)
        tag = ";" + self.p.h(reply, "To").split(";")[-1]
        self.p.request("ACK", tag=tag, callid=self.cid, branch=self.cid)
        if not asleep:
            frame = await asyncio.wait_for(receive(self.ws, id=self.call, state="ended"), 6)
            assert frame["reason"] == reason
            await self.ws.close()
        print("Never connected" if asleep else reason, reply.splitlines()[0])

    async def stopped(self, crash):
        await self.answer()
        await asyncio.sleep(.3)
        if crash:
            self.server.kill()
        else:
            self.server.terminate()
        await self.p.expect(self.cid, "BYE")
        await asyncio.wait_for(self.server.wait(), 15)
        await self.ws.close()
        async with asyncio.timeout(12):
            while (HOME / "asterisk.json").exists():
                await asyncio.sleep(.1)
        print("Caller released after", "kill" if crash else "stop")
        await self.start()

    async def cases(self):
        await self.start()
        await self.answer()
        heard = await sound(self)
        other = self.p.invite()
        reply = await self.p.expect(other, "SIP/2.0 486")
        self.p.request("ACK", tag=";" + self.p.h(reply, "To").split(";")[-1],
                       callid=other, branch=other)
        assert self.apple.wake.empty()
        print("Second caller busy")
        await self.hang()
        ended = now()
        await self.answer(hidden=True)
        assert now() - ended < 1
        print("Next call in under a second, number hidden")
        await self.hang()
        await recognize(heard)
        await self.rejected("declined")
        await self.rejected("caller_left")
        await self.stopped(False)
        await self.stopped(True)
        self.p.ready.clear()
        self.p.offline = True
        self.p.writer.close()
        await asyncio.sleep(20)
        self.p.offline = False
        restored = now()
        await asyncio.wait_for(self.p.ready.wait(), 145)
        print("Signed in again %.1f s after service returned" % (now() - restored))
        await asyncio.sleep(1)
        await self.answer()
        await self.hang()
        print("New call after 20 seconds offline")
        await self.rejected("no_answer")
        await self.rejected("no_answer", asleep=True)
        assert not self.p.wrong and self.apple.wake.empty()
        print("Joined proof passed")


def speech(name):
    with wave.open(name) as clip:
        assert (clip.getframerate(), clip.getsampwidth(), clip.getnchannels()) == (16000, 2, 1)
        raw = clip.readframes(clip.getnframes())
    raw = audioop.mul(raw, 2, 24000 / audioop.max(raw, 2))
    start = next(i for i in range(0, len(raw), 640) if audioop.rms(raw[i:i+640], 2) > 150)
    return raw[start:]


def down(data):
    return audioop.ratecv(data, 2, 1, 16000, 8000, None)[0]


def compare(source, captured):
    a, b = (np.frombuffer(s, "<i2").astype(float) for s in (source, captured))
    size = len(a) + len(b)
    corr = np.fft.irfft(np.fft.rfft(a, size) * np.fft.rfft(b, size).conj(), size)
    return corr.max() / (np.linalg.norm(a) * np.linalg.norm(b))


async def recognize(heard):
    async with asyncio.timeout(60):
        ws = await connect("captions")
        for i in range(0, len(heard), 640):
            await ws.send(heard[i:i+640])
            await asyncio.sleep(.02)
        await send(ws, type="end")
        words = []
        async for data in ws:
            msg = json.loads(data)
            if msg["type"] == "text" and msg["final"]:
                words.extend(re.findall(r"[\u05d0-\u05ea]+", msg["text"]))
        print("Hebrew words recognized:", len(words))
        assert words


async def sound(lab):
    caller, phone = down(speech("00.wav")), speech("01.wav")
    frames = max(len(caller) // 320, len(phone) // 640) + 45
    rtp = audioop.lin2ulaw(caller.ljust(320 * frames, b"\0"), 2)
    phone = phone.ljust(640 * frames, b"\0")
    media = lab.p.media
    start = now()

    async def talk():
        for i in range(frames):
            packet = struct.pack("!BBHII", 128, 0, i, i * 160, 77) + rtp[i*160:i*160+160]
            media.sendto(packet, (IP, lab.port))
            await lab.ws.send(phone[i*640:i*640+640])
            await asyncio.sleep(max(0, start + (i+1)*.02 - now()))

    async def record(at_phone):
        data = bytearray()
        first = None
        while now() < start + frames*.02 - .15:
            if at_phone:
                block = await lab.ws.recv()
                if isinstance(block, str):
                    continue
            else:
                packet, peer = await asyncio.get_running_loop().sock_recvfrom(media, 2048)
                if peer[1] != lab.port or packet[1] & 127:
                    continue
                block = audioop.ulaw2lin(packet[12:], 2)
            if first is None and audioop.rms(block, 2) > 100:
                first = (now() - lab.accept) * 1000
            data.extend(block)
        return first, bytes(data)

    async with asyncio.timeout(15):
        _, (there, heard), (back, reply) = await asyncio.gather(talk(), record(True), record(False))
    print("Accept to first sound: phone %.1f ms, caller %.1f ms" % (there, back))
    scores = compare(caller, down(heard)), compare(down(phone), reply)
    print("Correlation at phone %.3f, at caller %.3f" % scores)
    assert min(scores) > .85
    return heard


async def main():
    HOME.mkdir(mode=0o700)
    p, apple = Company(), Apple()
    lab = Lab(p, apple)
    async with await asyncio.start_server(p.serve, IP, 5061, ssl=tls()), await apple.listen():
        apple.private("line.json", json.dumps(dict(server="company.test", user="alice",
                                                   password=p.o["password"])).encode())
        try:
            await lab.cases()
        finally:
            if lab.server and lab.server.returncode is None:
                lab.server.terminate()
                await asyncio.wait_for(lab.server.wait(), 15)


asyncio.run(asyncio.wait_for(main(), 480))
