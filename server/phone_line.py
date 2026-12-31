"""Opt-in, incoming-only SIP prototype. No listener is started on import."""

import asyncio
import hashlib
import ipaddress
import re
import secrets
import ssl
import struct
from urllib.request import parse_http_list, parse_keqv_list

import numpy as np


# Windowed sinc at 3.7 kHz. Preserve the delay line across packet boundaries.
_TAPS = np.sinc(np.arange(-64, 65) * (3700 / 8000)) * np.blackman(129)
_TAPS /= _TAPS.sum()


class Audio:
    def __init__(self, pt):
        self.alaw = pt == 8
        self.rx = np.zeros(128)
        self.tx = np.zeros(128)

    def decode(self, packet):
        x = np.frombuffer(packet, np.uint8).astype(np.int32) ^ (85 if self.alaw else 255)
        segment = (x >> 4) & 7
        low = (x & 15) << 4
        if self.alaw:
            samples = np.where(segment == 0, low + 8, (low + 264) << np.maximum(segment - 1, 0))
            samples = np.where(x & 128, samples, -samples)
        else:
            samples = (((low >> 1) + 132) << segment) - 132
            samples = np.where(x & 128, -samples, samples)
        up = np.zeros(samples.size * 2)
        up[::2] = samples * 2
        block = np.concatenate((self.rx, up))
        self.rx = block[-128:].copy()
        return np.convolve(block, _TAPS, "valid").round().clip(-32768, 32767).astype("<i2").tobytes()

    def encode(self, pcm):
        block = np.concatenate((self.tx, np.frombuffer(pcm, "<i2")))
        self.tx = block[-128:].copy()
        x = np.convolve(block, _TAPS, "valid")[::2].round().clip(-32768, 32767).astype(np.int32)
        if self.alaw:
            magnitude = np.where(x < 0, -1 - x, x)
            mask = np.where(x < 0, 85, 213)
        else:
            magnitude = np.minimum(np.abs(x), 32635) + 132
            mask = np.where(x < 0, 127, 255)
        segment = np.maximum(np.frexp(magnitude)[1] - 8, 0)
        shift = np.maximum(segment + 3, 4 if self.alaw else 3)
        code = (segment << 4) | ((magnitude >> shift) & 15)
        return (code ^ mask).astype(np.uint8).tobytes()


class Jitter:
    def __init__(self):
        self.next = None
        self.frames = {}
        self.started = False

    def put(self, sequence, packet):
        if self.next is None or (not self.frames and 32 <= (sequence - self.next) % 65536 < 32768):
            self.next = sequence
        if not self.started and 0 < (self.next - sequence) % 65536 < 4:
            if all((seq - sequence) % 65536 < 32 for seq in self.frames):
                self.next = sequence
        if (sequence - self.next) % 65536 < 32:
            self.frames.setdefault(sequence, packet)

    def pop(self):
        self.started = True
        packet = self.frames.pop(self.next, None)
        self.next = (self.next + 1) % 65536
        return packet


def token():
    return secrets.token_hex(12)


def authorization(challenge, user, password, uri):
    scheme, _, params = challenge.partition(" ")
    fields = {k.lower(): v for k, v in parse_keqv_list(parse_http_list(params)).items()}
    algorithm = fields.get("algorithm", "MD5").upper()
    if scheme.lower() != "digest" or algorithm not in ("SHA-256", "MD5"):
        raise ValueError
    if "auth" not in fields.get("qop", "auth").lower().replace(" ", "").split(","):
        raise ValueError
    realm, nonce = fields["realm"], fields["nonce"]
    if any('"' in v or "\\" in v for v in fields.values()):
        raise ValueError

    def digest(value):
        return hashlib.new(algorithm.replace("-", "").lower(), value.encode()).hexdigest()

    cnonce = token()
    first = digest(f"{user}:{realm}:{password}")
    last = digest(f"REGISTER:{uri}")
    response = digest(f"{first}:{nonce}:00000001:{cnonce}:auth:{last}")
    opaque = f', opaque="{fields["opaque"]}"' if "opaque" in fields else ""
    return (f'Digest username="{user}", realm="{realm}", nonce="{nonce}", uri="{uri}", '
            f'algorithm={algorithm}, response="{response}", qop=auth, nc=00000001, '
            f'cnonce="{cnonce}"{opaque}')


def parse(data):
    head, _, body = data.decode().partition("\r\n\r\n")
    lines = head.split("\r\n")
    headers = {}
    for line in lines[1:]:
        key, value = line.split(":", 1)
        key = key.lower()
        if key in headers or not value.isprintable():
            raise ValueError
        headers[key] = value.strip()
    if int(headers.get("content-length", 0)) != len(body.encode()):
        raise ValueError
    return lines[0], headers, body


def offer(body, ip):
    lines = body.splitlines()
    media, = [line for line in lines if line.startswith("m=")]
    address, = [line for line in lines if line.startswith("c=")]
    kind, port, profile, *formats = media.split()
    if (address != f"c=IN IP4 {ip}" or kind != "m=audio" or profile != "RTP/AVP"
            or not 1024 <= int(port) <= 65535
            or any(line in ("a=sendonly", "a=recvonly", "a=inactive") or
                   (line.startswith("a=ptime:") and line != "a=ptime:20") for line in lines)):
        raise ValueError
    for fmt in formats:
        if fmt in ("0", "8"):
            codec = "PCMU" if fmt == "0" else "PCMA"
            for line in lines:
                if line.startswith(f"a=rtpmap:{fmt} ") and line.split()[1].upper() != codec + "/8000":
                    raise ValueError
            return int(fmt), int(port)
    raise ValueError


class UDP(asyncio.DatagramProtocol):
    def __init__(self, receive):
        self.datagram_received = receive


async def endpoint(peer, receive):
    transport, _ = await asyncio.get_running_loop().create_datagram_endpoint(
        lambda: UDP(receive), remote_addr=peer)
    return transport


class PhoneLine:
    def __init__(self, provider, user, domain, password, relay, *, tls=None):
        ip, port = provider
        if (str(ipaddress.IPv4Address(ip)) != ip or not 1 <= port <= 65535
                or not re.fullmatch(r"[+\w.-]+", user, re.ASCII)
                or not re.fullmatch(r"[a-zA-Z0-9.-]+", domain) or not password):
            raise ValueError("Invalid phone line settings")
        if tls is not None and (not tls.check_hostname or tls.verify_mode != ssl.CERT_REQUIRED):
            raise ValueError("TLS requires certificate and host name verification")
        self.tls, self.domain = tls, domain
        self.provider = provider
        self.user, self.password, self.relay = user, password, relay
        self.uri = f"sip:{domain}"
        self.account = f"<sip:{user}@{domain}>"
        self.registration, self.tag = token(), token()
        self.serial = 0
        self.login = asyncio.Event()
        self.lost = asyncio.Event()
        self.refused = False
        self.valid_until = 0
        self.call = self.timer = self.sip = None
        self.recent = {}
        self.tasks = set()

    async def start(self):
        self.loop = asyncio.get_running_loop()
        if self.tls:
            reader, self.sip = await asyncio.wait_for(asyncio.open_connection(
                *self.provider, ssl=self.tls, server_hostname=self.domain, limit=8192), 10)
            self.track(self.read_tls(reader))
        else:
            self.sip = await endpoint(self.provider, self.receive)
        self.ip, port = self.sip.get_extra_info("sockname")
        self.local = f"{self.ip}:{port}"
        self.contact = f"sip:{self.user}@{self.local}"
        if self.tls:
            self.contact += ";transport=tls"
        self.register()

    def track(self, coroutine):
        task = self.loop.create_task(coroutine)
        self.tasks.add(task)
        task.add_done_callback(self.tasks.discard)

    async def read_tls(self, reader):
        try:
            while True:
                head = await reader.readuntil(b"\r\n\r\n")
                size, = re.findall(rb"(?im)^Content-Length:[ \t]*(\d+)[ \t]*\r$", head)
                if len(head) + int(size) > 8192:
                    break
                self.receive(head + await reader.readexactly(int(size)), self.provider)
                await self.sip.drain()
        except (OSError, ValueError, asyncio.IncompleteReadError, asyncio.LimitOverrunError):
            pass
        self.timer.cancel()
        self.login.set()
        self.lost.set()
        self.valid_until = 0
        self.sip.close()
        if self.call:
            self.call.finish(remote=True)

    def send(self, packet):
        if self.tls:
            if not self.sip.is_closing():
                self.sip.write(packet)
        else:
            self.sip.sendto(packet)

    async def close(self):
        self.valid_until = 0
        if self.timer:
            self.timer.cancel()
        if self.call:
            self.call.finish()
            if self.call:
                self.call.release()
        if self.sip:
            self.sip.close()
        for task in self.tasks:
            task.cancel()
        await asyncio.gather(*self.tasks, return_exceptions=True)
        self.password = None
        self.recent.clear()

    def via(self):
        transport = "TLS" if self.tls else "UDP"
        return f"SIP/2.0/{transport} {self.local};branch=z9hG4bK{token()};rport"

    def schedule(self, seconds):
        if self.timer:
            self.timer.cancel()
        self.timer = self.loop.call_later(seconds, self.register)

    def register(self, auth=""):
        self.serial += 1
        self.pending = self.via()
        self.challenged = bool(auth)
        self.send((f"REGISTER {self.uri} SIP/2.0\r\nVia: {self.pending}\r\nMax-Forwards: 70\r\n"
                   f"From: {self.account};tag={self.tag}\r\nTo: {self.account}\r\n"
                   f"Call-ID: {self.registration}\r\nCSeq: {self.serial} REGISTER\r\n"
                   f"Contact: <{self.contact}>\r\nExpires: 300\r\n{auth}Content-Length: 0\r\n\r\n").encode())
        self.schedule(30)

    def registered(self, status, h):
        if (not self.pending or h["call-id"] != self.registration
                or h["cseq"] != f"{self.serial} REGISTER"
                or self.pending.split(";rport")[0] != h["via"].split(";rport")[0]):
            return
        if status == "401" and not self.challenged:
            auth = authorization(h["www-authenticate"], self.user, self.password, self.uri)
            self.register(f"Authorization: {auth}\r\n")
        elif status == "200" and self.challenged:
            contact = h["contact"]
            if not contact.startswith(f"<{self.contact}>") or "," in contact:
                return
            match = re.search(r";expires=(\d+)", contact)
            seconds = min(300, int(match[1] if match else h["expires"]))
            self.pending = None
            self.valid_until = self.loop.time() + seconds
            self.schedule(max(0.5, seconds * 0.8) if seconds > 0 else 30)
            self.login.set()
        elif status in ("401", "403", "407"):
            self.refused = True
            self.login.set()
            self.lost.set()

    def reply(self, h, status, to, body=""):
        content = "Content-Type: application/sdp\r\n" if body else ""
        data = (f"SIP/2.0 {status}\r\nVia: {h['via']}\r\nFrom: {h['from']}\r\nTo: {to}\r\n"
                f"Call-ID: {h['call-id']}\r\nCSeq: {h['cseq']}\r\nContact: <{self.contact}>\r\n"
                f"{content}Content-Length: {len(body.encode())}\r\n\r\n{body}").encode()
        self.send(data)
        return data

    def remember(self, key, response):
        if len(self.recent) >= 64:
            self.recent.pop(next(iter(self.recent)))
        self.recent[key] = (self.loop.time() + 32, response)
        if len(self.recent) == 1:
            self.loop.call_later(32, self.expire_replies)

    def expire_replies(self):
        now = self.loop.time()
        self.recent = {key: item for key, item in self.recent.items() if item[0] > now}
        if self.recent:
            self.loop.call_at(min(item[0] for item in self.recent.values()), self.expire_replies)

    def receive(self, data, peer):
        if peer != self.provider or len(data) > 8192:
            return
        try:
            line, h, body = parse(data)
            method, target, version = line.split(" ", 2)
            if method == "SIP/2.0":
                self.registered(target, h)
                return
            number, verb = h["cseq"].split()
            if (verb != method or version != "SIP/2.0" or target != self.contact
                    or not 0 <= int(number) < 2**31):
                return
            key = (h["call-id"], h["from"], number, h["via"])
            transaction = (method, key, h["to"])
            cached = self.recent.get(transaction)
            if cached and self.loop.time() < cached[0]:
                self.send(cached[1])
                return
            call = self.call
            if method == "INVITE":
                if call and key == call.key:
                    self.send(call.response)
                    return
                if self.loop.time() >= self.valid_until or ";tag=" in h["to"]:
                    return
                to = h["to"] + ";tag=" + token()
                if call:
                    self.remember(transaction, self.reply(h, "486 Busy Here", to))
                    return
                try:
                    if h["content-type"].lower() != "application/sdp":
                        raise ValueError
                    pt, port = offer(body, peer[0])
                    contact = re.fullmatch(r"<(sip:[^<>\s]+)>", h["contact"])
                    if not contact or "record-route" in h or ";tag=" not in h["from"]:
                        raise ValueError
                except (KeyError, ValueError, IndexError):
                    self.reply(h, "488 Not Acceptable Here", to)
                    return
                if self.relay is None or (not hasattr(self.relay, "offer") and not self.relay.links):
                    self.reply(h, "480 Temporarily Unavailable", to)
                    return
                self.call = Caller(self, key, h, to, contact[1], pt, port)
                self.track(self.call.run())
            elif call and key[:2] == call.key[:2]:
                if method == "CANCEL" and key == call.key and not call.accepted:
                    self.remember(transaction, self.reply(h, "200 OK", call.to))
                    call.finish("487 Request Terminated")
                elif h["to"] == call.to and call.accepted:
                    if method == "ACK" and number == call.key[2]:
                        call.acked = True
                        call.retry.cancel()
                        if call.closed:
                            call.release()
                    elif method == "BYE" and int(number) > int(call.key[2]):
                        self.remember(transaction, self.reply(h, "200 OK", call.to))
                        if call.closed:
                            call.release(remote=True)
                        else:
                            call.finish(remote=True)
        except (ValueError, KeyError, IndexError, OverflowError):
            return


class Caller:
    """In-memory caller side of the link relay."""

    def __init__(self, line, key, headers, to, target, pt, port):
        self.line, self.key, self.headers = line, key, headers
        self.to, self.target, self.pt = to, target, pt
        self.peer = (line.provider[0], port)
        if hasattr(line.relay, "offer"):
            number = re.fullmatch(r'[^<>]*<sips?:(\+?[0-9]{2,20})@[^<>]+>.*', headers["from"], re.I)
            if number and "id" not in headers.get("privacy", "").lower():
                self.caller = line.relay.offer("line", number=number[1])
            else:
                self.caller = line.relay.offer("line", name="Phone caller")
            self.send_sound = self.caller.send_sound
            self.hang_up = self.caller.hang_up
        else:
            self.caller = line.relay.ring("Phone caller", line.relay.links[0])
            self.send_sound = lambda pcm: line.relay.sound_from_caller(self.caller, pcm)
            self.hang_up = lambda: line.relay.caller_left(self.caller)
        self.accepted = self.closed = False
        self.acked = False
        self.expiry = line.loop.call_later(45, self.finish)
        self.response = line.reply(headers, "100 Trying", headers["to"])
        self.media = self.clock = self.retry = None
        self.audio, self.jitter = Audio(pt), Jitter()
        self.outgoing = bytearray()
        self.sequence = secrets.randbits(16)
        self.timestamp, self.source = secrets.randbits(32), secrets.randbits(32)
        self.remote_source = self.play_at = None

    async def run(self):
        try:
            async for event in self.caller:
                if self.closed:
                    break
                await self.send(event)
        except OSError:
            pass
        finally:
            self.finish()

    async def send(self, frame):
        if self.closed:
            return
        if isinstance(frame, bytes):
            if self.accepted and len(frame) % 2 == 0 and len(self.outgoing) + len(frame) <= 64000:
                self.outgoing.extend(frame)
            return
        event = frame
        kind = event["type"]
        if kind == "ringing" and not self.accepted:
            self.response = self.line.reply(self.headers, "180 Ringing", self.to)
        elif kind == "connected" and not self.accepted:
            media = await endpoint(self.peer, self.receive)
            if self.closed:
                media.close()
                return
            self.media = media
            ip, port = media.get_extra_info("sockname")
            body = (f"v=0\r\no=- {secrets.randbits(60)} 1 IN IP4 {ip}\r\ns=-\r\nc=IN IP4 {ip}\r\nt=0 0\r\n"
                    f"m=audio {port} RTP/AVP {self.pt}\r\na=ptime:20\r\na=sendrecv\r\n")
            self.expiry.cancel()
            self.accepted = True
            self.response = self.line.reply(self.headers, "200 OK", self.to, body)
            self.retry = self.line.loop.call_later(0.5, self.confirm, 1, 31.5)
            self.deadline = self.line.loop.time()
            self.tick()
        elif kind in ("busy", "ended", "unavailable"):
            self.finish("480 Temporarily Unavailable" if kind == "unavailable" or
                        event.get("reason") == "no_answer" else "486 Busy Here")

    def confirm(self, delay, remaining):
        if remaining <= 0:
            self.acked = True
            if self.closed:
                self.release()
            else:
                self.finish()
            return
        self.line.send(self.response)
        self.retry = self.line.loop.call_later(min(delay, remaining), self.confirm,
                                               min(4, delay * 2), remaining - delay)

    def receive(self, data, peer):
        if (peer != self.peer or len(data) != 172 or data[0] != 128
                or data[1] & 127 != self.pt or self.closed):
            return
        _, _, seq, _, source = struct.unpack_from("!BBHII", data)
        now = self.line.loop.time()
        if self.remote_source is None:
            self.remote_source = source
        if self.remote_source != source:
            return
        self.jitter.put(seq, data[12:])
        if self.jitter.frames and (self.play_at is None or now - self.play_at > 0.1):
            self.play_at = now + 0.06

    def tick(self):
        now = self.line.loop.time()
        if self.jitter.frames and now >= self.play_at:
            self.play_at = now
            packet = self.jitter.pop()
            silence = bytes([213 if self.pt else 255]) * 160
            self.send_sound(self.audio.decode(packet or silence))
        if len(self.outgoing) >= 640:
            header = struct.pack("!BBHII", 128, self.pt, self.sequence, self.timestamp, self.source)
            self.media.sendto(header + self.audio.encode(self.outgoing[:640]))
            del self.outgoing[:640]
            self.sequence = (self.sequence + 1) % 65536
        self.timestamp = (self.timestamp + 160) % 2**32
        self.deadline = max(now + 0.01, self.deadline + 0.02)
        self.clock = self.line.loop.call_at(self.deadline, self.tick)

    def finish(self, status="480 Temporarily Unavailable", remote=False):
        if self.closed:
            return
        self.expiry.cancel()
        self.closed = True
        if self.clock:
            self.clock.cancel()
            self.media.close()
        self.hang_up()
        if self.accepted and not self.acked and not remote:
            return
        self.release(remote, status)

    def release(self, remote=False, status=None):
        line = self.line
        if self.retry:
            self.retry.cancel()
        if not self.accepted:
            self.response = line.reply(self.headers, status, self.to)
        elif not remote:
            line.send((f"BYE {self.target} SIP/2.0\r\nVia: {line.via()}\r\nMax-Forwards: 70\r\n"
                             f"From: {self.to}\r\nTo: {self.headers['from']}\r\nCall-ID: {self.key[0]}\r\n"
                             "CSeq: 1 BYE\r\nContent-Length: 0\r\n\r\n").encode())
        line.remember(("INVITE", self.key, self.headers["to"]), self.response)
        line.call = None
