import asyncio
import json
import os
import re
import socket
import ssl
import struct
import subprocess
import tempfile
import time
import wave
from pathlib import Path
from unittest.mock import patch

import numpy as np

import test_calls
import test_call_push

setUpModule = test_calls.setUpModule
LOCAL = "127.0.0.1"


async def until(predicate):
    async with asyncio.timeout(5):
        while not predicate():
            await asyncio.sleep(.005)


class Home(test_calls.RealCase, test_call_push.PushService):
    async def asyncSetUp(self):
        self.home = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.enterContext(patch.object(Path, "home", return_value=self.home))
        self.settings = self.home / ".ozen-calls"
        self.settings.mkdir(mode=0o700)
        cert, key = self.home / "cert.pem", self.home / "key.pem"
        subprocess.run(["openssl", "req", "-x509", "-newkey", "ec", "-nodes",
                        "-pkeyopt", "ec_paramgen_curve:prime256v1", "-subj", "/CN=localhost",
                        "-addext", "subjectAltName=IP:127.0.0.1", "-keyout", key, "-out", cert, "-days", "1"],
                       check=True, timeout=10, stderr=subprocess.DEVNULL)
        self.enterContext(patch.dict(os.environ, SSL_CERT_FILE=str(cert)))
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        context.load_cert_chain(cert, key)
        self.connections = asyncio.Queue()
        server = await asyncio.start_server(lambda r, w: self.connections.put_nowait((r, w)), LOCAL, 0, ssl=context)
        self.addCleanup(server.close)
        self.address = f"{LOCAL}:{server.sockets[0].getsockname()[1]}"
        self.media = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.addCleanup(self.media.close)
        self.media.bind((LOCAL, 0))
        self.media.setblocking(False)
        self.enterContext(patch.object(test_calls.S, "problem_dir", str(self.home)))
        self.options = {"cert_dir": str(self.home)}
        self.server = None
        self.open = []

    async def asyncTearDown(self):
        if self.server:
            await super().asyncTearDown()

    async def expect(self, prefix):
        async with asyncio.timeout(5):
            head = (await self.reader.readuntil(b"\r\n\r\n")).decode()
            self.assertTrue(head.startswith(prefix), head.splitlines()[0])
            size = int(re.search(r"Content-Length: (\d+)", head)[1])
            return head + (await self.reader.readexactly(size)).decode()

    async def register(self, refuse=False):
        self.reader, self.writer = await asyncio.wait_for(self.connections.get(), 5)
        self.addCleanup(self.writer.close)
        for first in (True, False):
            request = await self.expect("REGISTER ")
            headers = "".join(line + "\r\n" for line in request.splitlines()
                              if line.startswith(("Via:", "From:", "To:", "Call-ID:", "CSeq:")))
            self.contact = re.search(r"Contact: <([^>]+)>", request)[1]
            if first:
                status = "401 Unauthorized"
                extra = 'WWW-Authenticate: Digest realm="test", nonce="sample", algorithm=SHA-256, qop="auth"'
            else:
                self.assertIn("Authorization: Digest ", request)
                status = "403 Forbidden" if refuse else "200 OK"
                extra = f"Contact: <{self.contact}>;expires=120"
            self.writer.write(f"SIP/2.0 {status}\r\n{headers}{extra}\r\nContent-Length: 0\r\n\r\n".encode())
            await self.writer.drain()

    async def setup_line(self, refuse=False):
        import home_calls
        with patch("builtins.input", side_effect=[self.address, "alice"]), patch("getpass.getpass", return_value="sample"):
            setup = asyncio.create_task(home_calls.setup())
            await self.register(refuse)
            result = await asyncio.wait_for(setup, 3)
            self.assertEqual(result, not refuse)

    async def test_refused_login_is_not_saved(self):
        await self.setup_line(True)
        self.assertFalse((self.settings / "line.json").exists())

    def signal(self, method, call="one", tag=""):
        body = ""
        if method == "INVITE":
            body = (f"v=0\r\no=- 1 1 IN IP4 {LOCAL}\r\ns=-\r\nc=IN IP4 {LOCAL}\r\nt=0 0\r\n"
                    f"m=audio {self.media.getsockname()[1]} RTP/AVP 0\r\na=ptime:20\r\n")
        msg = (f"{method} {self.contact} SIP/2.0\r\nVia: SIP/2.0/TLS {LOCAL};branch=z9hG4bK{call}\r\n"
               f"From: <sip:+12345@example.test>;tag=abc\r\nTo: <sip:alice@example.test>{tag}\r\n"
               f"Call-ID: {call}\r\nCSeq: 1 {method}\r\nContact: <sip:bob@{LOCAL}>\r\n"
               f"Content-Type: application/sdp\r\nContent-Length: {len(body)}\r\n\r\n{body}")
        self.writer.write(msg.encode())

    async def start(self):
        await super().asyncSetUp()
        await self.register()
        await until(lambda: self.hub.status and self.hub.status["line"])

    async def ring(self, call="one"):
        self.posts.clear()
        self.invited = time.monotonic()
        self.signal("INVITE", call)
        await self.expect("SIP/2.0 100")
        await self.expect("SIP/2.0 180")
        await until(lambda: self.posts)
        self.push_time = self.posts.received - self.invited
        self.assertEqual(len(self.posts), 1)
        self.call_id = self.posts[0][1]["call"]
        self.assertEqual(self.posts[0][1]["from"], "+12345")

    async def state(self, ws, state):
        async with asyncio.timeout(4):
            while True:
                frame = await self.frame(ws)
                if frame.get("id") == self.call_id:
                    self.assertEqual(frame["state"], state)
                    return frame

    async def answer(self, early=False, call="one"):
        ws = await self.phone()
        if not early:
            ring = await self.state(ws, "ringing")
            self.assertEqual((ring["source"], ring["from"]), ("line", "+12345"))
        self.answered = time.monotonic()
        await ws.send(json.dumps(dict(type="answer", id=self.call_id)))
        if early:
            await self.state(ws, "ringing")
        await self.state(ws, "connected")
        ok = await self.expect("SIP/2.0 200")
        self.signal("ACK", call, re.search(r"To: .*?(;tag=\w+)", ok)[1])
        self.destination = LOCAL, int(re.search(r"m=audio (\d+)", ok)[1])
        return ws

    def prepare_speech(self):
        from phone_line import Audio

        def clip_frames(speaker):
            folder = Path(__file__).resolve().parents[1] / "Tests/OzenPlatformTests/Fixtures"
            with wave.open(str(folder / f"speaker{speaker}_clip1.wav")) as clip:
                pcm = np.frombuffer(clip.readframes(clip.getnframes()), "<i2")
            frames = pcm[:len(pcm)//320*320].reshape(-1, 320)
            start = np.argmax(np.abs(frames[:-60].astype(float)).sum(axis=1))
            return frames[start:start + 60]

        self.samples = clip_frames("A")
        self.replies = [frame.tobytes() for frame in clip_frames("B")]
        codec = Audio(0)
        self.packets = [codec.encode(frame.tobytes()) for frame in self.samples]
        self.expected = b"".join(codec.decode(packet) for packet in self.packets)
        encoder = Audio(0)
        self.expected_reply = b"".join(encoder.encode(reply) for reply in self.replies)

    async def speech(self, ws):
        async def send():
            for i, (packet, reply) in enumerate(zip(self.packets, self.replies)):
                self.media.sendto(struct.pack("!BBHII", 128, 0, i, 160*i, 42) + packet, self.destination)
                await ws.send(reply)
                await asyncio.sleep(.02)

        async def receive(phone):
            result = bytearray()
            for i in range(len(self.samples)):
                if phone:
                    block = await ws.recv()
                else:
                    block = (await asyncio.get_running_loop().sock_recv(self.media, 1024))[12:]
                if not i:
                    first = time.monotonic() - self.answered
                    self.assertTrue(any(block) if phone else block != bytes([255])*160)
                result.extend(block)
            return first, bytes(result)

        async with asyncio.timeout(5):
            _, (forward, heard), (back, reply) = await asyncio.gather(send(), receive(True), receive(False))
        self.assertTrue(heard == self.expected)
        source = self.samples.flatten().astype(float)[:-128]
        score = np.corrcoef(source, np.frombuffer(heard, "<i2")[128:])[0, 1]
        self.assertGreater(score, .90)
        self.assertTrue(reply == self.expected_reply)
        print(f"push {1000*self.push_time:.1f} ms, phone {1000*forward:.1f} ms, caller {1000*back:.1f} ms, r={score:.3f}")

    async def test_call(self):
        self.prepare_speech()
        await self.setup_line()
        self.assertEqual((self.settings / "line.json").stat().st_mode & 0o777, 0o600)
        await self.start_push(self.settings)
        page = self.home / "pairing.html"
        page.write_text("<h1>Pair</h1>")

        class Posts(list):
            def append(self, post):
                self.received = time.monotonic()
                super().append(post)

        self.posts = Posts()
        await self.start()
        phone = await self.phone()
        await phone.send(json.dumps(dict(type="device", push="ab" * 32, sandbox=True)))
        await until(lambda: self.hub.status["push"])
        async with asyncio.timeout(3):
            while True:
                report = await self.frame(phone)
                if report["type"] == "call_status" and report["push"]:
                    break
        self.assertTrue(report["line"])
        self.assertEqual(report["phones"], 1)
        self.assertGreater(report["checked"], 0)
        await until(lambda: "1 phone" in page.read_text())
        self.assertEqual(page.read_text().count("1 phone"), 1)
        import home_calls
        with patch("builtins.print") as display:
            home_calls.show()
            display.assert_called_once_with(home_calls.summary(report))
        await phone.close()
        await until(lambda: not self.hub.phones)
        await self.ring()
        ws = await self.answer()
        await self.speech(ws)
        self.signal("INVITE", "two")
        await self.expect("SIP/2.0 486")
        self.assertEqual(len(self.posts), 1)
        await ws.send(json.dumps(dict(type="hang_up", id=self.call_id)))
        await self.expect("BYE ")
        await ws.close()
        await self.ring("cancel")
        self.signal("CANCEL", "cancel")
        await self.expect("SIP/2.0 200")
        await self.expect("SIP/2.0 487")
        ws = await self.phone()
        self.assertEqual((await self.state(ws, "ended"))["reason"], "caller_left")
        await ws.close()
        await until(lambda: not self.hub.phones)
        with patch.object(test_calls.C, "RING_SECONDS", .4):
            await self.ring("missed")
            await self.expect("SIP/2.0 480")
        await self.ring("retry")
        lost = await self.phone()
        await self.state(lost, "ringing")
        registration = json.dumps(dict(type="device", push="ab" * 32, sandbox=True))
        await lost.send(registration)
        lost.transport.pause_reading()
        started = time.monotonic()
        await lost.send(json.dumps(dict(type="answer", id=self.call_id)))
        ok = await self.expect("SIP/2.0 200")
        self.signal("ACK", "retry", re.search(r"To: .*?(;tag=\w+)", ok)[1])
        self.destination = LOCAL, int(re.search(r"m=audio (\d+)", ok)[1])
        lost.transport.abort()
        await until(lambda: not self.hub.phones)
        ws = await self.phone()
        await ws.send(registration)
        self.answered = started
        await ws.send(json.dumps(dict(type="answer", id=self.call_id)))
        await self.state(ws, "connected")
        self.assertLess(time.monotonic() - started, 10)
        await self.speech(ws)
        with self.assertRaises(asyncio.TimeoutError):
            await asyncio.wait_for(self.reader.read(1), .1)
        await ws.send(json.dumps(dict(type="hang_up", id=self.call_id)))
        await self.expect("BYE ")
        await ws.close()
        await self.ring("early")
        ws = await self.answer(True, "early")
        await self.speech(ws)
        self.writer.transport.abort()
        await self.state(ws, "ended")
        async with asyncio.timeout(3):
            while True:
                report = await self.frame(ws)
                if report["type"] == "call_status" and not report["line"]:
                    break
        self.assertTrue(report["push"])
        await ws.close()
        await self.register()
        await until(lambda: self.hub.status["line"])
        await self.ring("again")
        await self.answer(call="again")
        self.server.cancel()
        await asyncio.wait_for(self.expect("BYE "), 3)
        await until(self.server.done)
        await self.start()
        await self.ring("restart")
        ws = await self.answer(call="restart")
        await self.speech(ws)
        await ws.send(json.dumps(dict(type="hang_up", id=self.call_id)))
        await self.expect("BYE ")

    async def test_broken_push_does_not_stop_line(self):
        await self.setup_line()
        self.private_file("push.json", "{")
        await self.start()
        self.assertFalse(self.hub.status["push"])
        ws = await self.phone()
        self.signal("INVITE")
        await self.expect("SIP/2.0 100")
        await self.expect("SIP/2.0 180")
        async with asyncio.timeout(3):
            while (await self.frame(ws)).get("state") != "ringing":
                pass
        self.server.cancel()
        await self.expect("SIP/2.0 480")

    def private_file(self, name, value):
        path = self.settings / name
        path.write_text(value)
        path.chmod(0o600)

    async def test_broken_line_does_not_stop_push_or_links(self):
        await self.start_push(self.settings)
        self.private_file("line.json", "{}")
        await super().asyncSetUp()
        phone = await self.phone()
        await phone.send(json.dumps(dict(type="device", push="ab" * 32, sandbox=True)))
        await until(lambda: self.hub.status and self.hub.status["push"])
        self.assertFalse(self.hub.status["line"])
        await self.dial()
        await until(lambda: self.posts)
        self.assertEqual(self.posts[0][1]["from"], "")

    async def test_settings_must_be_private(self):
        import home_calls
        self.settings.chmod(0o755)
        with patch("builtins.input") as ask:
            self.assertFalse(await home_calls.setup())
            ask.assert_not_called()

    async def test_refusals_survive_restart(self):
        await self.setup_line()
        page = self.home / "pairing.html"
        page.write_text("<h1>Pair</h1>")
        await super().asyncSetUp()
        await self.register(True)
        await self.register(True)
        import home_calls
        await until(lambda: home_calls.quiet_seconds() > 3590)
        await until(lambda: "refused the password" in page.read_text())
        self.hub.note_wake("Could not wake the phone.")
        self.hub.note_wake("")
        self.assertEqual(page.read_text().count("refused the password"), 1)
        self.assertNotIn("line was", page.read_text())
        ws = await self.phone()
        status = await self.frame(ws)
        self.assertIn("refused the password", status["message"])
        await ws.close()
        self.server.cancel()
        await until(self.server.done)
        await super().asyncSetUp()
        await until(lambda: self.hub.status and "refused the password" in self.hub.status["message"])
        with self.assertRaises(asyncio.TimeoutError):
            await asyncio.wait_for(self.connections.get(), .2)

    async def test_two_new_attempts_after_each_hour(self):
        import home_calls
        with patch.object(home_calls, "now", return_value=10000) as clock:
            for start in (10000, 13600):
                clock.return_value = start
                self.assertEqual(home_calls.quiet_seconds(), 0)
                home_calls.record_refusal()
                self.assertEqual(home_calls.quiet_seconds(), 0)
                home_calls.record_refusal()
                self.assertEqual(home_calls.quiet_seconds(), 3600)
                clock.return_value += 3599
                self.assertEqual(home_calls.quiet_seconds(), 1)
