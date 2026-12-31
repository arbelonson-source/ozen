import asyncio
import hashlib
import json
import re
import socket
import struct
import unittest
from urllib.request import parse_http_list, parse_keqv_list

import numpy as np

from phone_line import Audio, Jitter, PhoneLine


class SoundTests(unittest.TestCase):
    def test_known_samples_and_filter(self):
        for pt, codes, values in [(0, "ff8000", [0, 32124, -32124]),
                                  (8, "d5aa2a", [8, 32256, -32256])]:
            for code, value in zip(bytes.fromhex(codes), values):
                pcm = Audio(pt).decode(bytes([code]) * 160)
                self.assertEqual(len(pcm), 640)
                self.assertAlmostEqual(np.frombuffer(pcm, "<i2")[-1], value, delta=3)
                self.assertEqual(Audio(pt).encode(pcm)[-1], code)

            def level(hz):
                tone = 16000 * np.sin(np.arange(320) * np.pi * hz / 8000)
                packet = Audio(pt).encode(tone.astype("<i2").tobytes())
                self.assertEqual(len(packet), 160)
                return np.std(np.frombuffer(Audio(pt).decode(packet), "<i2")[140:])

            self.assertGreater(level(1000), 10000)
            self.assertLess(level(6000), 60)

    def test_first_packet_can_arrive_second(self):
        jitter = Jitter()
        jitter.put(0, b"second")
        jitter.put(65535, b"first")
        self.assertEqual(jitter.pop(), b"first")
        self.assertEqual(jitter.pop(), b"second")

    def test_reorder_duplicate_wrap_and_loss(self):
        jitter = Jitter()
        for sequence, data in [(65535, b"a"), (1, b"c"), (1, b"d"), (0, b"b"), (3, b"e")]:
            jitter.put(sequence, data)
        self.assertEqual([jitter.pop() for _ in range(5)], [b"a", b"b", b"c", None, b"e"])
        jitter.put(0, b"late")
        self.assertIsNone(jitter.pop())


class FakeCaller:
    def __init__(self, phone):
        self.phone = phone
        self.events = asyncio.Queue()
        self.closed = False

    async def send(self, event):
        await self.events.put(json.loads(event) if isinstance(event, str) else event)

    def __aiter__(self):
        return self

    async def __anext__(self):
        event = await self.events.get()
        if event is None:
            raise StopAsyncIteration
        return event

    def send_sound(self, pcm):
        self.phone.put_nowait(pcm)

    def hang_up(self):
        if not self.closed:
            self.closed = True
            self.events.put_nowait(None)
            self.phone.put_nowait("hang_up")


class ProviderTests(unittest.IsolatedAsyncioTestCase):
    def endpoint(self):
        sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.addCleanup(sock.close)
        sock.bind(("127.0.0.1", 0))
        sock.setblocking(False)
        return sock

    async def asyncSetUp(self):
        self.sip = self.endpoint()
        self.media = self.endpoint()
        self.phone = asyncio.Queue()
        self.links = [object()]
        self.line = PhoneLine(self.sip.getsockname(), "alice", "example.test", "test-only", self)
        await self.line.start()
        self.addAsyncCleanup(self.line.close)

    def sound_from_caller(self, caller, frame):
        caller.send_sound(frame)

    def caller_left(self, caller):
        caller.hang_up()

    def ring(self, name, link):
        self.assertIs(link, self.links[0])
        self.assertEqual(name, "Phone caller")
        self.phone.put_nowait((link, name))
        self.caller = FakeCaller(self.phone)
        return self.caller

    async def receive(self, sock):
        return await asyncio.wait_for(asyncio.get_running_loop().sock_recvfrom(sock, 8192), 3)

    async def expect(self, prefix):
        packet, self.address = await self.receive(self.sip)
        message = packet.decode()
        self.assertTrue(message.startswith(prefix), message.splitlines()[0])
        return message

    def reply(self, request, status, extra):
        headers = "".join(line + "\r\n" for line in request.splitlines()
                          if line.startswith(("Via:", "From:", "To:", "Call-ID:", "CSeq:")))
        self.sip.sendto(f"SIP/2.0 {status}\r\n{headers}{extra}\r\nContent-Length: 0\r\n\r\n".encode(),
                        self.address)

    async def register(self, algorithm="SHA-256", expires=120):
        initial = await self.expect("REGISTER sip:example.test SIP/2.0")
        self.assertNotIn("Authorization:", initial)
        self.reply(initial, "401 Unauthorized", 'WWW-Authenticate: Digest realm="example.test", '
                   f'nonce="sample", algorithm={algorithm}, qop="auth", opaque="abc"')
        request = await self.expect("REGISTER ")
        header = re.search(r"Authorization: Digest (.*)\r", request)[1]
        fields = parse_keqv_list(parse_http_list(header))
        self.assertEqual(fields["opaque"], "abc")
        self.assertEqual(fields["algorithm"], algorithm)
        self.assertEqual(fields["nc"], "00000001")
        self.assertEqual(fields["qop"], "auth")
        self.assertEqual(fields["uri"], "sip:example.test")

        def digest(value):
            return hashlib.new(algorithm.replace("-", "").lower(), value.encode()).hexdigest()

        first = digest("alice:example.test:test-only")
        last = digest("REGISTER:sip:example.test")
        expected = digest(f"{first}:sample:00000001:{fields['cnonce']}:auth:{last}")
        self.assertEqual(fields["response"], expected)
        self.contact = re.search(r"Contact: <([^>]+)>", request)[1]
        self.reply(request, "200 OK", f"Contact: <{self.contact}>;expires={expires}")

    async def test_refresh(self):
        await self.register("MD5", 2)
        self.assertIn("CSeq: 3 REGISTER", await self.expect("REGISTER "))

    def send(self, method, tag="", sender=None, number=1, pt=0, media_ip="127.0.0.1"):
        body = ""
        if method == "INVITE":
            body = (f"v=0\r\no=- 1 1 IN IP4 127.0.0.1\r\ns=-\r\nc=IN IP4 {media_ip}\r\nt=0 0\r\n"
                    f"m=audio {self.media.getsockname()[1]} RTP/AVP {pt} 101\r\n"
                    "a=rtpmap:101 telephone-event/8000\r\na=ptime:20\r\n")
        port = self.sip.getsockname()[1]
        msg = (f"{method} {self.contact} SIP/2.0\r\nVia: SIP/2.0/UDP 127.0.0.1:{port};branch=z9hG4bK{number}\r\n"
               f"From: <sip:bob@example.test>;tag=abc\r\nTo: <sip:alice@example.test>{tag}\r\n"
               f"Call-ID: sample\r\nCSeq: {number} {method}\r\nContact: <sip:bob@127.0.0.1:{port}>\r\n"
               f"Content-Type: application/sdp\r\nContent-Length: {len(body)}\r\n\r\n{body}")
        (sender or self.sip).sendto(msg.encode(), self.address)

    async def incoming(self, pt=0):
        await self.register()
        self.send("INVITE", sender=self.endpoint(), pt=pt)
        with self.assertRaises(asyncio.TimeoutError):
            await asyncio.wait_for(self.phone.get(), 0.1)
        self.send("INVITE", pt=pt)
        await self.expect("SIP/2.0 100")
        self.assertEqual(await asyncio.wait_for(self.phone.get(), 2), (self.links[0], "Phone caller"))
        await self.caller.send('{"type":"ringing"}')
        ringing = await self.expect("SIP/2.0 180")
        self.send("INVITE", pt=pt)
        self.assertEqual(await self.expect("SIP/2.0 180"), ringing)
        with self.assertRaises(asyncio.TimeoutError):
            await asyncio.wait_for(self.receive(self.sip), 0.1)
        return re.search(r"To: .*?(;tag=\w+)", ringing)[1]

    async def connect(self, pt=0):
        tag = await self.incoming(pt)
        await self.caller.send('{"type":"connected"}')
        ok = await self.expect("SIP/2.0 200")
        self.assertIn(tag, ok)
        self.assertIn(f"RTP/AVP {pt}\r\n", ok)
        self.send("ACK", tag)
        return tag, ("127.0.0.1", int(re.search(r"m=audio (\d+)", ok)[1]))

    async def test_audio_and_remote_hangup(self):
        tag, address = await self.connect()
        for source, pt, seq, code in [(self.endpoint(), 0, 1, 0), (self.media, 101, 2, 0),
                                      (self.media, 0, 3, 128), (self.media, 0, 5, 0),
                                      (self.media, 0, 4, 255)]:
            header = struct.pack("!BBHII", 128, pt, seq, seq * 160, 17)
            source.sendto(header + bytes([code]) * 160, address)
        for value in (32124, 0, -32124):
            frame = await asyncio.wait_for(self.phone.get(), 2)
            self.assertEqual(len(frame), 640)
            self.assertAlmostEqual(np.frombuffer(frame, "<i2")[-1], value, delta=3)
        with self.assertRaises(asyncio.TimeoutError):
            await asyncio.wait_for(self.phone.get(), 0.08)
        await self.caller.send(bytes(1280))
        packets = [(await self.receive(self.media))[0] for _ in range(2)]
        self.assertEqual(packets[0][12:], bytes([255]) * 160)
        self.assertEqual((int.from_bytes(packets[1][4:8], "big") -
                          int.from_bytes(packets[0][4:8], "big")) % 2**32, 160)
        self.send("BYE", tag, number=2)
        self.assertIn("CSeq: 2 BYE", await self.expect("SIP/2.0 200"))
        self.assertIn("hang_up", await asyncio.wait_for(self.phone.get(), 2))

    async def test_phone_hangup(self):
        await self.connect(8)
        await self.caller.send(bytes(640))
        packet, _ = await self.receive(self.media)
        self.assertEqual(packet[1] & 127, 8)
        self.assertEqual(packet[12:], bytes([213]) * 160)
        await self.caller.send('{"type":"ended"}')
        bye = await self.expect("BYE sip:bob@127.0.0.1:")
        self.reply(bye, "200 OK", "Allow: BYE")

    async def test_decline_and_retransmission(self):
        await self.incoming()
        await self.caller.send('{"type":"ended","reason":"declined"}')
        declined = await self.expect("SIP/2.0 486")
        self.send("INVITE")
        self.assertEqual(await self.expect("SIP/2.0 486"), declined)

    async def test_cancel(self):
        await self.incoming()
        self.send("CANCEL")
        self.assertIn("CSeq: 1 CANCEL", await self.expect("SIP/2.0 200"))
        await self.expect("SIP/2.0 487")
        self.assertIn("hang_up", await asyncio.wait_for(self.phone.get(), 2))


    async def test_unregistered_line_does_not_ring(self):
        request = await self.expect("REGISTER ")
        self.contact = re.search(r"Contact: <([^>]+)>", request)[1]
        self.send("INVITE")
        with self.assertRaises(asyncio.TimeoutError):
            await asyncio.wait_for(self.phone.get(), 0.15)

    async def test_cannot_redirect_audio(self):
        await self.register()
        self.send("INVITE", media_ip="127.0.0.2")
        await self.expect("SIP/2.0 488")
        self.assertTrue(self.phone.empty())

    async def test_busy_retry_does_not_start_a_new_call(self):
        tag, _ = await self.connect()
        self.send("INVITE", number=4)
        busy = await self.expect("SIP/2.0 486")
        self.send("BYE", tag, number=2)
        await self.expect("SIP/2.0 200")
        self.send("INVITE", number=4)
        self.assertEqual(await self.expect("SIP/2.0 486"), busy)

    async def test_line_can_ring_without_a_web_link(self):
        class Relay:
            links = []

            def offer(relay, source, name):
                self.assertEqual(source, "line")
                self.assertEqual(name, "Phone caller")
                self.caller = FakeCaller(self.phone)
                return self.caller

        self.line.relay = Relay()
        await self.register()
        self.send("INVITE")
        await self.expect("SIP/2.0 100")
        await self.caller.send('{"type":"ringing"}')
        await self.expect("SIP/2.0 180")
        await self.caller.send('{"type":"connected"}')
        ok = await self.expect("SIP/2.0 200")
        self.send("ACK", re.search(r"To: .*?(;tag=\w+)", ok)[1])
        port = int(re.search(r"m=audio (\d+)", ok)[1])
        header = struct.pack("!BBHII", 128, 0, 1, 160, 42)
        self.media.sendto(header + bytes([128]) * 160, ("127.0.0.1", port))
        pcm = await asyncio.wait_for(self.phone.get(), 2)
        self.assertEqual(len(pcm), 640)
        await self.caller.send('{"type":"ended"}')
        await self.expect("BYE ")
        self.assertEqual(await asyncio.wait_for(self.phone.get(), 2), "hang_up")

    async def test_no_active_link(self):
        await self.register()
        self.links.clear()
        self.send("INVITE")
        await self.expect("SIP/2.0 480")
        self.assertTrue(self.phone.empty())

    async def test_unsupported_codec_does_not_ring(self):
        await self.register()
        self.send("INVITE", pt=101)
        await self.expect("SIP/2.0 488")
        self.assertTrue(self.phone.empty())

    async def test_wrong_dialog_cannot_end_call(self):
        tag, _ = await self.connect()
        self.send("BYE", ";tag=different", number=2)
        with self.assertRaises(asyncio.TimeoutError):
            await asyncio.wait_for(self.phone.get(), 0.1)
        self.send("BYE", tag, number=2)
        self.assertIn("hang_up", await asyncio.wait_for(self.phone.get(), 2))

    async def test_hangup_waits_for_ack(self):
        tag = await self.incoming()
        await self.caller.send('{"type":"connected"}')
        await self.expect("SIP/2.0 200")
        await self.caller.send('{"type":"ended"}')
        with self.assertRaises(asyncio.TimeoutError):
            await asyncio.wait_for(self.receive(self.sip), 0.1)
        self.send("ACK", tag)
        await self.expect("BYE ")

    async def test_duplicate_bye_gets_the_same_reply(self):
        tag, _ = await self.connect()
        self.send("BYE", tag, number=2)
        reply = await self.expect("SIP/2.0 200")
        self.send("BYE", tag, number=2)
        self.assertEqual(await self.expect("SIP/2.0 200"), reply)


class SecureProviderTests(unittest.IsolatedAsyncioTestCase):
    async def test_registration_over_verified_tls(self):
        import os
        import ssl
        import subprocess
        import tempfile

        with tempfile.TemporaryDirectory() as folder:
            cert = os.path.join(folder, "cert.pem")
            key = os.path.join(folder, "key.pem")
            subprocess.run(["openssl", "req", "-x509", "-newkey", "ec",
                            "-pkeyopt", "ec_paramgen_curve:prime256v1", "-nodes",
                            "-subj", "/CN=example.test", "-addext", "subjectAltName=DNS:example.test",
                            "-keyout", key, "-out", cert, "-days", "1"],
                           check=True, timeout=10, stderr=subprocess.DEVNULL)
            server = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
            server.load_cert_chain(cert, key)
            client = ssl.create_default_context(cafile=cert)
        sockets = asyncio.Queue()

        def accept(reader, writer):
            sockets.put_nowait((reader, writer))

        provider = await asyncio.start_server(accept, "127.0.0.1", 0, ssl=server)
        async def wait_closed():
            await asyncio.wait_for(provider.wait_closed(), 3)

        self.addAsyncCleanup(wait_closed)
        self.addCleanup(provider.close)
        line = PhoneLine(provider.sockets[0].getsockname(), "alice", "example.test",
                         "test-only", None, tls=client)
        await asyncio.wait_for(line.start(), 3)
        self.addAsyncCleanup(line.close)
        reader, writer = await asyncio.wait_for(sockets.get(), 2)
        self.addCleanup(writer.close)
        request = await asyncio.wait_for(reader.readuntil(b"\r\n\r\n"), 2)
        self.assertTrue(request.startswith(b"REGISTER sip:example.test SIP/2.0"))
        self.assertIn(b"Via: SIP/2.0/TLS ", request)
        self.assertIn(b";transport=tls>", request)
        headers = [h for h in request.split(b"\r\n")
                   if h.startswith((b"Via:", b"From:", b"To:", b"Call-ID:", b"CSeq:"))]
        writer.write(b"SIP/2.0 401 Unauthorized\r\n" + b"\r\n".join(headers))
        await writer.drain()
        writer.write(b'\r\nWWW-Authenticate: Digest realm="example.test", nonce="n", '
                     b'algorithm=SHA-256, qop="auth"\r\nContent-Length: 0\r\n\r\n')
        reply = await asyncio.wait_for(reader.readuntil(b"\r\n\r\n"), 2)
        self.assertIn(b"Authorization: Digest ", reply)
        self.assertNotIn(b"test-only", reply)
