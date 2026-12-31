#!/usr/bin/env python3
"""Everything around the phone for App/OzenUITests/RealCallUITests.swift: the
real home computer program with its real speech recognition, the network
between it and the phone, a relative who calls and talks, and the sound of
the room. All of it on 127.0.0.1.

  home.py --work <empty folder> --clips <folder with refs.jsonl> [server options]

The test asks for things with POST /do {"do": "..."} on --port (see `Stage`),
and everything that happens, on every side, is written with one clock to
<work>/events.jsonl, which report.py reads.
"""
import argparse
import array
import asyncio
import contextlib
import json
import os
import random
import re
import secrets
import signal
import sys
import time
import wave
from pathlib import Path

import websockets

SERVER = Path(__file__).resolve().parents[2] / "server"
RATE = 16_000
FRAME_SECONDS = 0.04
FRAME = int(RATE * FRAME_SECONDS)
BOOT_SECONDS = 180
# As in call-page.html; reading aloud at about the speed of a phone's voice.
DEAD_AFTER_SECONDS = 15
READS_PER_SECOND = 13


def room_noise(samples):
    """Never pure silence: no microphone gives that."""
    return array.array("h", (random.randint(-6, 6) for _ in range(samples))).tobytes()


class Clip:
    @classmethod
    def read(cls, path):
        with wave.open(str(path)) as f:
            if (f.getframerate(), f.getnchannels(), f.getsampwidth()) != (RATE, 1, 2):
                raise SystemExit(f"{path} isn't 16 kHz mono 16-bit")
            return cls(path.stem, f.readframes(f.getnframes()))

    def __init__(self, name, pcm):
        self.name, self.pcm = name, pcm
        samples = array.array("h", self.pcm)
        step = RATE // 50
        loud = [max(map(abs, samples[i:i + step])) for i in range(0, len(samples), step)]
        voiced = [i for i, peak in enumerate(loud) if peak > 0.06 * max(loud)]
        self.speech_begins, self.speech_ends = voiced[0] / 50, (voiced[-1] + 1) / 50

    def part(self, start, end):
        """Every piece equally loud, as one person would say them."""
        samples = array.array("h", self.pcm[int(start * RATE) * 2:int(end * RATE) * 2])
        gain = 12_000 / max(map(abs, samples))
        return array.array("h", (round(sample * gain) for sample in samples)).tobytes()


class Voice:
    """A steady stream of sound, like a microphone's: clips when there are
    any, the quiet of a room otherwise."""

    def __init__(self, who, note):
        self.who, self.note = who, note
        self.waiting = []
        self.playing = None
        self.done = asyncio.Event()
        self.done.set()

    def say(self, clips, gap=1.5):
        for clip in clips:
            self.waiting += [clip, gap]
        self.done.clear()

    def stop(self):
        self.waiting, self.playing = [], None
        self.done.set()

    def next_frame(self):
        if self.playing is None and self.waiting:
            what = self.waiting.pop(0)
            is_clip = isinstance(what, Clip)
            self.playing = [what if is_clip else None, what.pcm if is_clip else room_noise(int(what * RATE)), 0]
            if is_clip:
                self.note(self.who, "speaks", clip=what.name, begins_in=what.speech_begins, ends_in=what.speech_ends)
        if self.playing is None:
            self.done.set()
            return room_noise(FRAME)
        clip, pcm, at = self.playing
        frame = pcm[at:at + FRAME * 2]
        self.playing[2] += len(frame)
        if self.playing[2] >= len(pcm):
            self.playing = None
        return frame + room_noise(FRAME - len(frame) // 2)

    async def frames(self):
        began = time.monotonic()
        count = 0
        while True:
            yield self.next_frame()
            count += 1
            await asyncio.sleep(max(0.0, began + count * FRAME_SECONDS - time.monotonic()))


class Relative:
    """Someone at the call page, as the page behaves (call-page.html): its
    microphone runs from the moment the call connects until it ends, with
    silence in its place while a typed answer is read aloud, and it gives the
    line up when it hears nothing for a while."""

    def __init__(self, who, stage):
        self.who, self.stage = who, stage
        self.voice = Voice(who, stage.note)
        self.state = "calling"
        self.says, self.heard, self.reason = [], "", ""
        self.ever_heard = []
        self.sound = bytearray()
        self.sound_times = []
        self.ws = None
        self.last_word = self.reads_until = 0.0
        self.leaves_after = self.breaks_after = None

    async def call(self, address, name):
        note = self.stage.note
        note(self.who, "calls", name=name)
        tasks = []
        try:
            async with websockets.connect(address, max_size=2**20) as self.ws:
                await self.ws.send(json.dumps({"type": "hello", "name": name, "language": "he"}))
                self.last_word = time.monotonic()
                tasks.append(asyncio.create_task(self.watch()))
                async for message in self.ws:
                    self.last_word = time.monotonic()
                    if isinstance(message, bytes):
                        if not self.sound:
                            note(self.who, "first sound from the phone")
                        self.sound_times.append((round(time.time(), 3), len(message)))
                        self.sound += message
                        continue
                    frame = json.loads(message)
                    kind = frame.pop("type")
                    if kind == "alive":
                        continue
                    note(self.who, kind, **frame)
                    if kind == "say":
                        self.says.append(frame["text"])
                        self.reads_until = max(self.reads_until, time.monotonic()) + 0.5 + len(frame["text"]) / READS_PER_SECOND
                    elif kind == "ending":
                        continue
                    elif kind == "heard":
                        self.heard = frame["text"]
                        self.ever_heard.append(self.heard)
                    else:
                        self.state, self.reason = kind, frame.get("reason", "")
                    if kind == "connected":
                        tasks.append(asyncio.create_task(self.talk()))
        except (OSError, websockets.WebSocketException) as error:
            note(self.who, "connection failed", error=type(error).__name__)
        finally:
            for task in tasks:
                task.cancel()
        if self.state in ("calling", "ringing", "connected"):
            self.state = "cut off"
        note(self.who, "is off the line", state=self.state)
        self.keep_sound()

    async def talk(self):
        sent = 0
        with contextlib.suppress(websockets.ConnectionClosed):
            async for frame in self.voice.frames():
                reading = time.monotonic() <= self.reads_until
                await self.ws.send(bytes(len(frame)) if reading else frame)
                sent += 1
                if self.leaves_after and sent * FRAME_SECONDS >= self.leaves_after:
                    if self.breaks_after is not None:
                        self.stage.keep(self.stage.break_network(self.breaks_after))
                    return await self.hang_up()

    async def watch(self):
        while time.monotonic() - self.last_word <= DEAD_AFTER_SECONDS:
            await asyncio.sleep(0.5)
        self.stage.note(self.who, "gives up a dead line")
        self.ws.transport.abort()

    async def hang_up(self):
        if self.ws:
            self.stage.note(self.who, "hangs up")
            with contextlib.suppress(websockets.ConnectionClosed):
                await self.ws.send(json.dumps({"type": "hang_up"}))

    def keep_sound(self):
        if not self.sound:
            return
        self.stage.recordings += 1
        name = self.stage.work / f"heard-by-{self.who}-{self.stage.recordings:02}"
        with wave.open(f"{name}.wav", "wb") as f:
            f.setnchannels(1)
            f.setsampwidth(2)
            f.setframerate(RATE)
            f.writeframes(bytes(self.sound))
        Path(f"{name}.json").write_text(json.dumps(self.sound_times))

    def now(self):
        return {"state": self.state, "reason": self.reason, "says": self.says, "heard": self.heard, "ever_heard": " | ".join(self.ever_heard),
                "seconds_heard": round(len(self.sound) / 2 / RATE, 2), "talking": not self.voice.done.is_set()}


class Network:
    """Between the phone and the home computer. Cut, nothing gets through
    and nobody is told, as when Wi-Fi or the internet goes away."""

    def __init__(self, port):
        self.port = port
        self.up = asyncio.Event()
        self.up.set()
        self.open = set()

    def cut(self):
        """As when the computer's router starts again: the phone is told."""
        for writer in list(self.open):
            writer.transport.abort()

    async def carry(self, reader, writer):
        self.open.add(writer)
        try:
            await self.connect(reader, writer)
        finally:
            self.open.discard(writer)

    async def connect(self, reader, writer):
        await self.up.wait()
        try:
            there, back = await asyncio.open_connection("127.0.0.1", self.port)
        except OSError:
            writer.transport.abort()
            return

        async def pump(source, sink):
            try:
                while data := await source.read(65_536):
                    await self.up.wait()
                    sink.write(data)
                    await sink.drain()
            except OSError:
                pass
            await self.up.wait()
            sink.close()

        await asyncio.gather(pump(reader, back), pump(there, writer))


class Stage:
    """What the test can ask for. Each `do_` method is one request."""

    def __init__(self, args):
        self.args = args
        self.work = Path(args.work)
        self.home = Path(args.home or self.work / "home")
        self.home.mkdir(parents=True, exist_ok=True)
        code = self.home / "pairing-code"
        if not code.exists():
            code.write_text(secrets.token_urlsafe(12))
        self.code = code.read_text()
        self.relay_port, self.plain_port, self.tls_port = args.port + 1, args.port + 2, args.port + 3
        self.network = Network(self.tls_port)
        self.clips = {path.stem: Clip.read(path) for path in sorted(Path(args.clips).glob("*.wav"))}
        self.room = Voice("room", self.note)
        self.relatives = {}
        self.server = None
        self.is_ready = False
        self.recordings = 0
        self.tasks = set()
        self.events = open(self.work / "events.jsonl", "a", encoding="utf-8")

    def clip(self, name):
        """"03", or sentences made of pieces without a pause between them:
        "03+04+02:0-2.4" is clips 03 and 04 and the start of 02."""
        if name not in self.clips:
            sound = b""
            for piece in name.split("+"):
                whole, _, times = piece.partition(":")
                clip = self.clips[whole]
                start, end = map(float, times.split("-")) if times else (clip.speech_begins - 0.1, clip.speech_ends + 0.1)
                sound += clip.part(max(0, start), end)
            sound += room_noise(RATE // 5)
            with wave.open(str(self.work / f"joined-{name.replace(':', '_')}.wav"), "wb") as f:
                f.setnchannels(1), f.setsampwidth(2), f.setframerate(RATE)
                f.writeframes(sound)
            return Clip(name, sound)
        return self.clips[name]

    def note(self, who, what, **more):
        self.events.write(json.dumps({"at": round(time.time(), 3), "who": who, "what": what, **more}, ensure_ascii=False) + "\n")
        self.events.flush()

    def keep(self, coroutine):
        task = asyncio.create_task(coroutine)
        self.tasks.add(task)
        task.add_done_callback(self.tasks.discard)

    async def start_server(self):
        log = open(self.work / "server.log", "a", encoding="utf-8")
        before = log.tell()
        self.note("computer", "starts")
        self.server = await asyncio.create_subprocess_exec(
            sys.executable, str(SERVER / "ozen_server.py"), "--host", "127.0.0.1", "--port", str(self.plain_port),
            "--tls-port", str(self.tls_port), "--cert-dir", str(self.home), "--general-model", "",
            "--model", self.args.model, "--device", self.args.device, "--compute-type", self.args.compute_type,
            stdout=log, stderr=log, env={**os.environ, "OZEN_TOKEN": self.code, "PYTHONDONTWRITEBYTECODE": "1"})
        for _ in range(BOOT_SECONDS * 5):
            if self.server.returncode is not None:
                break
            text = (self.work / "server.log").read_text(encoding="utf-8")[before:]
            if "over TLS" in text:
                self.note("computer", "is ready")
                self.is_ready = True
                return
            await asyncio.sleep(0.2)
        raise SystemExit("the home computer program didn't start:\n" + (self.work / "server.log").read_text(encoding="utf-8")[-2000:])

    async def stop_server(self, gently=True):
        if self.server and self.server.returncode is None:
            self.server.send_signal(signal.SIGTERM if gently else signal.SIGKILL)
            await self.server.wait()
        self.note("computer", "is off", gently=gently)

    async def do_pairing(self, _):
        """The link inside the QR code of the real pairing page."""
        maker = await asyncio.create_subprocess_exec(
            sys.executable, str(SERVER / "pairing.py"), "--address", "127.0.0.1", "--tls-port", str(self.relay_port),
            "--cert-dir", str(self.home), "--code-file", str(self.home / "pairing-code"), "--out", str(self.home / "pairing.html"),
            "--no-open", stdout=asyncio.subprocess.PIPE)
        printed = (await maker.communicate())[0].decode()
        return {"link": re.search(r"^Link: (\S+)$", printed, re.M)[1]}

    def link_path(self):
        links = json.loads((self.home / "call-links.json").read_text())["links"]
        return f"/call/{links[0]['key']}"

    async def do_call(self, ask):
        who = ask["who"]
        relative = self.relatives[who] = Relative(who, self)
        relative.voice.say([self.clip(name) for name in ask.get("clips", [])], ask.get("gap", 1.5))
        relative.leaves_after = ask.get("leaves_after")
        relative.breaks_after = ask.get("breaks_after")
        try:
            path = self.link_path()
        except OSError:
            relative.state = "no link"
            self.note(who, "has no link to call")
            return relative.now()
        self.keep(relative.call(f"ws://127.0.0.1:{self.plain_port}{path}/talk", ask.get("name", "")))
        return relative.now()

    async def do_talk(self, ask):
        relative = self.relatives[ask["who"]]
        relative.voice.say([self.clip(name) for name in ask["clips"]], ask.get("gap", 1.5))
        return relative.now()

    async def do_ask(self, ask):
        return self.relatives[ask["who"]].now()

    async def do_hang_up(self, ask):
        await self.relatives[ask["who"]].hang_up()
        return {}

    async def do_room(self, ask):
        self.room.say([self.clip(name) for name in ask["clips"]], ask.get("gap", 1.5))
        return {}

    async def do_room_now(self, _):
        return {"talking": not self.room.done.is_set()}

    async def break_network(self, after):
        await asyncio.sleep(after)
        self.network.up.clear()
        self.network.cut()
        self.note("network", "breaks", after_the_caller_left=after)

    async def do_network(self, ask):
        self.network.up.set() if ask["up"] else self.network.up.clear()
        self.note("network", "is up" if ask["up"] else "is down")
        return {}

    async def do_stop_computer(self, ask):
        await self.stop_server(ask.get("gently", True))
        return {}

    async def do_start_computer(self, _):
        self.is_ready = False
        self.keep(self.start_server())
        return {}

    async def do_asks_ready(self, _):
        return {"ready": self.is_ready}

    async def do_mark(self, ask):
        ask = {key: value for key, value in ask.items() if key != "do"}
        if ask["what"] == "begins":
            ask["load"] = round(os.getloadavg()[0], 1)
        self.note("phone", ask.pop("what"), **ask)
        return {}

    async def do_clips(self, _):
        return {"clips": {name: {"begins": clip.speech_begins, "ends": clip.speech_ends} for name, clip in self.clips.items()}}

    async def answer(self, reader, writer):
        try:
            head = (await reader.readuntil(b"\r\n\r\n")).decode()
            method, path = head.split(" ", 2)[:2]
            if path == "/microphone":
                await self.play_room(writer)
            elif method == "POST" and path == "/do":
                size = int(re.search(r"content-length: *(\d+)", head, re.I)[1])
                ask = json.loads(await reader.readexactly(size))
                try:
                    told = await getattr(self, "do_" + ask["do"])(ask)
                    status = "200 OK"
                except Exception as error:
                    told, status = {"error": f"{type(error).__name__}: {error}"}, "500 Error"
                    self.note("stage", "a request failed", asked=ask, **told)
                body = json.dumps(told).encode()
                writer.write(f"HTTP/1.1 {status}\r\nContent-Type: application/json\r\nContent-Length: {len(body)}\r\nConnection: close\r\n\r\n".encode() + body)
                await writer.drain()
        except (OSError, asyncio.IncompleteReadError):
            pass
        finally:
            writer.close()

    async def play_room(self, writer):
        """One listener at a time: a newer one takes the room over."""
        self.note("room", "is listened to")
        writer.write(b"HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n")
        try:
            async for frame in self.room.frames():
                writer.write(frame)
                await writer.drain()
        finally:
            self.note("room", "is no longer listened to")

    async def run(self):
        await self.start_server()
        control = await asyncio.start_server(self.answer, "127.0.0.1", self.args.port)
        network = await asyncio.start_server(self.network.carry, "127.0.0.1", self.relay_port)
        stop = asyncio.Event()
        for name in (signal.SIGTERM, signal.SIGINT):
            asyncio.get_running_loop().add_signal_handler(name, stop.set)
        print(f"ready on http://127.0.0.1:{self.args.port}", flush=True)
        await stop.wait()
        control.close()
        network.close()
        await self.stop_server()


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--work", required=True)
    p.add_argument("--clips", required=True)
    p.add_argument("--home", help="the computer's own folder; an earlier run's keeps its phones paired")
    p.add_argument("--port", type=int, default=18700)
    p.add_argument("--model", default="ivrit-ai/whisper-large-v3-turbo-ct2")
    p.add_argument("--device", default="cpu")
    p.add_argument("--compute-type", default="int8")
    asyncio.run(Stage(p.parse_args()).run())


if __name__ == "__main__":
    main()
