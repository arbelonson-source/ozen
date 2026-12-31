import asyncio
import os
import struct
import tempfile
import unittest
import uuid
from pathlib import Path

from phone_line import PhoneLine, configuration


class Caller:
    def __init__(self):
        self.events = asyncio.Queue()
        self.audio = asyncio.Queue()
        self.done = asyncio.Event()

    def __aiter__(self):
        return self

    async def __anext__(self):
        return await self.events.get()

    def send_sound(self, frame):
        self.audio.put_nowait(frame)

    def hang_up(self):
        self.done.set()


class Bridge(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.calls = []
        self.line = PhoneLine(("127.0.0.1", 5060), "alice", "example.test", "fixture", self)
        await self.line.listen()
        self.addAsyncCleanup(self.line.close)
        self.line.valid_until = asyncio.get_running_loop().time() + 90

    def offer(self, source, name, number):
        self.calls.append((source, name, number))
        self.caller = Caller()
        self.caller.events.put_nowait({"type": "ringing"})
        return self.caller

    async def open(self, port):
        reader, writer = await asyncio.wait_for(asyncio.open_connection("127.0.0.1", port), 2)
        self.addCleanup(writer.close)
        return reader, writer

    async def invite(self, token=None, pres="allowed_not_screened", privacy="none"):
        r, w = await self.open(self.line.agi_port)
        w.write(
            (
                f"agi_request: agi://127.0.0.1/line\nagi_arg_1: {token or self.line.token}\n"
                f"agi_callerid: +123456789\nagi_arg_2: {pres}\nagi_arg_3: {privacy}\n"
                "agi_dnid: 99999\nagi_diversion: 5555\n\n"
            ).encode()
        )
        return r, w

    async def ring(self, **kwargs):
        r, w = await self.invite(**kwargs)
        self.assertEqual(await asyncio.wait_for(r.readline(), 2), b"EXEC Ringing\n")
        w.write(b"200 result=0\n")
        return r, w

    async def answer(self):
        r, w = await self.ring()
        self.assertEqual(self.calls, [("line", "Phone caller", "+123456789")])
        with self.assertRaises(asyncio.TimeoutError):
            await asyncio.wait_for(r.readline(), 0.08)
        self.caller.events.put_nowait({"type": "connected"})
        self.assertEqual(await asyncio.wait_for(r.readline(), 2), b"EXEC Answer 0,i\n")
        w.write(b"200 result=0\n")
        command = (await asyncio.wait_for(r.readline(), 2)).decode().strip()
        self.assertTrue(command.startswith("EXEC AudioSocket "))
        key, address = command.split()[2].split(",")
        self.assertEqual(address, f"127.0.0.1:{self.line.audio_port}")
        audio, tx = await self.open(self.line.audio_port)
        tx.write(b"\x01\x00\x10" + uuid.UUID(key).bytes)
        return audio, tx

    async def test_wrong_token_and_unregistered(self):
        r, _ = await self.invite("bad")
        self.assertFalse(await asyncio.wait_for(r.read(), 2))
        self.line.valid_until = 0
        r, _ = await self.invite()
        self.assertFalse(await asyncio.wait_for(r.read(), 2))
        self.assertFalse(self.calls)

    async def test_cancel_withheld(self):
        _, w = await self.ring(pres="prohib")
        self.assertEqual(self.calls[0][2], "")
        w.write(b"HANGUP\n")
        await asyncio.wait_for(self.caller.done.wait(), 2)

    async def test_decline(self):
        r, _ = await self.ring(privacy="id")
        self.assertEqual(self.calls[0][2], "")
        self.caller.events.put_nowait({"type": "ended", "reason": "declined"})
        self.assertEqual(await asyncio.wait_for(r.read(), 2), b"")

    async def test_audio_and_remote_hangup(self):
        r, w = await self.answer()
        self.assertEqual(await asyncio.wait_for(r.readexactly(323), 2), b"\x10\x01@" + bytes(320))
        w.write(b"\x03\0\x015\x10\x01@" + b"\x01\x02" * 160)
        self.assertEqual(await asyncio.wait_for(self.caller.audio.get(), 2), b"\x01\x02" * 320)
        self.caller.events.put_nowait(b"\x03\x04" * 320)
        for _ in range(10):
            if (await asyncio.wait_for(r.readexactly(323), 2))[3:] == b"\x03\x04" * 160:
                break
        else:
            self.fail("No voice returned")
        w.close()
        await asyncio.wait_for(self.caller.done.wait(), 2)

    async def test_phone_hangup_and_wrong_audio_id(self):
        r, _ = await self.answer()
        other, tx = await self.open(self.line.audio_port)
        tx.write(b"\x01\x00\x10" + bytes(16))
        self.assertFalse(await asyncio.wait_for(other.read(), 2))
        self.caller.events.put_nowait({"type": "ended"})
        await asyncio.wait_for(self.caller.done.wait(), 2)
        await asyncio.wait_for(r.read(), 2)

    def test_config(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            configuration(root, self.line)
            self.assertEqual((root / "password.conf").stat().st_mode & 0o777, 0o600)
            self.assertNotIn("Dial(", (root / "extensions.conf").read_text())
            self.assertIn("autoload=no", (root / "modules.conf").read_text())
            self.line.password = "bad\n[context]"
            with self.assertRaises(ValueError):
                configuration(root, self.line)

    async def test_two_refusals_pause_and_report(self):
        from unittest.mock import AsyncMock, Mock, patch

        with tempfile.TemporaryDirectory() as folder:
            line = self.line
            line.pause = Path(folder) / "retry"
            line.process = Mock(returncode=None)
            line.cli = AsyncMock(return_value="company Rejected")
            line.restart = AsyncMock()
            line.note_problem = Mock()
            with patch("asyncio.sleep", new=AsyncMock()):
                await asyncio.wait_for(line.watch(), 2)
            line.process = None
            line.restart.assert_awaited_once()
            self.assertTrue(line.refused and line.pause.exists())
            self.assertTrue(line.login.is_set() and line.lost.is_set())
            self.assertIn("one hour", line.status["message"])
            line.note_problem.assert_called_once_with(line.status["message"], "phone_line")

    async def test_stale_registration_is_not_ready(self):
        from unittest.mock import Mock

        line = self.line
        line.process = Mock(returncode=1)
        line.note_problem = Mock()
        await asyncio.wait_for(line.watch(), 2)
        line.process = None
        self.assertFalse(line.status["line"])
        self.assertTrue(line.lost.is_set())
        self.assertEqual(line.valid_until, 0)
        line.note_problem.assert_called_once()

    async def test_busy_and_unavailable_do_not_answer(self):
        for state in ("busy", "unavailable"):
            r, _ = await self.ring()
            self.caller.events.put_nowait({"type": state})
            self.assertEqual(await asyncio.wait_for(r.read(), 2), b"")
            self.assertTrue(self.caller.done.is_set())

    async def test_wrong_session_cannot_take_the_sound(self):
        r, w = await self.ring()
        self.caller.events.put_nowait({"type": "connected"})
        await asyncio.wait_for(r.readline(), 2)
        w.write(b"200 result=0\n")
        await asyncio.wait_for(r.readline(), 2)
        audio, tx = await self.open(self.line.audio_port)
        tx.write(b"\x01\x00\x10" + uuid.uuid4().bytes)
        self.assertFalse(await asyncio.wait_for(audio.read(), 2))
        self.caller.events.put_nowait({"type": "ended"})
        await asyncio.wait_for(self.caller.done.wait(), 2)

    def test_provider_name_and_secure_signaling(self):
        import ssl

        self.line.tls = ssl.create_default_context()
        self.line.provider = ("127.0.0.1", 5061)
        with tempfile.TemporaryDirectory() as folder:
            configuration(Path(folder), self.line)
            config = (Path(folder) / "pjsip.conf").read_text()
            for expected in (
                "verify_server=yes",
                "protocol=tls",
                "match=example.test",
                "srv_lookups=yes",
                "media_encryption=sdes",
                "allow_transfer=no",
            ):
                self.assertIn(expected, config)
            self.assertNotIn("fixture", config)
            self.assertNotIn(":5061", config)

    async def test_sign_in_outlasts_a_missed_twenty_second_check(self):
        from unittest.mock import AsyncMock, Mock

        line = self.line
        line.process = Mock(returncode=None)
        line.cli = AsyncMock(side_effect=["company Registered", "peers Avail"])
        line.monitor = asyncio.create_task(line.watch())
        await asyncio.wait_for(line.login.wait(), 2)
        line.process = None
        self.assertGreater(line.valid_until - asyncio.get_running_loop().time(), 40)

    async def test_early_sound_is_not_forwarded(self):
        r, w = await self.ring()
        self.caller.events.put_nowait(bytes([1,2])*320)
        with self.assertRaises(asyncio.TimeoutError):
            await asyncio.wait_for(r.readline(), .1)
        w.close()
        await asyncio.wait_for(self.caller.done.wait(), 2)
