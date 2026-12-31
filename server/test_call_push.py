import asyncio
import base64
import json
import os
import ssl
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch

import call_push
import lan_tls
from line_check import LineCheck
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec, utils
from h2.config import H2Configuration
from h2.connection import H2Connection
from h2.events import RequestReceived, DataReceived, StreamEnded, PingReceived


class PushService:
    async def start_push(self, folder):
        self.push_folder = folder
        self.key = ec.generate_private_key(ec.SECP256R1())
        self.private("test.p8", self.key.private_bytes(
            serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8, serialization.NoEncryption()))
        self.private("push.json", json.dumps(dict(key_file="test.p8", key_id="TESTKEY123",
                                                  team_id="TESTTEAM12", bundle_id="test.ozen")).encode())
        self.hosts, self.posts, self.answers = [], [], []
        self.pings = 0
        ctx = lan_tls.server_context(str(folder))
        ctx.set_alpn_protocols(["h2"])
        server = await asyncio.start_server(self.serve, "127.0.0.1", 0, ssl=ctx)
        self.addCleanup(server.close)
        connect = asyncio.open_connection

        async def local(host, port, *, ssl, **options):
            if host == "127.0.0.1":
                return await connect(host, port, ssl=ssl, **options)
            self.hosts.append(host)
            self.assertEqual(port, 443)
            self.assertTrue(ssl.check_hostname)
            ssl.check_hostname = False
            ssl.load_verify_locations(str(folder / lan_tls.CERTIFICATE_FILE))
            return await connect("127.0.0.1", server.sockets[0].getsockname()[1], ssl=ssl)

        self.enterContext(patch.object(asyncio, "open_connection", local))

    def private(self, name, content):
        path = self.push_folder / name
        path.write_bytes(content)
        path.chmod(0o600)

    async def serve(self, reader, writer):
        h = H2Connection(config=H2Configuration(client_side=False, header_encoding="utf-8"))
        h.initiate_connection()
        try:
            while data := await asyncio.wait_for(reader.read(16384), 5):
                for event in h.receive_data(data):
                    if isinstance(event, PingReceived):
                        self.pings += 1
                    if isinstance(event, RequestReceived):
                        headers, body = dict(event.headers), bytearray()
                    if isinstance(event, DataReceived):
                        body.extend(event.data)
                    if isinstance(event, StreamEnded):
                        self.posts.append((headers, json.loads(body)))
                        status, reason = self.answers.pop(0) if self.answers else (200, "")
                        if status == 0:
                            return
                        if status == -1:
                            await asyncio.wait_for(reader.read(), 6)
                            return
                        h.send_headers(event.stream_id, [(":status", str(status))], end_stream=not reason)
                        if reason:
                            h.send_data(event.stream_id, json.dumps({"reason": reason}).encode(), end_stream=True)
                writer.write(h.data_to_send())
                await writer.drain()
        finally:
            writer.close()


class PushTest(PushService, unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.folder = Path(tmp.name)
        await self.start_push(self.folder)
        self.enterContext(patch.dict(os.environ, SSL_CERT_FILE=str(self.folder / lan_tls.CERTIFICATE_FILE)))
        self.now = 1700000000
        self.push = call_push.CallPush(self.folder, clock=lambda: self.now)
        self.addCleanup(self.push.close)
        self.frame = dict(type="device", push="ab" * 32, sandbox=True)
        devices = {self.frame["push"]: True}
        self.calls = SimpleNamespace(devices=devices, wake=None, forget_device=devices.pop)
        self.push.attach(self.calls)

    async def wake(self, call_id, number):
        phones = [{"push": token, "sandbox": sandbox} for token, sandbox in self.calls.devices.items()]
        return await self.calls.wake(call_id, number, phones)

    async def test_wake(self):
        self.assertIsNone(await self.wake("invite", "+123"))
        headers, payload = self.posts[0]
        self.assertEqual(payload, {"call": "invite", "from": "+123"})
        for name, value in {":method": "POST", ":path": "/3/device/" + self.frame["push"],
                            ":authority": "api.sandbox.push.apple.com", "apns-push-type": "voip",
                            "apns-topic": "test.ozen.voip", "apns-priority": "10",
                            "apns-expiration": "0"}.items():
            self.assertEqual(headers[name], value)
        auth = headers["authorization"]
        self.assertTrue(auth.startswith("bearer "))
        header, claims, signature = auth[7:].split(".")

        def decode(part):
            return base64.urlsafe_b64decode(part + "===")

        self.assertEqual(json.loads(decode(header)), {"alg": "ES256", "kid": "TESTKEY123"})
        self.assertEqual(json.loads(decode(claims)), {"iss": "TESTTEAM12", "iat": self.now})
        sig = decode(signature)
        self.assertEqual(len(sig), 64)
        der = utils.encode_dss_signature(int.from_bytes(sig[:32], "big"), int.from_bytes(sig[32:], "big"))
        self.key.public_key().verify(der, f"{header}.{claims}".encode(), ec.ECDSA(hashes.SHA256()))
        self.now += 600
        await self.wake("next", "")
        self.assertEqual(auth, self.posts[-1][0]["authorization"])
        self.now += 2900
        await self.wake("later", "")
        self.assertNotEqual(auth, self.posts[-1][0]["authorization"])
        self.assertEqual(self.hosts, ["api.sandbox.push.apple.com"])

    async def test_devices(self):
        self.calls.devices["cd" * 32] = False
        self.answers = [(410, "Unregistered")]
        self.assertIn("again", await self.wake("first", ""))
        self.assertEqual(self.hosts, ["api.sandbox.push.apple.com", "api.push.apple.com"])
        restored = call_push.CallPush(self.folder)
        self.addCleanup(restored.close)
        self.assertEqual(self.calls.devices, {"cd" * 32: False})
        restored.attach(self.calls)
        await self.wake("second", "")
        self.assertEqual(len(self.posts), 3)
        self.assertEqual(self.hosts[-1], "api.push.apple.com")
        self.calls.devices.clear()
        with self.assertRaisesRegex(RuntimeError, "phone"):
            await self.wake("third", "")
        self.assertEqual(list(self.folder.glob("*.json")), [self.folder / "push.json"])
        self.assertEqual(len(self.posts), 3)
        for path in self.folder.glob("*.json"):
            self.assertEqual(path.stat().st_mode & 0o077, 0)
            self.assertNotIn(self.frame["push"], path.read_text())

    async def test_disconnect(self):
        self.answers = [(0, "")]
        self.assertIsNone(await self.wake("first", ""))
        self.assertEqual(len(self.posts), 2)
        self.answers = [(0, ""), (0, "")]
        with self.assertRaisesRegex(RuntimeError, "cannot reach"):
            await self.wake("second", "")
        self.assertEqual(len(self.posts), 4)

    async def test_timeout(self):
        self.answers = [(-1, "")]
        with patch.object(call_push, "TIMEOUT", 0.25):
            with self.assertRaisesRegex(RuntimeError, "cannot reach"):
                await asyncio.wait_for(self.wake("first", ""), 1)
        self.assertEqual(len(self.hosts), 1)
        self.assertEqual(len(self.posts), 1)

    async def test_health(self):
        line = SimpleNamespace(valid_until=0, sip=SimpleNamespace(is_closing=lambda: False))
        check = LineCheck(line, self.push)
        await check.check()
        self.assertFalse(check.status["line"])
        self.assertTrue(check.status["push"])
        self.assertEqual(self.pings, 1)
        self.assertFalse(self.posts)
        line.valid_until = asyncio.get_running_loop().time() + 60
        for reason, hint in [("InvalidProviderToken", "team"), ("ExpiredProviderToken", "clock"),
                             ("DeviceTokenNotForTopic", "app"), ("UnknownPrivateData", "Apple")]:
            self.answers = [(403, reason)]
            with self.assertRaises(RuntimeError) as caught:
                await self.wake("id", "")
            message = str(caught.exception)
            self.assertIn(hint, message)
            self.assertNotIn(reason, message)
            await check.check()
            self.assertTrue(check.status["line"])
            self.assertFalse(check.status["push"])
        self.assertEqual(len(self.posts), 4)
        await self.wake("id", "")
        await check.check()
        self.assertTrue(check.status["push"])

    async def test_private_or_off(self):
        for file in ("test.p8", "push.json"):
            path = self.folder / file
            path.chmod(0o644)
            self.assertIn("private", await call_push.CallPush(self.folder).check())
            path.chmod(0o600)
        (self.folder / "push.json").unlink()
        with self.assertRaisesRegex(RuntimeError, "off"):
            await call_push.CallPush(self.folder).wake("id", "", [self.frame])
        self.assertFalse(self.hosts)

    async def test_invalid_updates_do_not_remove_a_phone(self):
        for frame in ({"type": "device"}, dict(self.frame, sandbox="false"),
                      dict(self.frame, push="../bad"), dict(self.frame, push=False)):
            with self.assertRaisesRegex(RuntimeError, "phone"):
                await self.calls.wake("bad", "", [frame])
        self.assertFalse(self.posts)
        self.assertIsNone(await self.wake("same", ""))
        self.assertEqual(self.posts[0][0][":path"], "/3/device/" + self.frame["push"])

    async def test_replacement_during_delivery(self):
        request = self.push.request

        async def replace(*args):
            result = await request(*args)
            self.calls.devices.clear()
            self.calls.devices["cd" * 32] = True
            return result

        self.answers = [(410, "Unregistered")]
        with patch.object(self.push, "request", replace):
            with self.assertRaisesRegex(RuntimeError, "phone"):
                await self.wake("old", "")
        self.assertIsNone(await self.wake("new", ""))
        self.assertEqual(self.posts[-1][0][":path"], "/3/device/" + "cd" * 32)

    async def test_same_device_only_rings_once(self):
        await self.calls.wake("once", "", [self.frame, self.frame])
        self.assertEqual(len(self.posts), 1)

    async def test_status_repeats_without_ringing(self):
        check = LineCheck(None, self.push)
        waits = []

        async def tick(seconds):
            waits.append(seconds)
            if len(waits) == 2:
                raise asyncio.CancelledError

        with patch.object(asyncio, "sleep", tick):
            with self.assertRaises(asyncio.CancelledError):
                await asyncio.wait_for(check.run(), 2)
        self.assertEqual(waits, [180, 180])
        self.assertEqual(self.pings, 2)
        self.assertFalse(self.posts)

    async def test_hub_wake_and_forget(self):
        devices = {"ab" * 32: True, "cd" * 32: False}
        calls = SimpleNamespace(devices=devices, wake=None, forget_device=devices.pop)
        self.push.attach(calls)

        def phones():
            return [{"push": token, "sandbox": sandbox} for token, sandbox in devices.items()]

        self.answers = [(410, "Unregistered"), (200, "")]
        await calls.wake("id", "", phones())
        self.assertEqual(devices, {"cd" * 32: False})
        self.assertEqual(len(self.posts), 2)
        self.answers = [(403, "InvalidProviderToken")]
        with self.assertRaisesRegex(RuntimeError, "key"):
            await calls.wake("id", "", phones())
        self.assertIn("team", await self.push.check())
        devices.clear()
        self.assertIn("phone", await self.push.check())
        self.push.close()
        self.assertIsNone(calls.wake)

    async def test_silent_reused_connection(self):
        calls = self.calls
        self.answers = [(200, ""), (-1, ""), (200, "")]
        await calls.wake("first", "", [self.frame])
        await asyncio.wait_for(calls.wake("second", "", [self.frame]), 4)
        self.assertEqual(len(self.hosts), 2)
        self.assertEqual([body["call"] for _, body in self.posts], ["first", "second", "second"])
