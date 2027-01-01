"""Hours of captions for two simulated phones against the home-computer server.

Starts server/ozen_server.py from this checkout on free local ports with a
pairing code of its own, streams looped clips from two phones at the speed
of a microphone, and reads the server's memory, threads, open files, sockets
and CPU from /proc (Linux only). Every ten minutes it prints a table row,
and at the end it says whether anything kept growing.

  python scripts/server-soak.py CLIPS_FOLDER --minutes 120

Run it with the Python that has server/requirements.txt installed.
CLIPS_FOLDER holds 16 kHz mono WAV files. See docs/home-computer-soak.md.
"""
import argparse
import asyncio
import glob
import json
import os
import secrets
import shutil
import socket
import ssl
import subprocess
import sys
import tempfile
import time

import numpy as np
import soundfile as sf
import websockets

SERVER_DIR = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "server")
sys.path.insert(0, SERVER_DIR)
import lan_tls  # noqa: E402

RATE = 16_000
# What an iPhone and an Android phone send at a time.
IPHONE_CHUNK, ANDROID_CHUNK = 688, 1600
GAP_SECONDS = 1.2
SAMPLE_SECONDS = 10
CHECK_SECONDS = 60
PAUSED_SECONDS = 60

# What counts as flat, from the end of warm-up to the end of the run.
RSS_BAND = 0.05
RSS_FLOOR_MB = 40
THREADS_BAND = 2
FILES_BAND = 2
DELAY_BAND_SECONDS = 0.5
# The server starts warning that captions are behind at 20 seconds.
BEHIND_SECONDS = 20


def free_ports(count):
    held = [socket.socket() for _ in range(count)]
    try:
        for s in held:
            s.bind(("127.0.0.1", 0))
        return [s.getsockname()[1] for s in held]
    finally:
        for s in held:
            s.close()


def room_audio(folder, first):
    """Every clip once, starting at `first`, each followed by a quiet room."""
    paths = sorted(glob.glob(os.path.join(folder, "*.wav")))
    if not paths:
        raise SystemExit(f"no .wav clips in {folder}")
    noise = np.random.default_rng(first)
    parts = []
    for path in paths[first % len(paths):] + paths[:first % len(paths)]:
        audio, rate = sf.read(path, dtype="float32")
        if audio.ndim > 1:
            audio = audio.mean(1)
        if rate != RATE:
            raise SystemExit(f"{path} is {rate} Hz; this needs 16 kHz")
        parts += [audio, noise.normal(0, 0.0005, int(GAP_SECONDS * RATE)).astype(np.float32)]
    return (np.clip(np.concatenate(parts), -1, 1) * 32767).astype("<i2")


class Phone:
    def __init__(self, name, url, audio, chunk, pin=None):
        self.name, self.url, self.audio, self.chunk, self.pin = name, url, audio, chunk, pin
        self.finals, self.live = [], []
        self.worst_send_delay = 0.0
        self.error = None

    async def connect(self, token, purpose):
        context = None
        if self.pin:
            # As the app does: the certificate is trusted by its pin alone.
            context = ssl.create_default_context()
            context.check_hostname = False
            context.verify_mode = ssl.CERT_NONE
        ws = await websockets.connect(self.url, ssl=context, max_size=2**22, open_timeout=30)
        if self.pin:
            der = ws.transport.get_extra_info("ssl_object").getpeercert(binary_form=True)
            if lan_tls.der_pin(der) != self.pin:
                raise RuntimeError("the server's certificate does not match its pin")
        await ws.send(json.dumps({"type": "hello", "version": 1, "token": token, "language": "he",
                                  "vocabulary": ["רותי", "אבישג"], "purpose": purpose, "client": f"soak {self.name}"}))
        reply = json.loads(await ws.recv())
        if reply.get("type") != "ready":
            raise RuntimeError(f"server refused: {reply}")
        return ws

    async def caption(self, token, seconds):
        try:
            ws = await self.connect(token, "captions")
            start = time.monotonic()
            receiver = asyncio.create_task(self.receive(ws, start))
            sent = 0
            while sent < seconds * RATE:
                at = sent % len(self.audio)
                piece = self.audio[at:at + self.chunk]
                await ws.send(piece.tobytes())
                sent += len(piece)
                late = time.monotonic() - (start + sent / RATE)
                self.worst_send_delay = max(self.worst_send_delay, late)
                await asyncio.sleep(max(0.0, -late))
                if receiver.done():
                    raise RuntimeError("the server closed the connection")
            await ws.send(json.dumps({"type": "end"}))
            await asyncio.wait_for(receiver, 120)
            await ws.close()
        except Exception as error:
            self.error = repr(error)

    async def receive(self, ws, start):
        async for message in ws:
            msg = json.loads(message)
            if msg.get("type") != "text":
                continue
            now = time.monotonic()
            lag = now - (start + msg["end_s"])
            if msg["final"]:
                if msg["text"]:
                    self.finals.append((now, lag))
            else:
                self.live.append((now, lag))


async def check_now_and_then(phone, token, failures):
    """The app's "is the computer there?" connection, which opens and hangs up."""
    while True:
        await asyncio.sleep(CHECK_SECONDS)
        try:
            ws = await phone.connect(token, "check")
            await ws.close()
        except Exception as error:
            failures.append(repr(error))


def read_process(pid):
    with open(f"/proc/{pid}/status") as f:
        status = dict(line.split(":", 1) for line in f)
    with open(f"/proc/{pid}/stat") as f:
        fields = f.read().rsplit(")", 1)[1].split()
    files = sockets = 0
    for name in os.listdir(f"/proc/{pid}/fd"):
        try:
            target = os.readlink(f"/proc/{pid}/fd/{name}")
        except OSError:
            continue
        files += 1
        sockets += target.startswith("socket:")
    return {"rss_mb": int(status["VmRSS"].split()[0]) / 1024, "threads": int(status["Threads"]),
            "files": files, "sockets": sockets,
            "cpu_seconds": (int(fields[11]) + int(fields[12])) / os.sysconf("SC_CLK_TCK")}


async def sample(pid, samples, path):
    with open(path, "w") as out:
        while True:
            row = {"at": time.monotonic(), **read_process(pid)}
            samples.append(row)
            out.write(json.dumps(row) + "\n")
            out.flush()
            await asyncio.sleep(SAMPLE_SECONDS)


def interval_row(start, end, samples, phones):
    inside = [s for s in samples if start <= s["at"] < end]
    if len(inside) < 2:
        return None
    finals = [lag for p in phones for at, lag in p.finals if start <= at < end]
    live = [lag for p in phones for at, lag in p.live if start <= at < end]
    by_phone = {}
    for phone in phones:
        by_phone[phone.name] = {}
        for label, events in (("live words", phone.live), ("finished lines", phone.finals)):
            delays = [lag for at, lag in events if start <= at < end]
            by_phone[phone.name][label] = float(np.median(delays)) if delays else None
    took = inside[-1]["at"] - inside[0]["at"]
    return {"rss_mb": float(np.median([s["rss_mb"] for s in inside])),
            "rss_max_mb": max(s["rss_mb"] for s in inside),
            "threads": int(np.median([s["threads"] for s in inside])),
            "files": int(np.median([s["files"] for s in inside])),
            "sockets": int(np.median([s["sockets"] for s in inside])),
            "cpu": 100 * (inside[-1]["cpu_seconds"] - inside[0]["cpu_seconds"]) / took,
            "lines": len(finals), "by_phone": by_phone,
            "live_lag": float(np.median(live)) if live else None,
            "final_lag": float(np.median(finals)) if finals else None,
            "final_lag_95": float(np.percentile(finals, 95)) if finals else None}


HEADER = ("| minutes | RSS MB (median / max) | threads | open files | sockets | CPU % | lines "
          "| live words behind, s | finished line behind, s (median / 95%) |\n"
          "|---|---|---|---|---|---|---|---|---|")


def seconds(value):
    return "-" if value is None else f"{value:.2f}"


def table_line(label, row):
    return (f"| {label} | {row['rss_mb']:.0f} / {row['rss_max_mb']:.0f} | {row['threads']} | {row['files']} "
            f"| {row['sockets']} | {row['cpu']:.0f} | {row['lines']} | {seconds(row['live_lag'])} "
            f"| {seconds(row['final_lag'])} / {seconds(row['final_lag_95'])} |")


def verdict(rows):
    """What grew after warm-up (the first interval), as a list of sentences.

    The first third of the rest is compared with the last third, so one slow
    interval on a busy computer does not read as growth.
    """
    if len(rows) < 4:
        return ["too short to judge: it takes four intervals, one of warm-up and three to compare"]
    after = rows[1:]
    third = len(after) // 3

    def grew(key):
        early = [r[key] for r in after[:third] if r[key] is not None]
        late = [r[key] for r in after[-third:] if r[key] is not None]
        return float(np.median(late) - np.median(early)) if early and late else 0.0

    problems = []
    band = max(RSS_FLOOR_MB, RSS_BAND * after[0]["rss_mb"])
    if grew("rss_mb") > band:
        problems.append(f"memory grew by {grew('rss_mb'):.0f} MB (allowed {band:.0f})")
    for key, name, allowed in (("threads", "threads", THREADS_BAND), ("files", "open files", FILES_BAND),
                               ("sockets", "sockets", FILES_BAND)):
        if grew(key) > allowed:
            problems.append(f"{name} climbed by {grew(key):.0f}")
    for phone in after[0]["by_phone"]:
        for label in ("live words", "finished lines"):
            delays = [r["by_phone"][phone][label] for r in after]
            if label == "finished lines" and None in delays:
                problems.append(f"phone {phone}: captions stopped for a whole interval")
            measured = [lag for lag in delays if lag is not None]
            if measured and np.median(measured) >= BEHIND_SECONDS:
                problems.append(f"phone {phone}: {label} were at least {BEHIND_SECONDS} s behind")
    for key, name in (("live_lag", "live words"), ("final_lag", "finished lines")):
        if grew(key) > DELAY_BAND_SECONDS:
            problems.append(f"{name} fell {grew(key):.2f} s further behind")
    return problems


async def wait_until_listening(server, port, log):
    deadline = time.monotonic() + 1800
    while time.monotonic() < deadline:
        if server.poll() is not None:
            break
        try:
            socket.create_connection(("127.0.0.1", port), 1).close()
            return
        except OSError:
            await asyncio.sleep(1)
    with open(log, encoding="utf-8", errors="replace") as f:
        raise SystemExit("the server did not start:\n" + f.read()[-3000:])


async def soak(args):
    out = args.out or tempfile.mkdtemp(prefix="ozen-soak-")
    os.makedirs(out, exist_ok=True)
    token = secrets.token_urlsafe(12)
    port, tls_port = free_ports(2)
    certificates = tempfile.mkdtemp(prefix="ozen-soak-cert-")
    cert_path, _ = lan_tls.ensure_certificate(certificates)
    log = os.path.join(out, "server.log")
    command = [sys.executable, os.path.join(SERVER_DIR, "ozen_server.py"), "--host", "127.0.0.1",
               "--port", str(port), "--tls-port", str(tls_port), "--cert-dir", certificates,
               "--model", args.model, "--device", args.device, "--compute-type", args.compute_type]
    with open(log, "w") as f:
        server = subprocess.Popen(command, env={**os.environ, "OZEN_TOKEN": token}, stdout=f, stderr=f)
    try:
        await wait_until_listening(server, tls_port, log)
        phones = [Phone("one", f"ws://127.0.0.1:{port}", room_audio(args.clips, 0), IPHONE_CHUNK),
                  Phone("two", f"wss://127.0.0.1:{tls_port}", room_audio(args.clips, 17), ANDROID_CHUNK,
                        lan_tls.certificate_pin(cert_path))]
        samples, check_failures, rows = [], [], []
        start = time.monotonic()
        helpers = [asyncio.create_task(sample(server.pid, samples, os.path.join(out, "samples.jsonl"))),
                   asyncio.create_task(check_now_and_then(phones[0], token, check_failures))]
        talking = [asyncio.create_task(p.caption(token, args.minutes * 60)) for p in phones]
        print(HEADER, flush=True)
        interval = args.interval * 60
        total = args.minutes * 60
        done = 0
        while done < total:
            end = min(done + interval, total)
            await asyncio.sleep(max(0.0, start + end - time.monotonic()))
            row = interval_row(start + done, start + end, samples, phones)
            if row and end - done >= interval / 2:
                rows.append(row)
                print(table_line(f"{done / 60:g}-{end / 60:g}", row), flush=True)
            done = end
            if server.poll() is not None or all(t.done() for t in talking) and done < total:
                break
        await asyncio.gather(*talking)
        for helper in helpers:
            if helper.done():
                check_failures.append(repr(helper.exception()))
            helper.cancel()
        problems = verdict(rows)
        problems += [f"phone {p.name}: {p.error}" for p in phones if p.error]
        if check_failures:
            problems.append(f"{len(check_failures)} connection checks or samples failed: {check_failures[0]}")
        if server.poll() is not None:
            problems.append(f"the server exited with {server.returncode}")
        with open(log, encoding="utf-8", errors="replace") as f:
            bad = [line.strip() for line in f if "Traceback" in line or "failed" in line or "ended with" in line]
        if bad:
            problems.append(f"{len(bad)} lines in the server's log report a failure: {bad[0]}")
        gaps = [b["at"] - a["at"] for a, b in zip(samples, samples[1:])]
        if max(gaps, default=0) > PAUSED_SECONDS:
            problems.insert(0, f"this run says nothing: everything stood still for {max(gaps):.0f} s "
                               "(the computer slept or the job was frozen), so run it again")
        print(f"\nlines: {', '.join(f'phone {p.name} {len(p.finals)}' for p in phones)}")
        print(f"longest the simulated microphones ran late: {max(p.worst_send_delay for p in phones):.2f} s; "
              f"longest between two samples: {max(gaps, default=0):.0f} s")
        print("PASS: flat after warm-up" if not problems else "FAIL:\n  " + "\n  ".join(problems))
        print(f"raw samples and the server's log: {out}")
        return 1 if problems else 0
    finally:
        server.terminate()
        try:
            server.wait(30)
        except subprocess.TimeoutExpired:
            server.kill()
        shutil.rmtree(certificates, ignore_errors=True)


def main():
    p = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    p.add_argument("clips", help="a folder of 16 kHz mono WAV files")
    p.add_argument("--minutes", type=float, default=120)
    p.add_argument("--interval", type=float, default=10, help="minutes per table row; the first row is warm-up")
    p.add_argument("--model", default="ivrit-ai/whisper-large-v3-turbo-ct2")
    p.add_argument("--device", default="cuda")
    p.add_argument("--compute-type", default="float16")
    p.add_argument("--out", help="where the samples and the server's log go (default: a new temporary folder)")
    sys.exit(asyncio.run(soak(p.parse_args())))


if __name__ == "__main__":
    main()
