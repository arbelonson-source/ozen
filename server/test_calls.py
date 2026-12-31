import asyncio
import base64
import contextlib
import html
import importlib
import io
import json
import logging
import os
from pathlib import Path
import re
import shutil
import socket
import ssl
import stat
import subprocess
import sys
import tempfile
import time
import types
import unittest
import zlib
from unittest import mock

import numpy as np

fake = types.ModuleType("faster_whisper")
fake.WhisperModel = object
fake_utils = types.ModuleType("faster_whisper.utils")
fake_utils.download_model = lambda name, **kw: name
fake_vad = types.ModuleType("faster_whisper.vad")
fake_vad.VadOptions = lambda **kw: kw
fake_vad.get_speech_timestamps = lambda *a, **kw: []
sys.modules.setdefault("faster_whisper", fake)
sys.modules.setdefault("faster_whisper.vad", fake_vad)
sys.modules.setdefault("faster_whisper.utils", fake_utils)

HERE = os.path.dirname(os.path.abspath(__file__))
CODE = "example-code-123"
C = S = websockets = None


def setUpModule():
    """The other test files put an empty stand-in in place of the web socket
    library; everything here needs the real one."""
    global C, S, websockets
    ours = lambda name: name.split(".")[0] in ("websockets", "calls")
    before = {name: module for name, module in sys.modules.items() if ours(name)}
    for name in before:
        del sys.modules[name]
    websockets = importlib.import_module("websockets")
    importlib.import_module("websockets.asyncio.client")
    C = importlib.import_module("calls")
    S = importlib.import_module("ozen_server")
    patcher = mock.patch.object(S, "websockets", websockets)
    patcher.start()

    def restore():
        patcher.stop()
        for name in [name for name in sys.modules if ours(name)]:
            del sys.modules[name]
        sys.modules.update(before)

    unittest.addModuleCleanup(restore)


def page_text():
    with open(os.path.join(HERE, "call-page.html"), encoding="utf-8") as f:
        return f.read()


def sound(seconds, seed=1):
    return np.random.default_rng(seed).integers(-20000, 20000, int(seconds * 16000), dtype="<i2").tobytes()


def frames_of(pcm, size=1280):
    return [pcm[i:i + size] for i in range(0, len(pcm), size)]


class Wire:
    """A web socket with no network behind it."""
    remote_address = ("192.0.2.7", 50000)

    def __init__(self, link=None):
        self.incoming, self.sent, self.closed, self.aborted = asyncio.Queue(), [], None, False
        self.call_link = link
        self.protocol = types.SimpleNamespace(max_message_size=None)
        self.transport = types.SimpleNamespace(
            abort=self.abort, get_write_buffer_size=lambda: 0, set_write_buffer_limits=lambda high: None,
            get_extra_info=lambda name: None)
        self.reading = asyncio.Event()
        self.reading.set()

    def abort(self):
        self.aborted = True
        self.incoming.put_nowait(None)

    def say(self, **frame):
        self.incoming.put_nowait(json.dumps(frame))

    def hear(self, frame):
        self.incoming.put_nowait(frame)

    async def recv_streaming(self):
        message = await self.incoming.get()
        if message is None:
            raise C.ConnectionClosed(None, None)
        yield message

    async def __aiter__(self):
        with contextlib.suppress(C.ConnectionClosed):
            while True:
                async for message in self.recv_streaming():
                    yield message

    async def send(self, message):
        await self.reading.wait()
        self.sent.append(message)

    async def close(self, code=1000, reason=""):
        self.closed = code
        self.incoming.put_nowait(None)

    @property
    def told(self):
        return [json.loads(m) for m in self.sent if isinstance(m, str)]

    @property
    def heard(self):
        return b"".join(m for m in self.sent if isinstance(m, bytes))

    def states(self):
        return [(f.get("state"), f.get("reason")) if f["type"] == "call" else f["type"] for f in self.told]


async def settle():
    for _ in range(30):
        await asyncio.sleep(0)


class HubCase(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder, self.now = folder.name, 1000.0
        self.hub = C.Calls(self.folder, "v9", clock=lambda: self.now)
        self.tasks = []
        self.enterContext(mock.patch.object(C, "FLOOD_PAUSE", 0))
        self.logged = io.StringIO()
        handler = logging.StreamHandler(self.logged)
        C.log.addHandler(handler)
        self.addCleanup(C.log.removeHandler, handler)
        level, spread = C.log.level, C.log.propagate
        C.log.setLevel(logging.INFO)
        C.log.propagate = False
        self.addCleanup(C.log.setLevel, level)
        self.addCleanup(setattr, C.log, "propagate", spread)

    async def asyncTearDown(self):
        for task in self.tasks:
            task.cancel()
        await asyncio.gather(*self.tasks, return_exceptions=True)
        if self.hub.call:
            self.hub.call.stop_timers()

    async def phone(self, name="Savta"):
        wire = Wire()
        self.tasks.append(asyncio.create_task(self.hub.phone(wire, {"type": "hello", "name": name})))
        await settle()
        return wire

    async def caller(self, name="Dana", link=None):
        wire = Wire(link or self.hub.links[0])
        self.tasks.append(asyncio.create_task(self.hub.browser(wire)))
        wire.say(type="hello", name=name, language="he")
        await settle()
        return wire

    async def answer(self, phone):
        phone.say(type="answer", id=self.hub.call.id)
        await settle()

    async def connected(self):
        phone, caller = await self.phone(), await self.caller()
        await self.answer(phone)
        return phone, caller


class OneCall(HubCase):
    async def test_a_phone_that_asks_for_calls_gets_a_private_path_and_no_speech_model(self):
        phone = await self.phone()
        self.assertEqual(phone.told, [{"type": "ready", "version": 1, "server": "v9", "model": "",
                                       "calls": {"protocol": 1, "path": self.hub.links[0].path}}])
        self.assertRegex(self.hub.links[0].path, r"^/call/[A-Za-z0-9_-]{22}$")

    async def test_a_call_rings_is_answered_and_ends(self):
        phone, caller = await self.phone(), await self.caller()
        call = self.hub.call.id
        self.assertEqual(phone.told[-1], {"type": "call", "id": call, "state": "ringing", "source": "link", "name": "Dana"})
        self.assertEqual(caller.told, [{"type": "ringing"}])
        await self.answer(phone)
        self.assertEqual(phone.told[-1], {"type": "call", "id": call, "state": "connected", "source": "link", "name": "Dana"})
        self.assertEqual(caller.told[-1], {"type": "connected", "name": "Savta"})
        phone.say(type="say", id=call, text="Come at five")
        phone.say(type="heard", id=call, text="when should we come")
        phone.say(type="hang_up", id=call)
        await settle()
        self.assertEqual(caller.told[-3:], [{"type": "say", "text": "Come at five"}, {"type": "heard", "text": "when should we come"},
                                            {"type": "ended", "reason": "hung_up"}])
        self.assertEqual(phone.states()[-1], ("ended", "hung_up"))
        self.assertEqual(caller.closed, 1000)

    async def test_sound_goes_both_ways_unchanged(self):
        phone, caller = await self.connected()
        there, back = sound(0.9, 1), sound(0.9, 2)
        for a, b in zip(frames_of(there), frames_of(back)):
            caller.hear(a)
            phone.hear(b)
            await settle()
        self.assertEqual(phone.heard, there)
        self.assertEqual(caller.heard, back)

    async def test_every_phone_rings_and_only_the_first_answer_wins(self):
        first, second = await self.phone("A"), await self.phone("B")
        caller = await self.caller()
        call = self.hub.call.id
        first.say(type="answer", id=call)
        second.say(type="answer", id=call)
        await settle()
        self.assertEqual(first.states()[1:], [("ringing", None), ("connected", None)])
        self.assertEqual(second.states()[1:], [("ringing", None), ("ended", "answered_elsewhere")])
        self.assertEqual(caller.told[-1], {"type": "connected", "name": "A"})
        second.hear(sound(0.1))
        second.say(type="say", id=call, text="from the wrong phone")
        second.say(type="hang_up", id=call)
        await settle()
        self.assertEqual((caller.heard, caller.states()), (b"", ["ringing", "connected"]))

    async def test_one_phone_that_declines_leaves_the_others_ringing(self):
        asleep, awake = await self.phone(), await self.phone()
        caller = await self.caller()
        call = self.hub.call.id
        asleep.say(type="decline", id=call)
        await settle()
        self.assertEqual(asleep.states()[-1], ("ended", "declined"))
        self.assertEqual((awake.states()[-1], caller.states()), (("ringing", None), ["ringing"]))
        asleep.say(type="answer", id=call)
        await settle()
        self.assertIsNone(self.hub.call.phone)
        awake.say(type="decline", id=call)
        await settle()
        self.assertIsNone(self.hub.call)
        self.assertEqual(asleep.states()[1:], [("ringing", None), ("ended", "declined")])

    async def test_the_caller_cant_tell_a_declined_call_from_one_nobody_heard(self):
        phone, caller = await self.phone(), await self.caller()
        phone.say(type="decline", id=self.hub.call.id)
        await settle()
        with mock.patch.object(C, "RING_SECONDS", 0.01):
            other = await self.caller()
            await asyncio.sleep(0.05)
        self.assertEqual(caller.told, other.told)
        self.assertEqual(phone.states()[1:], [("ringing", None), ("ended", "declined"), ("ringing", None), ("ended", "no_answer")])

    async def test_nobody_on_the_line_and_a_line_in_use(self):
        phone = await self.phone()
        link = self.hub.links[0]
        phone.abort()
        await settle()
        self.assertEqual((await self.caller(link=link)).told, [{"type": "unavailable"}])
        phone, _ = await self.connected()
        self.assertEqual((await self.caller()).told, [{"type": "busy"}])
        self.assertEqual(phone.states()[-1], ("connected", None))

    async def test_a_second_caller_doesnt_ring_while_the_first_does(self):
        phone, _ = await self.phone(), await self.caller()
        self.assertEqual((await self.caller()).told, [{"type": "busy"}])
        self.assertEqual(phone.states().count(("ringing", None)), 1)

    async def test_a_phone_that_connects_while_it_rings_rings_too(self):
        first, _ = await self.phone(), await self.caller()
        late = await self.phone()
        self.assertEqual(late.states(), ["ready", ("ringing", None)])
        await self.answer(late)
        self.assertEqual(first.states()[-1], ("ended", "answered_elsewhere"))

    async def test_a_phone_or_a_caller_that_vanishes_ends_the_call_for_the_other(self):
        phone, caller = await self.connected()
        caller.abort()
        await settle()
        self.assertEqual(phone.states()[-1], ("ended", "caller_left"))
        caller = await self.caller()
        await self.answer(phone)
        phone.abort()
        await settle()
        self.assertEqual(caller.told[-1], {"type": "ended", "reason": "line_lost"})
        self.assertIsNone(self.hub.call)

    async def test_the_last_ringing_phone_that_vanishes_ends_the_ring(self):
        one, two = await self.phone(), await self.phone()
        caller = await self.caller()
        one.abort()
        await settle()
        self.assertEqual(caller.states(), ["ringing"])
        two.abort()
        await settle()
        self.assertEqual(caller.told[-1], {"type": "ended", "reason": "line_lost"})

    async def test_both_sides_hear_that_the_line_is_alive_while_there_is_a_call(self):
        with mock.patch.object(C, "ALIVE_SECONDS", 0.02, create=True):
            phone = await self.phone()
            await asyncio.sleep(0.1)
            self.assertEqual(phone.states(), ["ready"], "an idle phone isn't woken every few seconds for nothing")
            caller = await self.caller()
            await asyncio.sleep(0.1)
            for wire in (phone, caller):
                self.assertGreaterEqual(wire.told.count({"type": "alive"}), 2, "while it rings")
            await self.answer(phone)
            before = [wire.told.count({"type": "alive"}) for wire in (phone, caller)]
            await asyncio.sleep(0.1)
            for wire, count in zip((phone, caller), before):
                self.assertGreaterEqual(wire.told.count({"type": "alive"}), count + 2)
            phone.say(type="hang_up", id=self.hub.call.id)
            await settle()
            count = len(phone.told)
            await asyncio.sleep(0.1)
            self.assertEqual(len(phone.told), count)
            line = self.hub.offer("line")
            await asyncio.sleep(0.1)
            self.assertEqual([frame for frame, _ in line.items], [{"type": "ringing"}], "another program knows by itself")

    async def test_both_sides_hear_a_minute_before_the_longest_call_ends(self):
        with mock.patch.object(C, "LONGEST_CALL_SECONDS", 60.1):
            phone, caller = await self.connected()
            self.assertEqual(caller.states()[-1], "connected")
            await asyncio.sleep(0.2)
            self.assertEqual(phone.told[-1]["state"], "ending")
            self.assertEqual((phone.told[-1]["seconds"], caller.told[-1]), (60, {"type": "ending", "seconds": 60}))
        phone.say(type="hang_up", id=self.hub.call.id)
        await settle()
        with mock.patch.object(C, "LONGEST_CALL_SECONDS", 0.05):
            phone, caller = await self.connected()
            await asyncio.sleep(0.2)
        self.assertEqual((phone.states()[-1], caller.states()[-1]), (("ended", "hung_up"), "ended"))

    async def test_the_log_says_only_that_a_call_began_and_ended_and_how_long_it_was(self):
        phone, caller = await self.phone("Savta Ruti"), await self.caller("Dana Levi")
        await self.answer(phone)
        phone.say(type="say", id=self.hub.call.id, text="secret words")
        await settle()
        self.now += 75
        caller.say(type="hang_up")
        await settle()
        self.assertEqual(self.logged.getvalue().splitlines(),
                         ["line from ('192.0.2.7', 50000): unknown app", "call began", "call ended after 75 s"])


class AnotherProgramCalls(HubCase):
    """What phone_line.py does, through the same door as the browser."""

    async def collect(self, caller):
        got = []

        async def read():
            async for event in caller:
                got.append(event)
            got.append("over")

        self.tasks.append(asyncio.create_task(read()))
        await settle()
        return got

    async def test_an_ordinary_call_rings_with_its_number_and_is_answered(self):
        phone = await self.phone()
        caller = self.hub.offer("line", number="+972 3-123-4567")
        got = await self.collect(caller)
        call = self.hub.call.id
        self.assertEqual(phone.told[-1], {"type": "call", "id": call, "state": "ringing", "source": "line", "name": "",
                                          "from": "+97231234567"})
        self.assertFalse(caller.send_sound(sound(0.02)), "nothing is heard before the answer")
        await self.answer(phone)
        there, back = sound(0.04, 1), sound(0.04, 2)
        self.assertTrue(caller.send_sound(there))
        phone.hear(back)
        phone.say(type="say", id=call, text="one moment")
        await settle()
        self.assertEqual(got, [{"type": "ringing"}, {"type": "connected", "name": "Savta"}, back, {"type": "say", "text": "one moment"}])
        self.assertEqual(phone.heard, there)
        phone.say(type="hang_up", id=call)
        await settle()
        self.assertEqual(got[-2:], [{"type": "ended", "reason": "hung_up"}, "over"])
        self.assertFalse(caller.send_sound(there))
        caller.hang_up()
        caller.hang_up()
        self.assertEqual(phone.states()[-1], ("ended", "hung_up"))

    async def test_it_learns_that_it_was_declined_and_a_browser_doesnt(self):
        phone = await self.phone()
        got = await self.collect(self.hub.offer("line"))
        phone.say(type="decline", id=self.hub.call.id)
        await settle()
        self.assertEqual(got, [{"type": "ringing"}, {"type": "ended", "reason": "declined"}, "over"])

    async def test_the_caller_who_gives_up_stops_the_ringing(self):
        phone = await self.phone()
        caller = self.hub.offer("line")
        got = await self.collect(caller)
        caller.hang_up()
        await settle()
        self.assertEqual(phone.states()[-1], ("ended", "caller_left"))
        self.assertEqual(got[-2:], [{"type": "ended", "reason": "caller_left"}, "over"])

    async def test_ordinary_calls_never_go_quiet_and_dont_make_the_link_quiet(self):
        phone = await self.phone()
        for _ in range(12):
            caller = self.hub.offer("line", number="0501234567")
            self.assertEqual((await self.collect(caller))[0], {"type": "ringing"})
            caller.hang_up()
        self.assertEqual((await self.caller()).told, [{"type": "ringing"}])
        self.assertEqual(phone.states().count(("ringing", None)), 13)

    async def test_a_quiet_link_and_a_ringing_one_dont_hold_up_an_ordinary_call(self):
        phone = await self.phone()
        for _ in range(3):
            stranger = await self.caller("Stranger")
            got = await self.collect(self.hub.offer("line", number="0501234567"))
            self.assertEqual((stranger.told, got), ([{"type": "ringing"}, {"type": "busy"}], [{"type": "ringing"}]))
            self.assertEqual(phone.states()[-2:], [("ended", "caller_left"), ("ringing", None)])
            phone.say(type="decline", id=self.hub.call.id)
            await settle()
        self.assertEqual((await self.caller()).told, [{"type": "ringing"}], "giving way isn't a call nobody took")

    async def test_a_call_that_was_answered_is_never_cut_by_another(self):
        for source in ("link", "line"):
            phone = await self.phone()
            first = await self.caller() if source == "link" else self.hub.offer("line")
            await self.answer(phone)
            self.assertEqual(await self.collect(self.hub.offer("line")), [{"type": "busy"}, "over"])
            self.assertEqual((await self.caller()).told, [{"type": "busy"}])
            phone.say(type="hang_up", id=self.hub.call.id)
            await settle()
            self.assertIsNone(self.hub.call, first)
        ringing = self.hub.offer("line")
        self.assertEqual(await self.collect(self.hub.offer("line")), [{"type": "busy"}, "over"])
        ringing.hang_up()

    async def test_a_slow_program_still_gets_the_last_event(self):
        phone = await self.phone()
        for flood in (0, 10, 140, 400):
            caller = self.hub.offer("line")
            await self.answer(phone)
            call = self.hub.call.id
            for _ in range(flood):
                phone.say(type="say", id=call, text="a" * 500)
            phone.say(type="hang_up", id=call)
            await settle()
            self.assertIsNone(self.hub.call)
            got = [event async for event in caller]
            self.assertEqual(got[-1]["type"], "ended", flood)
            self.assertLess(sum(len(json.dumps(event)) for event in got), 70_000)

    async def test_with_no_phone_the_provider_hears_so_at_once(self):
        self.assertEqual(await self.collect(self.hub.offer("line")), [{"type": "unavailable"}, "over"])
        with self.assertRaises(ValueError):
            self.hub.offer("elsewhere")

    async def test_only_a_number_counts_as_a_number(self):
        for given, passed in {"+972-3-123-4567": "+97231234567", "(03) 123 4567": "031234567", "anonymous": "", "": "", None: "",
                              "1; DROP": "", "+": "", "\u0660\u0661\u0662": "", "sip:100@evil.example": "", "9" * 50: "", 7: "",
                              "*100": "", "12\r\nX: y": ""}.items():
            self.assertEqual(C.phone_number(given), passed, repr(given))

    async def test_sound_that_isnt_whole_is_refused(self):
        phone, caller = await self.phone(), self.hub.offer("line")
        await self.answer(phone)
        self.assertEqual([caller.send_sound(frame) for frame in (b"", b"\1", bytes(32_002), bytearray(320), bytes(32_000))],
                         [False, False, False, True, True])


class WakingAPhone(HubCase):
    TOKEN = "a1b2" * 16

    async def asyncSetUp(self):
        await super().asyncSetUp()
        self.woken = []
        self.trying = 0

        async def wake(call_id, number, devices):
            self.woken.append((call_id, number, devices))
            self.trying += 1
            try:
                await asyncio.sleep(30)
            finally:
                self.trying -= 1

        self.hub.wake = wake

    async def registered(self, token=TOKEN, sandbox=False):
        phone = await self.phone()
        phone.say(type="device", push=token, sandbox=sandbox)
        await settle()
        return phone

    async def gone(self, phone):
        phone.abort()
        await settle()

    async def test_a_call_wakes_a_phone_that_isnt_connected_and_its_answer_may_come_first(self):
        await self.gone(await self.registered(sandbox=True))
        caller = self.hub.offer("line", number="0501234567")
        await settle()
        call = self.hub.call.id
        self.assertEqual(self.woken, [(call, "0501234567", [{"push": self.TOKEN, "sandbox": True}])])
        wire = Wire()
        wire.say(type="answer", id=call)
        self.tasks.append(asyncio.create_task(self.hub.phone(wire, {"type": "hello"})))
        await settle()
        self.assertEqual(wire.states(), ["ready", ("ringing", None), ("connected", None)])
        self.assertTrue(caller.send_sound(sound(0.02)))
        self.assertEqual(self.trying, 0, "waking stops with the ringing")

    async def test_a_caller_from_a_browser_wakes_it_too(self):
        await self.gone(await self.registered())
        self.assertEqual((await self.caller()).told, [{"type": "ringing"}])
        await settle()
        self.assertEqual((len(self.woken), self.woken[0][1]), (1, ""))

    async def test_a_phone_that_looks_connected_is_woken_as_well(self):
        await self.registered()
        self.hub.offer("line")
        await settle()
        self.assertEqual(len(self.woken), 1)

    async def test_a_woken_phone_whose_connection_drops_leaves_the_caller_ringing(self):
        phone = await self.registered()
        caller = self.hub.offer("line")
        await self.gone(phone)
        self.assertIs(self.hub.call.caller, caller)
        again = await self.phone()
        await self.answer(again)
        self.assertEqual(again.states()[-1], ("connected", None))

    async def test_a_decline_ends_it_whenever_the_phone_says_which_one_it_is(self):
        await self.gone(await self.registered())
        for order in (("device", "decline"), ("decline", "device")):
            self.hub.offer("line")
            await settle()
            wire = Wire()
            frames = {"device": dict(type="device", push=self.TOKEN), "decline": dict(type="decline", id=self.hub.call.id)}
            for kind in order:
                wire.say(**frames[kind])
            self.tasks.append(asyncio.create_task(self.hub.phone(wire, {"type": "hello"})))
            await settle()
            self.assertIsNone(self.hub.call, order)
            await self.gone(wire)

    async def test_an_answer_that_comes_too_late_is_told_so(self):
        await self.gone(await self.registered())
        for reason, how in (("caller_left", lambda caller: caller.hang_up()), ("no_answer", lambda caller: self.hub.end("no_answer"))):
            caller = self.hub.offer("line")
            call = self.hub.call.id
            how(caller)
            late = await self.phone()
            self.assertEqual(late.told[-1], {"type": "call", "id": call, "state": "ended", "source": "line", "reason": reason})
            late.say(type="answer", id=call)
            late.say(type="answer", id="never heard of")
            late.say(type="answer", id={"a": 1})
            await settle()
            self.assertEqual(late.states(), ["ready", ("ended", reason), ("ended", "caller_left")])
            self.now += 61
            await self.gone(late)
            self.assertEqual((await self.phone()).states(), ["ready"])

    async def test_a_second_phone_that_answers_late_learns_that_another_did(self):
        await self.registered()
        self.hub.offer("line")
        await self.answer(first := await self.phone())
        late = await self.phone()
        late.say(type="answer", id=self.hub.call.id)
        first.say(type="answer", id=self.hub.call.id)
        await settle()
        self.assertEqual(late.states(), ["ready", ("ended", "answered_elsewhere")])
        self.assertEqual(first.states()[-1], ("connected", None))

    async def test_a_phone_that_wakes_after_another_took_the_call_is_told_that(self):
        first = await self.registered()
        await self.gone(await self.registered("b" * 64))
        self.hub.offer("line")
        await settle()
        call = self.hub.call.id
        await self.answer(first)
        taken = ("ended", "answered_elsewhere")
        during = await self.registered("b" * 64)
        self.assertEqual(during.states(), ["ready", taken])
        await self.gone(during)
        first.say(type="hang_up", id=call)
        await settle()
        after = await self.registered("b" * 64)
        self.assertEqual(after.states(), ["ready", taken])
        after.say(type="answer", id=call)
        await settle()
        self.assertEqual(after.states(), ["ready", taken], "once is enough")
        unnamed = await self.phone()
        unnamed.say(type="answer", id=call)
        await settle()
        self.assertEqual(unnamed.states(), ["ready", taken])
        await self.gone(first)
        again = await self.registered()
        self.assertEqual(again.states(), ["ready"], "the phone that had the call knows")

    async def test_a_phone_that_declined_isnt_rung_again_when_it_reconnects(self):
        hers, other = await self.registered(), await self.registered("b" * 64)
        self.hub.offer("line")
        await settle()
        call = self.hub.call.id
        hers.say(type="decline", id=call)
        await self.gone(hers)
        again = await self.registered()
        self.assertEqual(again.states(), ["ready", ("ended", "declined")])
        again.say(type="answer", id=call)
        await settle()
        self.assertIsNone(self.hub.call.phone)
        await self.gone(other)
        back = await self.registered("b" * 64)
        self.assertEqual(back.states(), ["ready", ("ringing", None)], "it hadn't declined")
        with mock.patch.object(C, "WHO_IS_IT_SECONDS", 0.02, create=True):
            silent = await self.phone()
            self.assertEqual(silent.states(), ["ready"])
            await asyncio.sleep(0.05)
            self.assertEqual(silent.states(), ["ready", ("ringing", None)], "one that doesn't say which it is rings a moment later")
            quick = await self.phone()
            quick.say(type="answer", id=call)
            await settle()
            self.assertEqual(quick.states()[-1], ("connected", None), "an answer may come first")

    async def test_when_no_phone_can_be_woken_the_caller_doesnt_wait(self):
        async def broken(*args):
            raise OSError(self.TOKEN)

        await self.gone(await self.registered())
        self.hub.wake = broken
        caller = self.hub.offer("line")
        await settle()
        self.assertEqual([event async for event in caller], [{"type": "ringing"}, {"type": "ended", "reason": "line_lost"}])
        await self.phone()
        self.hub.offer("line")
        await settle()
        self.assertIsNotNone(self.hub.call, "a connected phone still rings")
        self.assertNotIn(self.TOKEN, self.logged.getvalue())

    async def test_a_broken_push_is_shown_where_the_family_looks_until_one_works(self):
        notes = []
        self.hub.note = notes.append
        works = self.hub.wake

        async def broken(*args):
            raise OSError(self.TOKEN)

        async def sent(*args):
            pass

        await self.gone(await self.registered())
        for wake in (broken, broken, sent, works):
            self.hub.wake = wake
            caller = self.hub.offer("line")
            await settle()
            caller.hang_up()
            await settle()
        self.assertEqual([bool(note) for note in notes], [True, True, False])
        self.assertIn("could not wake", notes[0])
        self.assertNotIn(self.TOKEN, notes[0])

    async def test_the_tokens_are_kept_for_the_owner_alone_and_forgotten_when_asked(self):
        path = os.path.join(self.folder, "call-devices.json")
        phone = await self.registered()
        if os.name != "nt":
            self.assertEqual(stat.S_IMODE(os.stat(path).st_mode), 0o600)
        self.assertEqual(C.Calls(self.folder).devices, {self.TOKEN: False})
        phone.say(type="device", push="b" * 64, sandbox=True)
        await settle()
        self.assertEqual(C.Calls(self.folder).devices, {"b" * 64: True}, "one for each phone")
        other = await self.registered("c" * 64)
        self.assertEqual(len(self.hub.devices), 2)
        other.say(type="device", push=None)
        await settle()
        self.assertEqual(C.Calls(self.folder).devices, {"b" * 64: True})
        self.hub.forget_device("b" * 64)
        self.assertEqual(C.Calls(self.folder).devices, {})
        for bad in ("", "short", "x/../../" + "y" * 40, "a" * 600, 7, ["a" * 64], "a" * 40 + "\n"):
            phone.say(type="device", push=bad)
        await settle()
        self.assertEqual(self.hub.devices, {})
        with mock.patch.object(C, "MAX_PHONES", 3):
            for i in range(6):
                await self.gone(await self.registered(f"{i:064d}"))
        self.assertEqual(len(self.hub.devices), 3)

    async def test_a_damaged_file_of_tokens_is_no_tokens(self):
        for damaged in ("", "[]", '{"devices": 7}', '{"devices": [{"push": 7}]}', '{"devices": ["x"]}'):
            with open(os.path.join(self.folder, "call-devices.json"), "w", encoding="utf-8") as f:
                f.write(damaged)
            self.assertEqual(C.Calls(self.folder).devices, {}, damaged)

    async def test_only_original_phone_can_resume_and_only_before_speech(self):
        first = await self.registered()
        other = await self.registered("b" * 64)
        caller = self.hub.offer("line")
        await settle()
        await self.answer(first)
        await self.gone(first)
        await self.answer(other)
        self.assertIsNot(self.hub.call.phone, self.hub.phones[0])
        back = await self.registered()
        await self.answer(back)
        self.assertEqual(back.states()[-1], ("connected", None))
        back.hear(sound(0.02))
        await settle()
        await self.gone(back)
        self.assertIsNone(self.hub.call)
        self.assertEqual([event async for event in caller][-1], {"type": "ended", "reason": "line_lost"})

    async def test_forget_by_token_after_reconnecting(self):
        await self.gone(await self.registered())
        await self.gone(await self.registered("b" * 64))
        phone = await self.phone()
        phone.say(type="device", push=None, forget=self.TOKEN)
        await settle()
        self.assertEqual(C.Calls(self.folder).devices, {"b" * 64: False})

    async def test_forgetting_the_only_phone_ends_a_ring_that_waits_for_it(self):
        await self.gone(await self.registered())
        caller = self.hub.offer("line")
        self.hub.forget_device(self.TOKEN)
        self.assertEqual([event async for event in caller][-1], {"type": "ended", "reason": "line_lost"})


class SoundOutsideACall(HubCase):
    async def test_nothing_is_passed_on_before_the_answer(self):
        phone, caller = await self.phone(), await self.caller()
        caller.hear(sound(0.1))
        phone.hear(sound(0.1))
        await settle()
        self.assertEqual((phone.heard, caller.heard), (b"", b""))

    async def test_a_late_frame_of_one_call_never_reaches_the_next_caller(self):
        first, second = await self.phone(), await self.phone()
        old = await self.caller()
        await self.answer(first)
        old.say(type="hang_up")
        await settle()
        new = await self.caller()
        first.hear(sound(0.1))
        await settle()
        await self.answer(second)
        first.hear(sound(0.1))
        await settle()
        self.assertEqual(new.heard, b"")
        second.say(type="hang_up", id=self.hub.call.id)
        await settle()
        last = await self.caller()
        first.hear(sound(0.1, 5))
        first.say(type="answer", id=self.hub.call.id)
        mine = sound(0.1, 6)
        first.hear(mine)
        await settle()
        self.assertEqual(last.heard, mine)

    async def test_a_caller_who_was_turned_away_isnt_heard(self):
        phone, _ = await self.connected()
        busy = await self.caller()
        busy.hear(sound(0.1))
        await settle()
        self.assertEqual(phone.heard, b"")


class PretendingToBeAPhone(HubCase):
    async def test_a_callers_socket_takes_nothing_a_phone_would_send(self):
        phone = await self.phone()
        link = self.hub.links[0]
        caller = Wire(link)
        self.tasks.append(asyncio.create_task(self.hub.browser(caller)))
        caller.say(type="hello", token=CODE, purpose="calls", name="Dana")
        await settle()
        call = self.hub.call.id
        for kind in ("answer", "decline", "new_link", "say", "heard", "vocabulary", "report"):
            caller.say(type=kind, id=call, text="from the caller")
        await settle()
        self.assertEqual((len(self.hub.phones), caller.told), (1, [{"type": "ringing"}]))
        self.assertEqual(self.hub.links, [link])
        self.assertEqual(phone.states()[-1], ("ringing", None))
        await self.answer(phone)
        for kind in ("say", "heard", "new_link", "answer"):
            caller.say(type=kind, id=call, text="from the caller")
        await settle()
        self.assertEqual(caller.states(), ["ringing", "connected"])
        self.assertNotIn("from the caller", json.dumps(phone.told))

    async def test_a_caller_learns_nothing_about_the_phone_or_other_callers(self):
        phone, caller = await self.connected()
        other = await self.caller("Someone Else")
        everything = json.dumps(caller.told + other.told)
        for secret in (CODE, phone.remote_address[0], self.hub.links[0].key, "Someone Else", self.hub.call.id):
            self.assertNotIn(secret, everything)

    async def test_only_the_calls_own_id_answers_it(self):
        phone, _ = await self.phone(), await self.caller()
        for wrong in ("", "0", None, 7, ["x"], {"a": 1}):
            phone.say(type="answer", id=wrong)
        await settle()
        self.assertIsNone(self.hub.call.phone)

    async def test_a_first_message_that_isnt_a_hello_is_let_go(self):
        phone = await self.phone()
        for first in ("not json", "[]", "7", '"hello"', "[" * 4000, '{"type": "hang_up"}', "9" * 4000, b"\x00\x01",
                      json.dumps({"type": "hello", "name": "x" * 5000})):
            wire = Wire(self.hub.links[0])
            self.tasks.append(asyncio.create_task(self.hub.browser(wire)))
            wire.hear(first)
            await settle()
            self.assertEqual((wire.closed, wire.sent), (1008, []), first[:20])
        self.assertEqual(phone.states(), ["ready"])


class LeakedLink(HubCase):
    async def ring_and_leave(self):
        caller = await self.caller()
        rang = caller.told == [{"type": "ringing"}]
        caller.say(type="hang_up")
        await settle()
        return rang

    async def test_three_calls_nobody_took_make_the_link_quiet_and_longer_each_time(self):
        phone = await self.phone()
        for minutes in (10, 20, 40, 60, 60):
            self.assertEqual([await self.ring_and_leave() for _ in range(5)], [True, True, True, False, False], minutes)
            self.now += minutes * 60 - 1
            self.assertEqual((await self.caller()).told, [{"type": "unavailable"}], minutes)
            self.now += 1
            self.assertFalse(self.hub.links[0].is_quiet(self.now))
            self.now += 3 * 3600
        self.assertEqual(phone.states().count(("ringing", None)), 15)

    async def test_a_patient_caller_cant_ring_all_night_either(self):
        phone = await self.phone()
        for _ in range(8 * 3600 // 301):
            await self.ring_and_leave()
            self.now += 301
        self.assertLessEqual(phone.states().count(("ringing", None)), 18)

    async def test_six_calls_in_three_hours_make_it_quiet_for_three_and_an_answer_forgets_them(self):
        phone = await self.phone()
        for _ in range(2):
            for _ in range(5):
                self.assertTrue(await self.ring_and_leave())
                self.now += 1200
            caller = await self.caller()
            await self.answer(phone)
            caller.say(type="hang_up")
            await settle()
        for _ in range(6):
            self.assertTrue(await self.ring_and_leave())
            self.now += 1200
        self.now += 3 * 3600 - 1200 - 1
        self.assertFalse(await self.ring_and_leave())
        self.now += 1
        self.assertTrue(await self.ring_and_leave())

    async def test_declined_and_unanswered_calls_count_too(self):
        phone = await self.phone()
        await self.caller()
        phone.say(type="decline", id=self.hub.call.id)
        await settle()
        with mock.patch.object(C, "RING_SECONDS", 0.01):
            await self.caller()
            await asyncio.sleep(0.05)
        self.assertTrue(await self.ring_and_leave())
        self.assertFalse(await self.ring_and_leave())

    async def test_calls_far_apart_and_an_answered_one_leave_it_ringing(self):
        phone = await self.phone()
        for _ in range(5):
            self.assertTrue(await self.ring_and_leave())
            self.now += 301
        self.now += 3 * 3600
        await self.ring_and_leave()
        await self.ring_and_leave()
        caller = await self.caller()
        await self.answer(phone)
        caller.say(type="hang_up")
        await settle()
        self.assertEqual([await self.ring_and_leave() for _ in range(4)], [True, True, True, False])
        self.now += 600
        self.assertTrue(await self.ring_and_leave(), "the wait starts from ten minutes again after an answer")

    async def test_a_phone_that_drops_off_isnt_a_call_nobody_took(self):
        for _ in range(4):
            phone, caller = await self.phone(), await self.caller()
            self.assertEqual(caller.told, [{"type": "ringing"}])
            phone.abort()
            await settle()

    async def test_a_new_link_stops_the_old_one_at_once_and_starts_afresh(self):
        phone, other = await self.phone(), await self.phone()
        for _ in range(3):
            await self.ring_and_leave()
        old = self.hub.links[0]
        phone.say(type="new_link")
        await settle()
        new = self.hub.links[0]
        self.assertNotEqual(new.key, old.key)
        for each in (phone, other):
            self.assertEqual(each.told[-1], {"type": "link", "path": new.path})
        self.assertIsNone(self.hub.link_for(old.key))
        self.assertEqual((await self.caller(link=old)).told, [{"type": "unavailable"}])
        self.assertEqual((await self.caller(link=new)).told, [{"type": "ringing"}])
        phone.say(type="new_link")
        await settle()
        self.assertIsNone(self.hub.call, "a ring on the old link stops")
        self.assertEqual(phone.states()[-2:], [("ended", "declined"), "link"])


class NamesAndText(HubCase):
    async def test_a_name_is_one_plain_line(self):
        for typed, shown in {
            "Dana": "Dana", "  Dana \n\t Levi ": "Dana Levi", "דנה לוי": "דנה לוי", "José 👩‍👧": "José 👩‍👧",
            "<b>Dana</b><script>alert(1)</script>": "<b>Dana</b><script>alert(1)</script>"[:40],
            "\u202eanaD\u202c": "anaD", "\u2066x\u2069\u200e\u200f\u061c": "x", "a\x00b\x1b[31mc\x7f": "ab[31mc",
            "\ud800Dana\udfff": "Dana", "\u200b\u200c\u200d\ufeff": "", "\u3164\u2800": "", "\u0301\u0301": "",
            "a\u2028b\u2029c": "a b c", "x" * 5000: "x" * 40, "": "", "\U000e0041\ue000": "",
        }.items():
            self.assertEqual(C.plain(typed, 40), shown, ascii(typed))
        for junk in (None, 7, ["Dana"], {"a": 1}, True):
            self.assertEqual(C.plain(junk, 40), "")

    async def test_no_name_reaches_the_phone_or_the_page_as_it_was_typed(self):
        phone = await self.phone("\u202eSavta\n\x00" + "y" * 90)
        await self.caller("\u202e<b>evil</b>\n\x00" + "x" * 90)
        shown = phone.told[-1]["name"]
        self.assertEqual(shown, ("<b>evil</b> " + "x" * 90)[:40])
        await self.answer(phone)
        self.assertEqual(phone.told[-1]["name"], shown)
        line = self.hub.call.caller
        self.assertEqual(line.name, shown)
        phone.say(type="hang_up", id=self.hub.call.id)
        await settle()
        self.hub.offer("line", name="\u2067x\u2069\u0007", number="050-1234567\n")
        await settle()
        self.assertEqual((phone.told[-1]["name"], phone.told[-1]["from"]), ("x", "0501234567"))
        await self.answer(phone)
        self.assertEqual(self.hub.call.caller.items[-1][0], {"type": "connected", "name": "Savta " + "y" * 34})

    async def test_text_from_the_phone_is_cut_and_cleaned_and_an_empty_one_isnt_sent(self):
        phone, caller = await self.connected()
        call = self.hub.call.id
        for text in ("a" * 900, "  \u202e ", "", 7, "\ud800ok"):
            phone.say(type="say", id=call, text=text)
        phone.say(type="heard", id=call, text="old " * 1000 + "the last words")
        await settle()
        said = [frame["text"] for frame in caller.told if frame["type"] == "say"]
        self.assertEqual(said, ["a" * 500, "ok"])
        self.assertTrue(caller.told[-1]["text"].endswith("the last words"))
        self.assertLessEqual(len(caller.told[-1]["text"]), 500)


class TooMuch(HubCase):
    async def test_sound_more_than_two_seconds_ahead_of_the_clock_is_dropped(self):
        phone, caller = await self.connected()
        for frame in frames_of(sound(5)):
            caller.hear(frame)
            await settle()
        self.assertEqual(len(phone.heard), 2 * 32000)
        self.now += 1
        for frame in frames_of(sound(5)):
            phone.hear(frame)
            caller.hear(frame)
            await settle()
        self.assertEqual((len(phone.heard), len(caller.heard)), (3 * 32000, 2 * 32000))

    async def test_a_burst_after_a_stall_arrives_whole(self):
        phone, caller = await self.connected()
        for source, target in ((caller, phone), (phone, caller)):
            pcm = sound(1.8)
            for frame in frames_of(pcm, 6400):
                source.hear(frame)
            await settle()
            self.assertEqual(target.heard, pcm)

    async def test_tiny_frames_are_a_flood_too(self):
        phone, caller = await self.connected()
        for _ in range(1000):
            caller.hear(b"\x01\x02")
        for _ in range(100):
            await settle()
        self.assertEqual(len(phone.heard), 200 * 2)

    async def test_half_samples_and_empty_frames_are_ignored(self):
        phone, caller = await self.connected()
        for frame in (b"", b"\x01", sound(0.02)[:-1]):
            caller.hear(frame)
            phone.hear(frame)
        await settle()
        self.assertEqual((phone.heard, caller.heard, phone.states()[-1]), (b"", b"", ("connected", None)))

    async def test_a_phone_that_sends_a_huge_frame_loses_the_call_and_keeps_the_line(self):
        phone, caller = await self.connected()
        phone.hear(bytes(32_002))
        await settle()
        self.assertEqual((caller.told[-1]["type"], phone.states()[-1]), ("ended", ("ended", "line_lost")))
        self.assertEqual((await self.caller()).told, [{"type": "ringing"}])

    async def test_a_slow_reader_gets_the_newest_second_of_sound_and_all_the_text(self):
        phone, caller = await self.connected()
        call = self.hub.call.id
        caller.reading.clear()
        phone.hear(sound(0.04, 99))
        await settle()
        spoken = sound(4)
        for i, frame in enumerate(frames_of(spoken)):
            phone.hear(frame)
            if i % 25 == 0:
                phone.say(type="say", id=call, text=f"line {i}")
            self.now += 0.04
            await settle()
            self.assertLessEqual(self.hub.call.caller.sound_waiting, 32000)
        caller.reading.set()
        await settle()
        for _ in range(5):
            await settle()
        self.assertEqual(caller.heard[1280:], spoken[-32000:])
        self.assertEqual([f["text"] for f in caller.told if f["type"] == "say"], ["line 0", "line 25", "line 50", "line 75"])

    async def test_captions_shown_to_a_stalled_caller_dont_end_the_call(self):
        phone, caller = await self.connected()
        call = self.hub.call.id
        caller.reading.clear()
        phone.say(type="say", id=call, text="first")
        for i in range(1000):
            phone.say(type="heard", id=call, text=f"{i} " + "\u05e9\u05dc\u05d5\u05dd " * 90)
            if i == 500:
                phone.say(type="say", id=call, text="second")
        await settle()
        self.assertIsNotNone(self.hub.call)
        caller.reading.set()
        await settle()
        after = caller.told[2:]
        self.assertEqual([frame["text"] for frame in after if frame["type"] == "say"], ["first", "second"])
        heard = [frame["text"].split()[0] for frame in after if frame["type"] == "heard"]
        self.assertEqual(heard, ["999"])

    async def test_a_reader_with_64_kb_of_text_waiting_is_let_go(self):
        phone, caller = await self.connected()
        caller.reading.clear()
        for _ in range(140):
            phone.say(type="say", id=self.hub.call.id, text="a" * 500)
        for _ in range(5):
            await settle()
        self.assertEqual(phone.states()[-1], ("ended", "caller_left"))
        caller.reading.set()
        await settle()
        self.assertTrue(caller.aborted)

    async def test_a_socket_that_never_reads_is_let_go_without_waiting_for_it(self):
        phone, caller = await self.connected()
        caller.reading.clear()
        phone.say(type="say", id=self.hub.call.id, text="stuck on its way")
        await settle()
        for _ in range(140):
            phone.say(type="say", id=self.hub.call.id, text="a" * 500)
        await asyncio.sleep(1.2)
        self.assertTrue(caller.aborted, "too much text waits for it")
        caller = await self.caller()
        self.assertFalse(phone.aborted)
        phone.transport.get_write_buffer_size = lambda: 65 * 1024
        await asyncio.sleep(1.2)
        self.assertTrue(phone.aborted, "too much waits in its connection")
        self.assertEqual(caller.told[-1], {"type": "ended", "reason": "line_lost"})

    async def test_eight_silent_callers_dont_keep_a_real_one_out(self):
        phone = await self.phone()
        silent = []
        for _ in range(12):
            wire = Wire(self.hub.links[0])
            self.tasks.append(asyncio.create_task(self.hub.browser(wire)))
            await settle()
            silent.append(wire)
        self.assertEqual([wire.aborted for wire in silent], [True] * 4 + [False] * 8)
        caller = await self.caller()
        self.assertEqual(caller.told, [{"type": "ringing"}])
        await self.answer(phone)
        for _ in range(20):
            self.tasks.append(asyncio.create_task(self.hub.browser(Wire(self.hub.links[0]))))
            await settle()
        self.assertLessEqual(len(self.hub.caller_sockets), 9)
        self.assertFalse(caller.aborted, "the call itself is never the one let go")
        with mock.patch.object(C, "HELLO_SECONDS", 0.02):
            wire = Wire(self.hub.links[0])
            await asyncio.wait_for(self.hub.browser(wire), 2)

    async def test_a_caller_who_was_let_go_doesnt_come_back_with_a_hello_already_sent(self):
        phone = await self.phone()
        wire = Wire(self.hub.links[0])
        self.tasks.append(asyncio.create_task(self.hub.browser(wire)))
        await settle()
        wire.say(type="hello", name="x")
        self.hub.cut(wire)
        await settle()
        self.assertEqual((self.hub.caller_sockets, wire.told, phone.states()), ({}, [], ["ready"]))

    async def test_more_phones_than_a_family_has_get_busy(self):
        with mock.patch.object(C, "MAX_PHONES", 2):
            await self.phone(), await self.phone()
            third = await self.phone()
        self.assertEqual((third.told[0]["type"], third.told[0]["code"], len(self.hub.phones)), ("error", "busy", 2))


class TheKeyFile(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = folder.name
        self.path = os.path.join(self.folder, "call-links.json")

    def hub(self):
        return C.Calls(self.folder)

    def test_there_is_no_link_until_a_phone_asks_and_then_it_stays(self):
        hub = self.hub()
        self.assertEqual((hub.links, os.path.exists(self.path)), ([], False))
        link = hub.new_link()
        self.assertEqual([each.key for each in self.hub().links], [link.key])
        self.assertEqual(len({hub.new_link().key for _ in range(50)}), 50)

    @unittest.skipIf(os.name == "nt", "Windows keeps the folder's own permissions")
    def test_only_its_owner_can_read_it(self):
        self.hub().new_link()
        self.assertEqual(stat.S_IMODE(os.stat(self.path).st_mode), 0o600)
        os.chmod(self.path, 0o644)
        self.hub()
        self.assertEqual(stat.S_IMODE(os.stat(self.path).st_mode), 0o600)

    def test_a_damaged_file_is_replaced_and_its_content_isnt_logged(self):
        for damaged in ("", "{", "[]", '{"links": []}', '{"links": [{"key": "short"}]}', '{"links": [{"key": 7}]}', '{"links": "x"}',
                        '{"links": [{"key": "../../../etc/passwd/xx"}]}'):
            with open(self.path, "w", encoding="utf-8") as f:
                f.write(damaged)
            with self.assertLogs(C.log, "WARNING") as logged:
                self.assertEqual(self.hub().links, [], damaged)
            self.assertNotIn("passwd", logged.output[0])

    def test_it_has_room_for_more_than_one_link(self):
        keys = ["A" * 22, "B" * 22]
        with open(self.path, "w", encoding="utf-8") as f:
            json.dump({"links": [{"key": key, "name": "later"} for key in keys]}, f)
        hub = self.hub()
        self.assertEqual([hub.link_for(key).key for key in keys], keys)
        self.assertIsNone(hub.link_for("C" * 22))

    def test_a_full_disk_still_stops_the_old_link(self):
        hub = self.hub()
        old = hub.new_link()
        with mock.patch.object(C.link_status, "atomic_write", side_effect=OSError("disk full")), self.assertLogs(C.log, "ERROR"):
            new = hub.new_link()
        self.assertIsNone(hub.link_for(old.key))
        self.assertIs(hub.link_for(new.key), new)
        self.assertEqual(self.hub().links, [], "the old link must not come back with the next start")


class PageText(unittest.TestCase):
    def test_every_text_is_in_hebrew_and_english(self):
        pairs = re.findall(r'\btr\(\s*"((?:[^"\\]|\\.)*)",\s*"((?:[^"\\]|\\.)*)"\)', page_text())
        self.assertGreater(len(pairs), 35)
        self.assertEqual(len(pairs), len(re.findall(r"\btr\(", page_text())))
        for hebrew, english in pairs:
            self.assertRegex(hebrew, "[\u05d0-\u05ea]")
            self.assertNotRegex(english, "[\u0590-\u05ff]")
            self.assertTrue(english.isascii(), english)
        self.assertNotRegex(re.sub(r'\btr\(\s*"(?:[^"\\]|\\.)*"', "", page_text()), "[\u05d0-\u05ea]")

    def test_it_promises_only_what_is_true_and_says_it_isnt_for_emergencies(self):
        page = page_text()
        self.assertIn("Your words appear as text on the other person's phone, and the text can be saved there. If they chose an "
                      "online speech service, your voice is sent to it. The computer that carries the call doesn't record it.", page)
        self.assertIn("Not for emergencies.", page)
        self.assertNotIn("Ozen doesn't record", page)
        self.assertIn('"It shows on the other person\'s phone and may be saved there."', page)
        self.assertIn('"Trying to reach the other phone. They can\'t hear you yet."', page)
        self.assertNotRegex(page, "saved only in this browser|phone is ringing", "neither is known to be true")

    def test_a_preview_says_only_what_kind_of_page_it_is(self):
        page = page_text()
        self.assertIn("<title>Call by link</title>", page)
        self.assertIn('<meta property="og:title" content="Call by link">', page)
        self.assertEqual(re.findall(r'(?:name|property)="(?:og:)?(?:description|image|site_name)"', page), [])

    def test_text_from_others_can_only_become_text(self):
        page = page_text()
        for way in ("innerHTML", "outerHTML", "insertAdjacentHTML", "document.write", "eval(", "Function(", "srcdoc",
                    "createContextualFragment", "setHTML", "javascript:", " on" + "click="):
            self.assertNotIn(way, page, way)

    def test_nothing_is_loaded_from_anywhere_else(self):
        page = page_text()
        self.assertEqual(re.findall(r"(?:https?:)?//[a-z0-9-]+\.[a-z]", page), [])
        self.assertEqual(re.findall(r"@import|url\(|<iframe|<img|<script[^>]+src|fetch\(|cookie", page), [])
        self.assertNotIn("style=", page)


def free_port():
    with socket.socket() as probe:
        probe.bind(("127.0.0.1", 0))
        return probe.getsockname()[1]


class Words:
    """Stands in for the speech models."""
    name, beam, context = "model", 1, False

    async def transcribe(self, audio, language, prompt, final, hotwords=None, gate=True, beam=None):
        await asyncio.sleep(0.01)
        return "shalom", 0.9, []


class Answer:
    def __init__(self, raw):
        head, _, self.body = raw.partition(b"\r\n\r\n")
        lines = head.decode("latin-1").split("\r\n")
        self.status = int(lines[0].split()[1]) if raw else None
        self.headers = dict(line.split(": ", 1) for line in lines[1:])

    @property
    def known(self):
        return self.status, self.body, {k: v for k, v in self.headers.items() if k != "Date"}


class RealCase(unittest.IsolatedAsyncioTestCase):
    """The whole server on localhost, its speech models apart, with real web
    sockets and raw connections."""
    options = {}
    log_level = logging.INFO

    async def asyncSetUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder, self.port, self.tls_port = folder.name, free_port(), free_port()
        args = types.SimpleNamespace(host="127.0.0.1", port=self.port, tls_port=self.tls_port, cert_dir=self.folder,
                                     live_interval=0.1, no_calls=False, **{})
        vars(args).update(self.options)
        if "cert_dir" not in self.options:
            self.enterContext(mock.patch("home_calls.folder", return_value=Path(self.folder) / "empty"))
        S.wrong_code_slot = 0.0
        self.logged = io.StringIO()
        self.enterContext(contextlib.ExitStack())
        root = logging.getLogger()
        handler, level = logging.StreamHandler(self.logged), root.level
        handler.setFormatter(logging.Formatter("%(name)s: %(message)s"))
        root.addHandler(handler)
        root.setLevel(self.log_level)
        self.addCleanup(root.setLevel, level)
        self.addCleanup(root.removeHandler, handler)
        # These tests' own client writes the addresses it opens.
        client = logging.getLogger("websockets.client")
        client.disabled = True
        self.addCleanup(setattr, client, "disabled", False)
        made = []
        real = S.open_calls
        with mock.patch.object(S, "open_calls", lambda args: made.append(real(args)) or made[-1]):
            self.server = asyncio.create_task(S.serve(args, Words(), CODE, None))
            for _ in range(200):
                await asyncio.sleep(0.02)
                if "over TLS" in self.logged.getvalue() or self.server.done():
                    break
        self.hub = made[0]
        self.open = []

    async def asyncTearDown(self):
        for ws in self.open:
            ws.transport.abort()
        self.server.cancel()
        await asyncio.wait({self.server}, timeout=10)

    async def connect(self, path="/", tls=False, **options):
        context = None
        if tls:
            context = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
            context.check_hostname, context.verify_mode = False, ssl.CERT_NONE
        address = f"wss://127.0.0.1:{self.tls_port}{path}" if tls else f"ws://127.0.0.1:{self.port}{path}"
        ws = await websockets.connect(address, ssl=context, proxy=None, **options) if "proxy" in \
            websockets.connect.__init__.__kwdefaults__ else await websockets.connect(address, ssl=context, **options)
        self.open.append(ws)
        return ws

    async def frame(self, ws, wait=5):
        while True:
            message = await asyncio.wait_for(ws.recv(), wait)
            if isinstance(message, str):
                return json.loads(message)

    async def phone(self, tls=False, name="Savta", **options):
        ws = await self.connect(tls=tls, **options)
        await ws.send(json.dumps({"type": "hello", "token": CODE, "purpose": "calls", "client": "test", "name": name}))
        ready = await self.frame(ws)
        self.path = ready["calls"]["path"]
        return ws

    async def dial(self, tls=False, name="Dana", **options):
        ws = await self.connect(self.path + "/talk", tls=tls, **options)
        await ws.send(json.dumps({"type": "hello", "name": name, "language": "he"}))
        return ws

    async def talking(self, tls=False):
        phone = await self.phone(tls)
        caller = await self.dial(tls)
        ringing = await self.frame(phone)
        await phone.send(json.dumps({"type": "answer", "id": ringing["id"]}))
        self.assertEqual((await self.frame(phone))["state"], "connected")
        self.assertEqual([(await self.frame(caller))["type"] for _ in range(2)], ["ringing", "connected"])
        self.call = ringing["id"]
        return phone, caller

    async def raw(self, request, wait=5, port=None):
        reader, writer = await asyncio.open_connection("127.0.0.1", port or self.port)
        try:
            writer.write(request)
            return Answer(await asyncio.wait_for(reader.read(-1), wait))
        finally:
            writer.close()

    async def get(self, path, *headers, host="home.example", method="GET"):
        return await self.raw("\r\n".join([f"{method} {path} HTTP/1.1", f"Host: {host}", *headers, "", ""]).encode("latin-1"))

    async def rude(self, path):
        """A web socket held by hand, to send what a proper library won't."""
        reader, writer = await asyncio.open_connection("127.0.0.1", self.port)
        self.addCleanup(writer.close)
        key = base64.b64encode(os.urandom(16)).decode()
        writer.write(f"GET {path} HTTP/1.1\r\nHost: home.example\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
                     f"Sec-WebSocket-Key: {key}\r\nSec-WebSocket-Version: 13\r\n\r\n".encode())
        await asyncio.wait_for(reader.readuntil(b"\r\n\r\n"), 5)
        return reader, writer


def piece(first, payload):
    size = len(payload)
    length = bytes([0x80 | size]) if size < 126 else bytes([0x80 | 126]) + size.to_bytes(2, "big") if size < 65536 \
        else bytes([0x80 | 127]) + size.to_bytes(8, "big")
    return bytes([first]) + length + b"\0\0\0\0" + payload


class RealCall(RealCase):
    async def carry(self, tls):
        phone, caller = await self.talking(tls)
        there, back = sound(1.9, 3), sound(1.9, 4)

        async def receive(ws, amount):
            got = b""
            while len(got) < amount:
                message = await asyncio.wait_for(ws.recv(), 5)
                got += message if isinstance(message, bytes) else b""
            return got

        async def send(ws, pcm):
            for frame in frames_of(pcm):
                await ws.send(frame)
                await asyncio.sleep(0.01)

        _, _, at_phone, at_caller = await asyncio.gather(send(caller, there), send(phone, back),
                                                         receive(phone, len(there)), receive(caller, len(back)))
        self.assertTrue(at_phone == there and at_caller == back, "the sound changed on the way")
        await phone.send(json.dumps({"type": "say", "id": self.call, "text": "ok"}))
        self.assertEqual(await self.frame(caller), {"type": "say", "text": "ok"})
        await caller.send(json.dumps({"type": "hang_up"}))
        self.assertEqual((await self.frame(phone))["reason"], "caller_left")
        await phone.wait_closed() if phone.close_code else None
        again = await self.dial(tls)
        self.assertEqual((await self.frame(phone))["state"], "ringing")
        await again.close()

    async def test_known_sound_arrives_unchanged_and_in_order_both_ways(self):
        await self.carry(tls=False)

    async def test_the_encrypted_port_carries_calls_too(self):
        await self.carry(tls=True)

    async def test_the_root_address_always_needs_the_pairing_code(self):
        await self.phone()
        for token in ("", "wrong", self.path, self.path.split("/")[2]):
            ws = await self.connect()
            await ws.send(json.dumps({"type": "hello", "token": token, "purpose": "calls"}))
            self.assertEqual((await self.frame(ws))["code"], "unauthorized")
        self.assertEqual(len(self.hub.phones), 1)

    async def test_a_phone_that_vanishes_without_a_goodbye_ends_the_call(self):
        phone, caller = await self.talking()
        phone.transport.abort()
        self.assertEqual(await self.frame(caller), {"type": "ended", "reason": "line_lost"})

    async def test_a_new_link_shuts_the_old_address_at_once(self):
        phone = await self.phone()
        old = self.path
        await phone.send(json.dumps({"type": "new_link"}))
        self.path = (await self.frame(phone))["path"]
        self.assertEqual([(await self.get(path)).status for path in (old, self.path)], [404, 200])


class RealRequests(RealCase):
    log_level = logging.DEBUG

    async def test_until_a_phone_asks_for_calls_every_request_is_answered_as_before(self):
        plain = await self.raw(b"GET / HTTP/1.1\r\nHost: x\r\n\r\n")
        self.assertEqual(plain.status, 426)
        self.assertEqual((await self.get("/call/" + "A" * 22)).status, 426)
        self.assertFalse(os.path.exists(os.path.join(self.folder, "call-links.json")))

    async def test_the_page_comes_with_everything_that_keeps_it_to_itself(self):
        await self.phone()
        first, second = await self.get(self.path), await self.get(self.path + "?from=chat")
        self.assertEqual((first.status, second.status), (200, 200))
        self.assertTrue(first.body.decode().rstrip().endswith("</html>"), "the page was cut short")
        policy = first.headers["Content-Security-Policy"]
        nonce = re.search(r"script-src 'nonce-([\w-]{22})' blob:;", policy).group(1)
        self.assertNotIn(nonce, second.body.decode())
        self.assertEqual(first.body.decode(), page_text().replace("{{nonce}}", nonce))
        for part in ("default-src 'none'", f"style-src 'nonce-{nonce}'", "base-uri 'none'", "form-action 'none'", "frame-ancestors 'none'",
                     "connect-src 'self' wss://home.example ws://home.example"):
            self.assertIn(part, policy.split("; "))
        self.assertNotIn("unsafe", policy)
        for name, value in {"Referrer-Policy": "no-referrer", "Cache-Control": "no-store", "X-Content-Type-Options": "nosniff",
                            "X-Frame-Options": "DENY", "Content-Type": "text/html; charset=utf-8",
                            "Permissions-Policy": "microphone=(self), camera=(), geolocation=()"}.items():
            self.assertEqual(first.headers[name], value)
        self.assertIn("noindex", first.headers["X-Robots-Tag"])
        self.assertNotIn("Set-Cookie", first.headers)
        for secret in (CODE, "Savta", self.path.split("/")[2], "127.0.0.1"):
            self.assertNotIn(secret, first.body.decode())

    async def test_opening_the_page_never_rings(self):
        phone = await self.phone()
        for _ in range(5):
            await self.get(self.path)
        await self.connect(self.path + "/talk")
        with self.assertRaises(asyncio.TimeoutError):
            await self.frame(phone, wait=0.3)
        self.assertIsNone(self.hub.call)

    async def test_a_wrong_key_looks_like_any_other_path(self):
        await self.phone()
        self.hub.wrong_keys.next = 0
        elsewhere = await self.get("/favicon.ico")
        self.assertEqual(elsewhere.status, 404)
        with mock.patch.object(C, "WRONG_KEY_DELAY", 0.01):
            for path in ("/call/" + "A" * 22, "/call/", "/call/x/talk", self.path[:-1], self.path + "/", self.path + "/x",
                         self.path + "/talk", "/call/%2e%2e", "/call/" + "A" * 3000, self.path.upper().replace("/CALL/", "/call/")):
                self.assertEqual((await self.get(path)).known, elsewhere.known, path[:40])
            for path in ("/call/" + "A" * 22 + "/talk", self.path + "/other"):
                with self.assertRaises(websockets.exceptions.InvalidStatus) as refused:
                    await self.connect(path)
                self.assertEqual(refused.exception.response.status_code, 404)

    async def test_wrong_keys_wait_their_turn_and_the_right_one_and_phones_dont(self):
        await self.phone()
        self.hub.wrong_keys.next = 0
        started = time.monotonic()
        guesses = [asyncio.create_task(self.get(f"/call/{i:022d}")) for i in range(60)]
        await asyncio.sleep(0.3)
        self.assertEqual((await self.get(self.path)).status, 200)
        stale = await self.connect()
        await stale.send(json.dumps({"type": "hello", "token": "old-code"}))
        self.assertEqual((await self.frame(stale, wait=0.8))["code"], "unauthorized", "guessed links took a phone's turn")
        self.assertLess(time.monotonic() - started, 1.5)
        done = [task for task in guesses if task.done()]
        answered = [task for task in done if not task.exception() and task.result().status]
        self.assertLessEqual(len(answered), 2)
        self.assertGreaterEqual(len(done), 45, "guesses past the queue must not hold sockets")
        for task in guesses:
            task.cancel()
        await asyncio.gather(*guesses, return_exceptions=True)

    async def test_odd_requests_do_no_harm(self):
        await self.phone()
        self.hub.wrong_keys.next = 0
        with mock.patch.object(C, "WRONG_KEY_DELAY", 0.01):
            for lines in (["Host: a", "Host: b"], ["Upgrade: websocket", "Upgrade: h2c"], ["Origin: a", "Origin: b"],
                          ["Upgrade: \xff\xfe"], ["Host: \xe9<script>'\"; script-src *"], ["X: " + "y" * 7000]):
                answer = await self.get(self.path, *lines)
                self.assertIn(answer.status, (200, 400, 404, 426, 431), lines[0][:30])
                self.assertNotIn("<script>'", answer.headers.get("Content-Security-Policy", ""))
            strange = await self.get(self.path, host="evil.example; script-src *")
            self.assertNotIn("evil", strange.headers["Content-Security-Policy"])
            for method in ("POST", "HEAD", "PUT", "OPTIONS"):
                self.assertNotEqual((await self.get(self.path, method=method)).status, 200)
            await self.raw(b"GET " + self.path.encode() + b"\r\n\r\n")
            await self.raw(b"\x16\x03\x01\x02\x00\x01" * 20 + b"\r\n\r\n")
        self.assertEqual((await self.get(self.path)).status, 200)

    async def test_another_sites_page_cant_open_the_socket(self):
        await self.phone()
        for origin in ("https://evil.example", "null", "file://", f"https://127.0.0.1:{self.port}.evil.example", "http://127.0.0.1:1"):
            with self.assertRaises(websockets.exceptions.InvalidStatus, msg=origin) as refused:
                await self.dial(origin=origin)
            self.assertEqual(refused.exception.response.status_code, 404)
        ok = await self.dial(origin=f"http://127.0.0.1:{self.port}")
        self.assertEqual((await self.frame(ok))["type"], "ringing")

    async def test_the_tunnels_own_header_counts_for_the_origin(self):
        headers = websockets.datastructures.Headers
        for given, good in (({"Origin": "https://pc.tail.example", "Host": "pc.tail.example"}, True),
                            ({"Origin": "https://pc.tail.example", "Host": "pc.tail.example:443"}, True),
                            ({"Origin": "https://pc.tail.example:8443", "Host": "pc.tail.example:8443"}, True),
                            ({"Origin": "https://PC.tail.example", "Host": "127.0.0.1:8765", "X-Forwarded-Host": "pc.tail.example"}, True),
                            ({"Origin": "https://pc.tail.example", "Host": "127.0.0.1:8765"}, False),
                            ({"Origin": "https://[", "Host": "["}, False), ({"Host": "pc.tail.example"}, True)):
            self.assertEqual(C.same_origin(headers(given)), good, given)

    async def test_a_crowd_of_visitors_gets_a_short_answer(self):
        await self.phone()
        answers = await asyncio.gather(*(self.get(self.path) for _ in range(60)))
        statuses = [answer.status for answer in answers]
        self.assertEqual(set(statuses), {200, 503})
        self.assertLess(statuses.count(200), 30)
        self.assertLess(max(len(a.body) for a in answers if a.status == 503), 100)

    async def test_keys_never_reach_the_log_even_with_everything_logged(self):
        phone = await self.phone()
        key = self.path.split("/")[2]
        self.hub.wrong_keys.next = 0
        with mock.patch.object(C, "WRONG_KEY_DELAY", 0.01):
            await self.get(self.path)
            await self.get(self.path[:-3])
            await self.raw(f"GET {self.path}\r\n\r\n".encode())
            await self.raw(f"GET {self.path} HTTP/9.9\r\nHost: x\r\n\r\n".encode())
            await self.get("/other", f"Referer: https://home.example{self.path}", f"X-Key: {key}")
            await self.dial()
            await self.frame(phone)
            with mock.patch.object(self.hub, "page_answer", side_effect=RuntimeError(self.path)):
                self.assertEqual((await self.get(self.path)).status, 404)
        logging.getLogger("websockets.server").error("failed for %s", self.path, exc_info=(ValueError, ValueError(key), None))
        logging.getLogger("asyncio").warning("wrong %d", "arguments " + self.path)
        await phone.send(json.dumps({"type": "device", "push": "t0ken" * 12}))
        await phone.send(json.dumps({"type": "say", "id": "x", "text": "typed words"}))
        await phone.send(json.dumps({"type": "new_link"}))
        await asyncio.sleep(0.1)
        text = self.logged.getvalue()
        self.assertIn("GET /call/... HTTP/1.1", text, "this test must see the library's own request lines")
        for secret in (key, self.hub.links[0].key, "A" * 22, "t0ken" * 12, "typed words"):
            # The library shortens long frames in the middle.
            parts = {secret[i:i + 5] for i in range(len(secret) - 4)}
            self.assertEqual([part for part in parts if part in text], [], "part of a secret is in the log")


class RealAttacks(RealCase):
    async def closes(self, reader, wait=6):
        with contextlib.suppress(ConnectionError):
            while await asyncio.wait_for(reader.read(65536), wait):
                pass

    async def nobody_calls(self):
        for _ in range(60):
            if not self.hub.caller_sockets:
                break
            await asyncio.sleep(0.1)
        self.assertEqual(self.hub.caller_sockets, {}, "the socket is still held")

    async def test_a_frame_over_the_limit_ends_the_call(self):
        phone, caller = await self.talking()
        await caller.send(bytes(32_000))
        await caller.send(bytes(32_002))
        self.assertEqual((await self.frame(phone))["reason"], "caller_left")
        with self.assertRaises(websockets.exceptions.ConnectionClosed) as closed:
            await self.frame(caller)
        self.assertEqual(closed.exception.sent.code if closed.exception.sent else closed.exception.rcvd.code, 1009)

    async def test_a_small_frame_that_unpacks_to_a_huge_one_ends_the_call(self):
        phone = await self.phone()
        caller = await self.dial(compression="deflate")
        await self.frame(phone)
        packer = zlib.compressobj(wbits=-12)
        packed = (packer.compress(bytes(20_000_000)) + packer.flush(zlib.Z_SYNC_FLUSH))[:-4]
        self.assertLess(len(packed), 32_000)
        caller.transport.write(piece(0xC2, packed))
        self.assertEqual((await self.frame(phone))["reason"], "caller_left")

    async def test_broken_text_and_deep_or_odd_json_do_no_harm(self):
        phone, caller = await self.talking()
        for text in ("[" * 20000, "{" * 20000, '{"type":' * 500, "9" * 30000, '{"type": "\\ud800"}', "\x00", "null", '{"type": ["hang_up"]}',
                     '{"type": {"hang_up": 1}}', '{"type": "hello", "name": "again"}'):
            await caller.send(text)
        for text in ("[" * 60000, '{"type": "say", "id": 7}', '{"type": "say", "id": "%s", "text": {"a": 1}}' % self.call,
                     '{"type": "heard", "id": "%s"}' % self.call, "nonsense"):
            await phone.send(text)
        await phone.send(json.dumps({"type": "say", "id": self.call, "text": "still here"}))
        self.assertEqual(await self.frame(caller), {"type": "say", "text": "still here"})
        caller.transport.write(piece(0x81, b"\xff\xfe\xfd"))
        self.assertEqual((await self.frame(phone))["reason"], "caller_left")
        self.assertNotIn("Traceback", self.logged.getvalue().split("parser failed")[0].split("keepalive")[0].replace("DEBUG", ""))

    async def test_a_message_in_endless_empty_pieces_is_cut(self):
        await self.phone()
        reader, writer = await self.rude(self.path + "/talk")
        # Few enough to pass as something else than a flood of small frames.
        writer.write(piece(0x01, b"") + piece(0x00, b"") * 150)
        await self.closes(reader)
        await self.nobody_calls()

    async def test_pings_whose_answers_are_never_read_dont_fill_the_memory(self):
        await self.phone()
        reader, writer = await self.rude(self.path + "/talk")
        writer.write(piece(0x81, json.dumps({"type": "hello", "name": "x"}).encode()))
        writer.transport.pause_reading()
        flood = piece(0x89, bytes(125)) * 500
        with contextlib.suppress(ConnectionError):
            for _ in range(400):
                writer.write(flood)
                await asyncio.wait_for(writer.drain(), 8)
                if writer.transport.is_closing():
                    break
                await asyncio.sleep(0.01)
        await self.nobody_calls()

    async def test_a_caller_who_stops_reading_gets_recent_sound_and_costs_little_memory(self):
        phone, caller = await self.talking()
        caller.transport.pause_reading()
        spoken = sound(1.9, 8)
        with mock.patch.object(C, "MOST_AHEAD_SECONDS", 1000):
            for frame in frames_of(spoken * 20, 3200):
                await phone.send(frame)
        await asyncio.sleep(0.3)
        talking = self.hub.call.caller
        self.assertLessEqual(talking.sound_waiting, 32_000)
        ws = next(ws for ws, each in self.hub.caller_sockets.items() if each is talking)
        self.assertLessEqual(ws.transport.get_write_buffer_size(), 16_384)

    async def stalled(self, who):
        """The other end stops taking anything off this computer's hands, as a
        phone out of reach does. Nothing is reset or closed. The system itself
        takes in a few hundred kilobytes on localhost, so there is more."""
        ends = {}
        for each in ("phone", "caller"):
            sock = socket.socket()
            if each == who:
                sock.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 4096)
            sock.setblocking(False)
            await asyncio.get_running_loop().sock_connect(sock, ("127.0.0.1", self.port))
            if each == "phone":
                ends[each] = await self.phone(sock=sock)
            else:
                ends[each] = await self.dial(sock=sock)
        ringing = await self.frame(ends["phone"])
        await ends["phone"].send(json.dumps({"type": "answer", "id": ringing["id"]}))
        self.assertEqual((await self.frame(ends["phone"]))["state"], "connected")
        self.assertEqual([(await self.frame(ends["caller"]))["type"] for _ in range(2)], ["ringing", "connected"])
        lost = ends.pop(who)
        lost.transport.pause_reading()
        (other,) = ends.values()

        async def talk():
            while True:
                await other.send(sound(0.5))
                await asyncio.sleep(0.005)

        async def end():
            while (told := await self.frame(other, wait=30)).get("type") == "alive":
                pass
            return told

        talking = asyncio.create_task(talk())
        try:
            with mock.patch.object(C, "MOST_AHEAD_SECONDS", 10_000), mock.patch.object(C, "FLOOD_PAUSE", 0):
                return await asyncio.wait_for(end(), 10)
        finally:
            talking.cancel()

    async def test_a_phone_or_caller_out_of_reach_frees_the_line_within_seconds(self):
        with mock.patch.object(C, "SEND_SECONDS", 1, create=True):
            self.assertEqual((await self.stalled("phone")), {"type": "ended", "reason": "line_lost"})
            for _ in range(100):
                if not self.hub.phones:
                    break
                await asyncio.sleep(0.05)
            self.assertEqual(self.hub.phones, [], "the lost phone would still be rung")
            self.assertEqual((await self.stalled("caller"))["reason"], "caller_left")
            self.assertIsNone(self.hub.call)
            self.assertEqual(self.hub.offer("line").items[0][0], {"type": "ringing"})

    async def test_a_caller_who_sends_far_too_much_is_read_slowly(self):
        await self.phone()
        caller = await self.dial()
        with mock.patch.object(self.hub, "sound_from_caller", return_value=False) as passed, \
                mock.patch.object(C, "parsed", wraps=C.parsed) as read:
            for _ in range(500):
                await caller.send(bytes(3200))
            for _ in range(500):
                await caller.send("[" * 3200)
            await asyncio.sleep(0.5)
            first = passed.call_count + read.call_count
        self.assertGreater(first, 3)
        self.assertLess(first, 300, "a flood has to wait in its own connection")

    async def test_a_flood_of_tiny_frames_is_cut_before_it_holds_up_captions(self):
        await self.phone()
        hello = piece(0x81, json.dumps({"type": "hello", "name": "x"}).encode())
        for path, first in (("/", b""), (self.path + "/talk", hello)):
            for kind in (0x89, 0x8A, 0x82, 0x81):
                reader, writer = await self.rude(path)
                writer.write(first + piece(kind, b"") * 40_000)
                asleep = longest = 0
                ended = asyncio.create_task(self.closes(reader))
                while not ended.done():
                    asleep = time.monotonic()
                    await asyncio.sleep(0.005)
                    longest = max(longest, time.monotonic() - asleep)
                await ended
                self.assertLess(longest, 0.25, (path[:5], hex(kind)))
        # The flood may also come in one piece with the request itself.
        reader, writer = await asyncio.open_connection("127.0.0.1", self.port)
        self.addCleanup(writer.close)
        writer.write(b"GET / HTTP/1.1\r\nHost: x\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Version: 13\r\n"
                     b"Sec-WebSocket-Key: AAAAAAAAAAAAAAAAAAAAAA==\r\n\r\n" + piece(0x89, b"") * 40_000)
        started = time.monotonic()
        await asyncio.sleep(0.01)
        await self.closes(reader)
        self.assertLess(time.monotonic() - started, 1.5)

    async def test_the_pings_a_phone_needs_and_a_backlog_of_sound_are_no_flood(self):
        phone, caller = await self.talking()
        for _ in range(40):
            await asyncio.wait_for(await phone.ping(), 5)
        captions = await self.connect()
        await captions.send(json.dumps({"type": "hello", "token": CODE, "purpose": "captions"}))
        self.assertEqual((await self.frame(captions))["type"], "ready")
        for frame in frames_of(bytes(32000 * 60), 1376):
            await captions.send(frame)
        await asyncio.wait_for(await captions.ping(), 10)
        await phone.send(json.dumps({"type": "say", "id": self.call, "text": "still here"}))
        while (told := await self.frame(caller))["type"] == "alive":
            pass
        self.assertEqual(told["text"], "still here")

    async def test_long_silence_from_the_page_is_no_flood_and_reaches_the_phone(self):
        phone = await self.phone()
        caller = await self.dial(compression="deflate")
        await phone.send(json.dumps({"type": "answer", "id": (await self.frame(phone))["id"]}))
        self.assertEqual((await self.frame(phone))["state"], "connected")
        self.assertTrue(caller.protocol.extensions, "a browser packs silence into a few bytes")
        silent = 0
        with mock.patch.object(C, "MOST_AHEAD_SECONDS", 100):
            for _ in range(20):
                for _ in range(20):
                    await caller.send(bytes(1280))
                while silent % (20 * 1280) or not silent:
                    message = await asyncio.wait_for(phone.recv(), 5)
                    silent += len(message) if isinstance(message, bytes) else 0
                silent, whole = 0, silent
                self.assertEqual(whole, 20 * 1280)
        self.assertIsNotNone(self.hub.call)

    async def test_captions_stay_quick_while_callers_flood_the_page(self):
        await self.phone()

        async def caption():
            started = time.monotonic()
            ws = await self.connect()
            await ws.send(json.dumps({"type": "hello", "token": CODE, "purpose": "captions", "language": "he"}))
            self.assertEqual((await self.frame(ws))["type"], "ready")
            ready = time.monotonic() - started
            wave = (0.3 * 32767 * np.sin(np.arange(16000) * 2 * np.pi * 300 / 16000)).astype("<i2").tobytes()
            for frame in frames_of(wave + bytes(32000), 3200):
                await ws.send(frame)
            while not (await self.frame(ws)).get("final"):
                pass
            await ws.close()
            return ready, time.monotonic() - started

        flood = await asyncio.create_subprocess_exec(sys.executable, "-c", FLOOD, str(self.port), self.path,
                                                     stdout=asyncio.subprocess.PIPE, stdin=asyncio.subprocess.PIPE)
        try:
            self.assertEqual(await asyncio.wait_for(flood.stdout.readline(), 20), b"flooding\n")
            times = []
            for _ in range(6):
                times.append(await caption())
                self.assertEqual(len(S.waiting_hellos), 0, "callers took places meant for phones")
                self.assertLessEqual(len(self.hub.caller_sockets), 9)
            flood.stdin.write(b"stop\n")
            counts = json.loads(await asyncio.wait_for(flood.stdout.readline(), 20))
        finally:
            with contextlib.suppress(ProcessLookupError):
                flood.kill()
            await flood.wait()
        self.assertGreater(min(counts.values()), 20, counts)
        # A busy test machine alone makes one of these slow, not most.
        self.assertLess(sorted(ready for ready, _ in times)[len(times) // 2], 1.5, (times, counts))
        self.assertLess(sorted(whole for _, whole in times)[len(times) // 2], 2.5, (times, counts))


# Strangers with the link and without it, in a process of their own.
FLOOD = """
import asyncio, json, random, sys
import websockets

port, path = int(sys.argv[1]), sys.argv[2]
counts = dict(pages=0, guesses=0, sockets=0, frames=0)
socket_lines = ("Upgrade: websocket\\r\\nConnection: Upgrade\\r\\nSec-WebSocket-Version: 13\\r\\n"
                "Sec-WebSocket-Key: AAAAAAAAAAAAAAAAAAAAAA==\\r\\n")

async def ask(where, what, extra=""):
    reader, writer = await asyncio.open_connection("127.0.0.1", port)
    writer.write(f"GET {where} HTTP/1.1\\r\\nHost: x\\r\\n{extra}\\r\\n".encode())
    counts[what] += 1
    await asyncio.wait_for(reader.read(200), 3)
    if what == "sockets":
        await asyncio.sleep(0.05)
    writer.close()

async def noise():
    async with websockets.connect(f"ws://127.0.0.1:{port}{path}/talk", compression=None) as ws:
        await ws.send(json.dumps(dict(type="hello", name="x")))
        while True:
            await ws.send(bytes(32000))
            await ws.send("[" * 4000)
            counts["frames"] += 2
            await asyncio.sleep(0)

async def again(make):
    while True:
        try:
            await make()
        except (OSError, asyncio.TimeoutError, websockets.exceptions.WebSocketException):
            await asyncio.sleep(0.01)

async def main():
    makers = [lambda: ask(path, "pages")] * 8 + [lambda: ask(path + "/talk", "sockets", socket_lines)] * 12 + [noise] * 3
    makers += [lambda: ask(f"/call/{random.randrange(10 ** 21):022d}/talk", "guesses", socket_lines)] * 40
    tasks = [asyncio.create_task(again(make)) for make in makers]
    await asyncio.sleep(0.5)
    print("flooding", flush=True)
    await asyncio.to_thread(sys.stdin.readline)
    print(json.dumps(counts), flush=True)

asyncio.run(main())
"""


class WithoutCalls(RealCase):
    options = {"no_calls": True}

    async def test_the_switch_leaves_a_server_from_before_calls(self):
        self.assertIsNone(self.hub)
        ws = await self.connect()
        await ws.send(json.dumps({"type": "hello", "token": CODE, "purpose": "calls"}))
        self.assertEqual(await self.frame(ws), {"type": "ready", "model": "model", "version": 1, "server": S.SERVER_RELEASE})
        self.assertEqual((await self.get("/call/" + "A" * 22)).status, 426)
        self.assertEqual([name for name in os.listdir(self.folder) if "call" in name], [])


class Apart(unittest.TestCase):
    """What goes wrong with calls stays with calls."""

    def opened(self, **changes):
        with tempfile.TemporaryDirectory() as folder:
            args = types.SimpleNamespace(cert_dir=folder, no_calls=False)
            with contextlib.ExitStack() as stack:
                for target, name, value in changes.get("patches", ()):
                    stack.enter_context(mock.patch.object(target, name, value))
                with self.assertLogs(S.log, "ERROR") as logged:
                    self.assertIsNone(S.open_calls(args))
            return logged.output[0]

    def test_a_missing_page_or_an_old_library_turns_off_only_calls(self):
        self.assertIn("calls are off", self.opened(patches=[(C, "PAGE_FILE", "no-such-page.html")]))
        self.assertIn("Run setup again", self.opened(patches=[(C.websockets, "__version__", "13.1")]))

    def test_a_failure_is_shown_on_the_pairing_page_and_goes_when_calls_work_again(self):
        with tempfile.TemporaryDirectory() as folder:
            page = os.path.join(folder, "pairing.html")
            with open(page, "w", encoding="utf-8") as f:
                f.write("<h1>Ozen: pair a phone with this computer</h1>\n<p>code</p>")

            def shown():
                with open(page, encoding="utf-8") as f:
                    return html.unescape(f.read())

            args = types.SimpleNamespace(cert_dir=folder, no_calls=False)
            before = S.problem_dir
            self.addCleanup(setattr, S, "problem_dir", before)
            S.problem_dir = folder
            with mock.patch.object(C, "PAGE_FILE", "no-such-page.html"), self.assertLogs(S.log, "ERROR"):
                self.assertIsNone(S.open_calls(args))
            self.assertIn("Calls can't reach the phone", shown())
            hub = S.open_calls(args)
            self.assertNotIn("Calls can't reach the phone", shown())
            hub.note("Ozen could not wake the phone")
            self.assertIn("Ozen could not wake the phone", shown())
            hub.note("")
            self.assertNotIn("could not wake", shown())

    def test_the_command_line_has_a_switch_and_calls_are_on_without_it(self):
        seen = []

        async def serve(args, *rest):
            seen.append(args.no_calls)

        for argv in ([], ["--no-calls"]):
            with mock.patch.object(S, "serve", serve), mock.patch.object(S, "watch_problems"), \
                    mock.patch.object(S, "problem_gone"), mock.patch.object(S, "setup_logging"), \
                    mock.patch.object(sys, "argv", ["ozen_server.py", "--unload-after", "5", *argv]), \
                    mock.patch.dict("os.environ", {"OZEN_TOKEN": "x"}):
                asyncio.run(S.main())
        self.assertEqual(seen, [False, True])

    def test_setup_and_the_release_bring_the_files_along(self):
        root = Path(HERE).parent
        needed = {p.name for p in Path(HERE).glob("*.py") if not p.name.startswith("test_")}
        needed.add("call-page.html")
        for path, marker in (
            ("server/setup.sh", 'cp "$here/ozen_server.py"'),
            ("server/setup-windows.ps1", "Copy-Item (Join-Path $here 'ozen_server.py')"),
            (".github/workflows/release.yml", "zip -q ../ozen-home-server.zip "),
            (".github/workflows/windows-setup.yml", "foreach ($f in 'run.cmd'"),
        ):
            with self.subTest(path=path):
                lines = (root / path).read_text(encoding="utf-8").splitlines()
                listed, = [line for line in lines if marker in line]
                names = set(re.findall(r"[\w.-]+\.(?:py|html)\b", listed))
                self.assertEqual(needed - names, set(), path)


@unittest.skipUnless(shutil.which("node"), "needs node to run the page's own sound code")
class PageSound(unittest.TestCase):
    def run_js(self, script):
        code = re.search(r'<script type="text/plain" id="sound-code">(.*?)</script>', page_text(), re.S).group(1)
        done = subprocess.run(["node", "-"], input=code + script, capture_output=True, text=True, timeout=60)
        self.assertEqual(done.returncode, 0, done.stderr[-2000:])
        return json.loads(done.stdout)

    def test_the_microphone_keeps_speech_and_loses_what_would_fold_into_it(self):
        levels = self.run_js("""
        const level = (rate, hz) => {
          const out = [], framer = new Framer(rate, (frame) => {
            // As in the page: what is handed over is gone from here.
            out.push(...new Int16Array(structuredClone(frame.buffer, { transfer: [frame.buffer] })));
          });
          const tone = Float32Array.from({ length: rate }, (_, i) => 0.5 * Math.sin(2 * Math.PI * hz * i / rate));
          for (let i = 0; i < rate; i += 128) framer.push([tone.subarray(i, i + 128)]);
          const middle = out.slice(1000, 15000);
          return [out.length, Math.sqrt(middle.reduce((sum, s) => sum + (s / 32767) ** 2, 0) / middle.length) / (0.5 * Math.SQRT1_2)];
        };
        const all = {};
        for (const rate of [48000, 44100, 24000]) for (const hz of [200, 3000, 6500, 9000, 11000]) all[rate + " " + hz] = level(rate, hz);
        console.log(JSON.stringify(all));""")
        for name, (count, level) in levels.items():
            self.assertEqual(count, 16000, name)
            if int(name.split()[1]) < 8000:
                self.assertAlmostEqual(level, 1, delta=0.01, msg=name)
            else:
                self.assertLess(level, 0.001, name)

    def test_uneven_frames_play_evenly_and_a_late_burst_is_skipped(self):
        result = self.run_js("""
        const rate = 48000, buffer = new JitterBuffer(rate), out = new Float32Array(128), frame = new Int16Array(640).fill(8000);
        const play = (seconds) => { const all = []; for (let n = 0; n < seconds * rate; n += 128) { buffer.pull(out); all.push(...out); } return all; };
        const steady = [];
        for (let i = 0; i < 50; i++) { if (i % 2 === 0) { buffer.push(frame); buffer.push(frame); } steady.push(...play(0.04)); }
        const silentAfterStart = steady.slice(rate / 2).filter((s) => s === 0).length;
        const drained = play(1), quietAtEnd = drained.slice(-1000).every((s) => s === 0);
        for (let i = 0; i < 100; i++) buffer.push(frame);
        console.log(JSON.stringify({ silentAfterStart, quietAtEnd, waiting: buffer.level / rate, target: buffer.target / rate,
          jump: Math.max(...steady.map((s, i) => i ? Math.abs(s - steady[i - 1]) : 0)) }));""")
        self.assertEqual((result["silentAfterStart"], result["quietAtEnd"]), (0, True))
        self.assertLessEqual(result["waiting"], result["target"] + 0.4)
        self.assertLess(result["jump"], 0.05)


# As much of a browser as the page touches.
BROWSER = """
let now = 0, timers = [];
const made = { sockets: [], asked: 0, spoken: [], nodes: {} }, on = {};
const element = () => ({ hidden: false, textContent: "", value: "", checked: true, children: [], listeners: {}, attributes: {},
  classList: { toggle() {} }, setAttribute(name, value) { this.attributes[name] = value; }, focus() {}, scrollIntoView() {},
  addEventListener(kind, act) { this.listeners[kind] = act; }, append(child) { this.children.push(child); },
  replaceChildren() { this.children = []; }, get firstChild() { return { remove: () => this.children.shift() }; } });
const elements = {}, kept = {};
const define = (name, value) => Object.defineProperty(globalThis, name, { value, configurable: true, writable: true });
define("document", { documentElement: {}, hidden: false, createElement: element, addEventListener: (kind, act) => { on[kind] = act; },
  getElementById: (id) => elements[id] || (elements[id] = element()) });
define("window", globalThis);
define("addEventListener", (kind, act) => { on[kind] = act; });
define("scrollTo", () => {});
define("isSecureContext", SECURE);
define("location", { origin: "https://home.example", pathname: "/call/KEY" });
define("localStorage", { getItem: (name) => kept[name] || null, setItem: (name, value) => { kept[name] = value; } });
define("performance", { now: () => now });
define("setInterval", (act) => { timers.push(act); return timers.length; });
define("clearInterval", () => { timers = []; });
define("speechSynthesis", { getVoices: () => [{ lang: "en_US" }, { lang: "iw-IL" }], speak: (words) => made.spoken.push(words), cancel() {} });
define("SpeechSynthesisUtterance", class { constructor(text) { this.text = text; } });
const track = { enabled: true, readyState: "live", stop() {} };
define("navigator", { languages: LANGUAGES, mediaDevices: { getUserMedia: async (wanted) => {
  made.asked++; made.wanted = wanted;
  return { getTracks: () => [track], getAudioTracks: () => [track] };
} } });
define("AudioContext", class { constructor() { this.state = "running"; this.audioWorklet = { addModule: async () => {} }; made.contexts = (made.contexts || 0) + 1; }
  async resume() {} async close() {} createMediaStreamSource() { return { connect() {}, disconnect() {} }; } });
define("AudioWorkletNode", class { constructor(context, name) { this.port = { postMessage() {} }; made.nodes[name] = this; } connect() {} });
define("WebSocket", class { static OPEN = 1; constructor(url) { this.url = url; this.sent = []; this.readyState = 0; this.bufferedAmount = 0; made.sockets.push(this); }
  send(data) { this.sent.push(data); } close() { this.readyState = 3; } });
const tick = () => new Promise((done) => setImmediate(done));
const dial = async () => { elements.start.listeners.submit({ preventDefault() {} }); await tick(); await tick();
  const socket = made.sockets.at(-1); socket.readyState = 1; socket.onopen(); return socket; };
const told = (socket, frame) => socket.onmessage({ data: JSON.stringify(frame) });
const mic = (level, seconds) => { for (let i = 0; i < seconds * 25; i++) {
  now += 40; made.nodes.microphone.port.onmessage({ data: new Int16Array(640).fill(level).buffer });
  if (now % 1000 === 0) timers.forEach((act) => act()); } };
const sounds = (socket) => socket.sent.filter((each) => typeof each !== "string").length;
const loud = (socket) => socket.sent.filter((each) => typeof each !== "string" && new Int16Array(each).some((sample) => sample)).length;
"""


@unittest.skipUnless(shutil.which("node"), "needs node to run the page's own script")
class PageBehaviour(unittest.TestCase):
    def run_page(self, test, languages=("en-US",), secure=True):
        script = re.search(r'<script nonce="{{nonce}}">\s*"use strict";(.*?)</script>', page_text(), re.S).group(1)
        whole = BROWSER.replace("SECURE", json.dumps(secure)).replace("LANGUAGES", json.dumps(languages)) + script
        whole += "\n(async () => { const result = {};" + test + "; console.log(JSON.stringify(result)); process.exit(0); })();"
        done = subprocess.run(["node", "-"], input=whole, capture_output=True, text=True, timeout=60)
        self.assertEqual(done.returncode, 0, done.stderr[-2000:])
        return json.loads(done.stdout)

    def test_nothing_rings_or_listens_before_the_tap(self):
        result = self.run_page("""
        result.before = [made.sockets.length, made.asked, made.contexts || 0];
        elements.name.value = "Dana";
        elements.start.listeners.submit({ preventDefault() {} });
        result.inTheTap = [made.asked, made.contexts, made.sockets.length];
        await tick(); await tick();
        const socket = made.sockets[0]; socket.readyState = 1; socket.onopen();
        result.url = socket.url; result.sent = socket.sent; result.wanted = made.wanted.audio; result.kept = kept""")
        self.assertEqual((result["before"], result["inTheTap"]), ([0, 0, 0], [1, 1, 0]))
        self.assertEqual(result["url"], "wss://home.example/call/KEY/talk")
        self.assertEqual([json.loads(frame) for frame in result["sent"]], [{"type": "hello", "name": "Dana", "language": "en"}])
        self.assertTrue(result["wanted"]["echoCancellation"])
        self.assertEqual(result["kept"], {"name": "Dana"})

    def test_the_voice_goes_out_only_while_connected_and_not_muted(self):
        result = self.run_page("""
        const socket = await dial();
        told(socket, { type: "ringing" }); mic(500, 1); result.ringing = sounds(socket);
        told(socket, { type: "connected", name: "Savta" }); mic(500, 1); result.connected = sounds(socket);
        elements.mute.listeners.click(); mic(500, 1); result.muted = [sounds(socket), track.enabled, elements.detail.textContent];
        elements.mute.listeners.click(); mic(500, 1); result.unmuted = [sounds(socket), track.enabled];
        socket.bufferedAmount = 40000; mic(500, 1); result.congested = sounds(socket);
        socket.bufferedAmount = 0; elements.hang.listeners.click(); mic(500, 1);
        result.ended = [sounds(socket), socket.sent.at(-1), socket.readyState]""")
        self.assertEqual((result["ringing"], result["connected"]), (0, 25))
        self.assertEqual(result["muted"], [25, False, "Your microphone is off. They can't hear you."])
        self.assertEqual((result["unmuted"], result["congested"]), ([50, True], 50))
        self.assertEqual(result["ended"], [50, '{"type":"hang_up"}', 3])

    def test_a_microphone_that_gives_nothing_is_shown_and_sends_nothing(self):
        result = self.run_page("""
        const socket = await dial(), notice = () => $("notice").hidden ? "" : $("notice").textContent;
        told(socket, { type: "connected", name: "" });
        mic(100, 3); result.talking = notice();
        mic(0, 4); result.pause = notice();
        mic(0, 3); result.silent = notice(); result.sent = sounds(socket);
        mic(100, 2); result.back = notice(); result.after = sounds(socket);
        now += 7000; timers.forEach((act) => act()); result.gone = notice()""")
        self.assertEqual((result["talking"], result["pause"], result["back"]), ("", "", ""))
        self.assertIn("No sound is coming from your microphone", result["silent"])
        self.assertEqual(result["gone"], result["silent"])
        self.assertEqual((result["sent"], result["after"]), (75 + 50, 75 + 50 + 50))

    def test_a_dead_line_ends_the_call_on_the_page(self):
        result = self.run_page("""
        const state = () => [elements.title.textContent, elements.detail.textContent, call === null];
        const seconds = (n) => { for (let i = 0; i < n; i++) { now += 1000; timers.forEach((act) => act()); } };
        let socket = await dial(); told(socket, { type: "ringing" });
        for (let i = 0; i < 9; i++) { seconds(5); told(socket, { type: "alive" }); } result.alive = state();
        seconds(20); result.ringing = state();
        socket = await dial(); told(socket, { type: "connected", name: "Savta" });
        seconds(12); socket.onmessage({ data: new ArrayBuffer(1280) }); seconds(12); result.talking = state();
        seconds(10); result.dead = state(); result.closed = socket.readyState;
        elements.start.listeners.submit({ preventDefault() {} }); await tick(); await tick(); seconds(20); result.neverOpened = state();
        socket = await dial(); told(socket, { type: "connected" }); now += 600000; timers.forEach((act) => act()); result.wokenPage = state()""")
        self.assertFalse(result["alive"][2])
        self.assertEqual(result["ringing"], ["The connection was lost", "You can call again.", True])
        self.assertFalse(result["talking"][2], "sound is a sign of life too")
        self.assertEqual((result["dead"], result["closed"]), (result["ringing"], 3))
        self.assertEqual(result["neverOpened"][0], "Couldn't connect")
        self.assertFalse(result["wokenPage"][2], "a page that was frozen for a while first hears what is waiting for it")

    def test_coming_back_from_the_background_says_what_may_be_lost(self):
        result = self.run_page("""
        const socket = await dial(), notice = () => $("notice").textContent;
        told(socket, { type: "connected" }); mic(100, 1);
        const away = (seconds, heard) => { document.hidden = true; on.visibilitychange(); if (heard) mic(100, seconds); else now += seconds * 1000;
          document.hidden = false; on.visibilitychange(); };
        away(10, true); result.kept = notice(); away(10, false); result.lost = notice()""")
        self.assertEqual(result["kept"], "")
        self.assertIn("some of your words may not have arrived", result["lost"])

    def test_declined_unanswered_and_unavailable_read_the_same(self):
        result = self.run_page("""
        result.words = [];
        for (const frame of [{ type: "unavailable" }, { type: "ended", reason: "no_answer" }, { type: "busy" }, { type: "ended", reason: "line_lost" },
                             { type: "ended", reason: "hung_up" }]) {
          const socket = await dial(); told(socket, frame);
          result.words.push(elements.title.textContent + "|" + elements.detail.textContent);
        }
        const cut = await dial(); cut.onclose(); result.cut = elements.title.textContent;
        elements.start.listeners.submit({ preventDefault() {} }); await tick(); await tick();
        made.sockets.at(-1).onclose(); result.refused = elements.title.textContent""")
        self.assertEqual(result["words"][0], result["words"][1])
        self.assertEqual(len(set(result["words"])), 4)
        self.assertEqual((result["cut"], result["refused"]), ("The connection was lost", "Couldn't connect"))

    def test_a_reply_is_shown_as_text_and_read_in_its_own_language(self):
        result = self.run_page("""
        const socket = await dial(); told(socket, { type: "connected" }); made.spoken.length = 0;
        for (const text of ["\\u05e9\\u05dc\\u05d5\\u05dd", "<b>hi</b>", "\\u0420\\u0443\\u0441"]) {
          told(socket, { type: "say", text });
          result[text] = [elements.replies.children.at(-1).textContent, (made.spoken.at(-1) || {}).lang, elements.replies.attributes["aria-live"]];
        }
        elements.aloud.checked = false; told(socket, { type: "say", text: "quiet" });
        result.count = made.spoken.length; result.live = elements.replies.attributes["aria-live"];
        told(socket, { type: "ending", seconds: 60 }); result.ending = $("notice").textContent""")
        self.assertEqual(result["\u05e9\u05dc\u05d5\u05dd"], ["\u05e9\u05dc\u05d5\u05dd", "iw-IL", "off"])
        self.assertEqual(result["<b>hi</b>"], ["<b>hi</b>", "en_US", "off"])
        self.assertEqual(result["\u0420\u0443\u0441"][2], "polite", "with no Russian voice a screen reader reads it")
        self.assertEqual((result["count"], result["live"]), (2, "polite"))
        self.assertIn("one minute", result["ending"])

    def test_the_page_doesnt_send_its_own_reading_voice_as_the_callers(self):
        result = self.run_page("""
        const socket = await dial(); told(socket, { type: "connected", name: "Savta" }); mic(500, 1); made.spoken.length = 0;
        const count = () => loud(socket), detail = () => elements.detail.textContent;
        result.before = detail(); let sent = count();
        told(socket, { type: "say", text: "I am at home" }); told(socket, { type: "say", text: "Come at five" });
        mic(500, 6); result.whileReading = [count() - sent, detail(), $("notice").textContent];
        made.spoken[0].onend(); mic(500, 1); result.stillReading = count() - sent;
        made.spoken[1].onend(); mic(500, 2); result.after = [count() - sent, detail()];
        told(socket, { type: "say", text: "stuck" });
        for (let i = 0; i < 6; i++) { mic(500, 5); told(socket, { type: "alive" }); } sent = count(); mic(500, 1); result.neverEnded = [count() - sent, detail()];
        told(socket, { type: "say", text: "off" }); elements.mute.listeners.click(); result.muted = detail();
        elements.aloud.checked = false; elements.aloud.listeners.change(); elements.mute.listeners.click(); mic(500, 1); sent = count();
        told(socket, { type: "say", text: "not read" }); mic(500, 1); result.notRead = count() - sent""")
        self.assertEqual(result["whileReading"], [0, "Reading the reply aloud. They can't hear you until it ends.", ""])
        self.assertEqual(result["stillReading"], 0)
        self.assertGreater(result["after"][0], 35)
        self.assertEqual(result["after"][1], result["before"])
        self.assertEqual(result["neverEnded"], [25, result["before"]], "some browsers never say that they finished")
        self.assertEqual(result["muted"], "Your microphone is off. They can't hear you.")
        self.assertEqual(result["notRead"], 25)

    def test_while_it_reads_it_sends_silence_so_the_line_doesnt_seem_quiet(self):
        result = self.run_page("""
        const socket = await dial(), notice = () => $("notice").textContent; told(socket, { type: "connected" });
        const during = (act) => { const all = sounds(socket), real = loud(socket); act(); return [sounds(socket) - all, loud(socket) - real, notice()]; };
        const read = () => { told(socket, { type: "say", text: "a long answer ".repeat(9) }); return made.spoken.at(-1); };
        const alive = (level, seconds) => { for (let i = 0; i < seconds; i += 2) { mic(level, 2); told(socket, { type: "alive" }); } };
        mic(500, 1);
        let words = read();
        result.reading = during(() => alive(500, 10)); result.size = socket.sent.at(-1).byteLength;
        words.onend(); mic(500, 0.32); result.back = during(() => mic(500, 1));
        words = read(); result.canceller = during(() => alive(0, 10)); words.onend();
        result.pauseAfter = during(() => mic(0, 4)); mic(500, 0.4); result.speaksAgain = during(() => mic(500, 1));
        words = read(); alive(0, 10); words.onend(); mic(0, 7); result.reallyBroken = notice(); mic(500, 1); result.mended = notice();
        words = read(); mic(500, 1); words.onerror(); mic(500, 0.32); result.cutByBrowser = during(() => mic(500, 1));
        read(); read(); mic(500, 1); elements.aloud.checked = false; elements.aloud.listeners.change(); mic(500, 0.32);
        result.cutByPerson = during(() => mic(500, 1)); elements.aloud.checked = true;
        words = read(); result.noFramesAtAll = during(() => { for (let i = 0; i < 8; i++) { now += 1000; timers.forEach((act) => act()); } });
        words.onend(); mic(500, 0.32); result.backAgain = during(() => mic(500, 1));
        words = read(); elements.mute.listeners.click(); result.muted = during(() => alive(500, 4))""")
        self.assertEqual(result["reading"], [250, 0, ""])
        self.assertEqual(result["size"], 1280)
        self.assertEqual(result["back"], [25, 25, ""])
        self.assertEqual(result["canceller"], [250, 0, ""], "echo cancelling may leave nothing of the microphone")
        self.assertEqual(result["pauseAfter"][2], "", "a pause after the reading is no broken microphone")
        self.assertEqual(result["speaksAgain"], [25, 25, ""])
        self.assertIn("No sound is coming from your microphone", result["reallyBroken"])
        self.assertEqual(result["mended"], "")
        for cut in ("cutByBrowser", "cutByPerson", "backAgain"):
            self.assertEqual(result[cut], [25, 25, ""], cut)
        self.assertGreaterEqual(result["noFramesAtAll"][0], 7, "a phone may stop the microphone while it speaks")
        self.assertEqual(result["noFramesAtAll"][1:], [0, ""])
        self.assertEqual(result["muted"][:2], [0, 0], "muted is muted")

    def test_the_language_comes_from_the_browser(self):
        for languages, expected in ((["he-IL"], ["he", "rtl"]), (["iw"], ["he", "rtl"]), (["fr-FR", "he"], ["he", "rtl"]),
                                    (["en-GB"], ["en", "ltr"]), (["fr-FR"], ["en", "ltr"]), ([], ["en", "ltr"])):
            result = self.run_page("result.page = [document.documentElement.lang, document.documentElement.dir];"
                                   "result.title = elements.title.textContent", languages)
            self.assertEqual(result["page"], expected, languages)
            self.assertEqual(bool(re.search("[\u05d0-\u05ea]", result["title"])), expected[0] == "he")

    def test_without_https_it_explains_and_offers_no_call(self):
        result = self.run_page("result.detail = elements.detail.textContent; result.promises = elements.promises.hidden;"
                               "result.shown = Object.keys(elements).includes('start') && elements.start.hidden", secure=False)
        self.assertIn("https", result["detail"])
        self.assertFalse(result["promises"])
        self.assertIn('<form id="start" hidden>', page_text())


if __name__ == "__main__":
    unittest.main()
