import asyncio
import json
import os
import re
import uuid
import struct
import phone_line
from types import SimpleNamespace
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
        self.connections = asyncio.Queue()
        self.address = LOCAL
        async def launch(line):
            line.process = SimpleNamespace(returncode=None)
            line.sip = line
            line.response = asyncio.get_running_loop().create_future()
            self.connections.put_nowait(line)

        async def cli(line, command):
            return await line.response

        async def stop(line):
            if line.process:
                line.process.returncode = 0

        self.enterContext(patch.object(phone_line.PhoneLine, "launch", launch))
        self.enterContext(patch.object(phone_line.PhoneLine, "cli", cli))
        self.enterContext(patch.object(phone_line.PhoneLine, "stop", stop))
        self.enterContext(patch.object(phone_line.PhoneLine, "installation", autospec=True, side_effect=lambda line: setattr(line, "exe", "test")))
        self.enterContext(patch.object(test_calls.S, "problem_dir", str(self.home)))
        self.options = {"cert_dir": str(self.home)}
        self.server = None
        self.open = []

    async def asyncTearDown(self):
        if self.server:
            await super().asyncTearDown()

    async def expect(self, command):
        self.assertEqual(await asyncio.wait_for(self.reader.readline(), 3), command)
        if command.startswith((b"EXEC Answer", b"EXEC Ringing")):
            self.writer.write(b"200 result=0\n")

    async def register(self, refuse=False):
        self.line = await asyncio.wait_for(self.connections.get(), 5)
        self.line.auth_failed = refuse
        self.line.response.set_result("Rejected" if refuse else "Registered")

    async def invite(self):
        self.reader, self.writer = await asyncio.open_connection(LOCAL, self.line.agi_port, ssl=None)
        self.addCleanup(self.writer.close)
        self.writer.write(f"agi_arg_1: {self.line.token}\nagi_arg_2: allowed\nagi_callerid: +12345\n\n".encode())

    async def media(self):
        await self.expect(b"EXEC Answer 0,i\n")
        request = await asyncio.wait_for(self.reader.readline(), 3)
        self.assertTrue(request.startswith(b"EXEC AudioSocket "))
        key, address = request.decode().split()[2].split(",")
        self.assertEqual(address, f"{LOCAL}:{self.line.audio_port}")
        self.rx, self.tx = await asyncio.open_connection(LOCAL, self.line.audio_port, ssl=None)
        self.addCleanup(self.tx.close)
        self.tx.write(b"\x01\x00\x10" + uuid.UUID(key).bytes)

    async def goodbye(self):
        async with asyncio.timeout(3):
            while True:
                kind, data = await phone_line.packet(self.rx)
                if kind == 0:
                    self.assertEqual(data, b"")
                    break
                self.assertEqual(kind, 16)

    async def setup_line(self, refuse=False):
        import home_calls
        with patch("builtins.input", side_effect=[self.address, "alice"]), patch("getpass.getpass", return_value="sample"):
            setup = asyncio.create_task(home_calls.setup())
            await self.register(refuse)
            if refuse:
                await self.register(True)
            result = await asyncio.wait_for(setup, 3)
            self.assertEqual(result, not refuse)

    async def test_refused_login_is_not_saved(self):
        await self.setup_line(True)
        self.assertFalse((self.settings / "line.json").exists())

    async def start(self):
        await super().asyncSetUp()
        await self.register()
        await until(lambda: self.hub.status and self.hub.status["line"])

    async def ring(self, call="one"):
        self.posts.clear()
        self.invited = time.monotonic()
        await self.invite()
        await self.expect(b"EXEC Ringing\n")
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
        await self.media()
        return ws

    def prepare_speech(self):
        from phone_line import Resampler

        def clip_frames(speaker):
            folder = Path(__file__).resolve().parents[1] / "Tests/OzenPlatformTests/Fixtures"
            with wave.open(str(folder / f"speaker{speaker}_clip1.wav")) as clip:
                pcm = np.frombuffer(clip.readframes(clip.getnframes()), "<i2")
            frames = pcm[:len(pcm)//320*320].reshape(-1, 320)
            start = np.argmax(np.abs(frames[:-60].astype(float)).sum(axis=1))
            return frames[start:start + 60]

        self.samples = clip_frames("A")
        self.replies = [frame.tobytes() for frame in clip_frames("B")]
        codec = Resampler()
        self.packets = [codec.down(frame.tobytes()) for frame in self.samples]
        self.expected = b"".join(codec.up(packet) for packet in self.packets)
        encoder = Resampler()
        self.expected_reply = b"".join(encoder.down(reply) for reply in self.replies)

    async def speech(self, ws):
        async def send():
            # Give the fixed-rate audio socket a 100 ms lead over scheduler jitter.
            await ws.send(b"".join(self.replies[:5]))
            start = time.monotonic()
            for i, packet in enumerate(self.packets):
                self.tx.write(b"\x10\x01@" + packet)
                if i + 5 < len(self.replies):
                    await ws.send(self.replies[i+5])
                await asyncio.sleep(max(0, start + (i+1)*.02 - time.monotonic()))

        async def receive(phone):
            result = bytearray()
            for i in range(len(self.samples)):
                if phone:
                    block = await ws.recv()
                else:
                    while True:
                        kind, block = await phone_line.packet(self.rx)
                        self.assertEqual(kind, 16)
                        if i or any(block):
                            break
                if not i:
                    first = time.monotonic() - self.answered
                    self.assertTrue(any(block))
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
        self.assertIn("8 kHz", report["message"])
        self.assertGreater(report["checked"], 0)
        await until(lambda: "1 phone" in page.read_text())
        self.assertEqual(page.read_text().count("1 phone"), 1)
        self.assertIn("8 kHz", page.read_text())
        import home_calls
        with patch("builtins.print") as display:
            home_calls.show()
            display.assert_called_once_with(home_calls.summary(report))
            self.assertIn("8 kHz", display.call_args.args[0])
        await phone.close()
        await until(lambda: not self.hub.phones)
        await self.ring()
        ws = await self.answer()
        await self.speech(ws)
        previous = self.reader, self.writer
        await self.invite()
        await self.expect(b"EXEC Hangup 17\n")
        self.reader, self.writer = previous
        self.assertEqual(len(self.posts), 1)
        await ws.send(json.dumps(dict(type="hang_up", id=self.call_id)))
        await self.goodbye()
        await ws.close()
        await self.ring("cancel")
        self.writer.write(b"HANGUP\n")
        await self.expect(b"")
        ws = await self.phone()
        self.assertEqual((await self.state(ws, "ended"))["reason"], "caller_left")
        await ws.close()
        await until(lambda: not self.hub.phones)
        with patch.object(test_calls.C, "RING_SECONDS", .4):
            await self.ring("missed")
            await self.expect(b"EXEC Hangup 19\n")
        await self.ring("retry")
        lost = await self.phone()
        await self.state(lost, "ringing")
        registration = json.dumps(dict(type="device", push="ab" * 32, sandbox=True))
        await lost.send(registration)
        lost.transport.pause_reading()
        started = time.monotonic()
        await lost.send(json.dumps(dict(type="answer", id=self.call_id)))
        await self.media()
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
        await self.goodbye()
        await ws.close()
        await self.ring("early")
        ws = await self.answer(True, "early")
        await self.speech(ws)
        self.line.valid_until = 0
        self.line.lost.set()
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
        await asyncio.wait_for(self.goodbye(), 3)
        await until(self.server.done)
        await self.start()
        await self.ring("restart")
        ws = await self.answer(call="restart")
        await self.speech(ws)
        await ws.send(json.dumps(dict(type="hang_up", id=self.call_id)))
        await self.goodbye()

    async def test_broken_push_does_not_stop_line(self):
        await self.setup_line()
        self.private_file("push.json", "{")
        await self.start()
        self.assertFalse(self.hub.status["push"])
        ws = await self.phone()
        await self.invite()
        await self.expect(b"EXEC Ringing\n")
        async with asyncio.timeout(3):
            while (await self.frame(ws)).get("state") != "ringing":
                pass
        self.server.cancel()
        await self.expect(b"")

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
        await until(lambda: self.line.quiet_seconds() > 3590)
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
        line = phone_line.PhoneLine((LOCAL, 5061), "alice", LOCAL, "sample", None)
        line.pause = self.settings / "retry"
        for _ in range(2):
            self.assertEqual(line.quiet_seconds(), 0)
            for attempt in range(2):
                await self.register_attempt(line, attempt)
            self.assertGreater(line.quiet_seconds(), 3590)
            stamp = time.time() - 3601
            os.utime(line.pause, (stamp, stamp))

    async def register_attempt(self, line, attempt):
        if not attempt:
            await line.launch()
            line.login.clear()
            line.lost.clear()
            self.watcher = asyncio.create_task(line.watch())
        await self.register(True)
        if attempt:
            await asyncio.wait_for(self.watcher, 3)
        else:
            await until(lambda: not self.connections.empty())
            self.assertEqual(line.quiet_seconds(), 0)

    async def test_codec_problem_visible_when_signed_in(self):
        import home_calls
        status = dict(line=True, push=True, phones=1, checked=time.time(), message=phone_line.CODEC)
        self.private_file("status.json", json.dumps(status))
        with patch("builtins.print") as display:
            home_calls.show()
            display.assert_any_call(phone_line.CODEC)

    async def test_installation_and_call_problems(self):
        import home_calls
        import phone_line
        self.assertIn("Asterisk", home_calls.explain(FileNotFoundError()))
        self.assertIn("Windows", home_calls.install_help("win32"))
        self.assertIn("AUR", home_calls.install_help("linux", "arch"))
        self.assertIn("dnf", home_calls.install_help("linux", "fedora"))
        self.assertIn("apt", home_calls.install_help("linux", "ubuntu"))
        self.assertIn("Update", phone_line.OLD)
        self.assertIn("copy", phone_line.BUSY)
        self.assertIn("G.722", phone_line.CODEC)
