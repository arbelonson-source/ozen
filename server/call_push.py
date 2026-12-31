"""One CallPush per home server. Call attach(calls) at startup and close() at shutdown."""

import asyncio
import base64
import json
import logging
import os
from pathlib import Path
import re
import secrets
import ssl
import stat
import time

from cryptography.exceptions import UnsupportedAlgorithm
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec, utils
from h2.connection import H2Connection
from h2.events import (ConnectionTerminated, DataReceived, PingAckReceived,
                       ResponseReceived, StreamEnded, StreamReset)
from h2.exceptions import H2Error
from hpack import NeverIndexedHeaderTuple

import link_status

TIMEOUT = 3
OFF = "Waking the iPhone is off. Set up Apple push on the home computer."
PRIVATE = "Keep the call settings, Apple key and phone list private to the home computer user."
NO_PHONE = "The phone needs to reconnect. Open Ozen on the iPhone and pair it again."
UNREACHABLE = "The home computer cannot reach Apple. Check its internet connection."
KEY = "Check the Apple push key, its Key ID and the developer team ID."
APP = "Check that the app’s bundle ID matches Ozen and Push Notifications is on."
CLOCK = "Check the home computer’s clock and turn on automatic time."
HOST = {True: "api.sandbox.push.apple.com", False: "api.push.apple.com"}

# hpack's debug messages include both the device path and authorization header.
for logger in ("hpack.hpack", "hpack.table"):
    logging.getLogger(logger).setLevel(logging.WARNING)


def refusal(status, reason):
    # Apple, Handling notification responses from APNs. Never echo the response body.
    if status == 410:
        return NO_PHONE
    if reason in ("ExpiredProviderToken", "TooManyProviderTokenUpdates"):
        return CLOCK
    if reason in ("BadTopic", "TopicDisallowed", "DeviceTokenNotForTopic", "MissingTopic"):
        return APP
    if reason == "BadDeviceToken":
        return "Check that the iPhone build and Apple push environment match. " + NO_PHONE
    if status == 403:
        return KEY + " " + CLOCK
    if status == 429 or status >= 500:
        return "Apple is busy. Try another call later."
    return "Apple refused the call alert. Check the Ozen build and Apple push settings."


def private(path, directory=False):
    root = Path(__file__).resolve().parents[1]
    if (root / ".git").exists() and root in path.resolve().parents:
        raise PermissionError
    info = path.lstat()
    expected = stat.S_ISDIR if directory else stat.S_ISREG
    if (not expected(info.st_mode) or not hasattr(os, "getuid")
            or info.st_uid != os.getuid() or info.st_mode & 0o077):
        raise PermissionError
    if not directory:
        return path.read_bytes()


def encoded(value):
    return base64.urlsafe_b64encode(value).rstrip(b"=")


def part(**fields):
    return encoded(json.dumps(fields, separators=(",", ":")).encode())


def valid(token, sandbox):
    return (isinstance(sandbox, bool) and isinstance(token, str)
            and re.fullmatch(r"(?:[a-fA-F0-9]{2}){1,256}", token))


class CallPush:
    def __init__(self, folder=None, clock=time.time):
        self.folder = Path(folder) if folder is not None else Path.home() / ".ozen-calls"
        self.clock = clock
        self.writer = self.jwt = self.calls = None
        self.lock = asyncio.Lock()
        self.devices = {}
        self.failures = {}
        self.problem = OFF
        self.path = self.folder / "devices.json"
        try:
            private(self.folder, directory=True)
            config = json.loads(private(self.folder / "push.json"))
            self.problem = KEY
            self.key_id, self.team = config["key_id"], config["team_id"]
            if not all(re.fullmatch("[A-Z0-9]{10}", s) for s in (self.key_id, self.team)):
                return
            key_path = self.folder / config["key_file"]
            self.key = serialization.load_pem_private_key(private(key_path), password=None)
            if not isinstance(self.key, ec.EllipticCurvePrivateKey) or not isinstance(self.key.curve, ec.SECP256R1):
                return
            self.problem = APP
            if not re.fullmatch(r"[a-zA-Z0-9-]+(?:[.][a-zA-Z0-9-]+)+", config["bundle_id"]):
                return
            self.topic = config["bundle_id"] + ".voip"
            self.problem = PRIVATE
            if self.path.exists():
                devices = json.loads(private(self.path))
                if not isinstance(devices, dict) or not all(
                        isinstance(pair, list) and len(pair) == 2 and valid(*pair) for pair in devices.values()):
                    return
                self.devices = devices
            self.problem = None
        except PermissionError:
            self.problem = PRIVATE
        except (OSError, KeyError, TypeError, ValueError, UnsupportedAlgorithm):
            return

    def device(self, phone, frame):
        """phone is a stable paired installation ID, never a display name or a socket address."""
        if self.problem:
            return self.problem
        if not phone or not isinstance(phone, str) or frame.get("type") != "device" or "push" not in frame:
            return
        token, sandbox = frame["push"], frame.get("sandbox")
        if token is not None and not valid(token, sandbox):
            return
        updated = self.devices.copy()
        if token is None:
            updated.pop(phone, None)
        else:
            pair = [token.lower(), sandbox]
            updated = {name: old for name, old in updated.items() if old != pair}
            updated[phone] = pair
        if updated == self.devices:
            return
        try:
            link_status.atomic_write(self.path, json.dumps(updated))
        except OSError:
            self.problem = PRIVATE
            return PRIVATE
        for removed in self.devices.keys() - updated.keys():
            self.failures.pop(removed, None)
        self.devices = updated
        self.failures.pop(phone, None)

    def authorization(self):
        # Apple, Establishing a token-based connection to APNs: reuse for 20–60 minutes.
        now = int(self.clock())
        if self.jwt is None or not 0 <= now - self.issued < 3000:
            data = part(alg="ES256", kid=self.key_id) + b"." + part(iss=self.team, iat=now)
            sig = self.key.sign(data, ec.ECDSA(hashes.SHA256()))
            raw = b"".join(n.to_bytes(32, "big") for n in utils.decode_dss_signature(sig))
            self.jwt = b"bearer " + data + b"." + encoded(raw)
            self.issued = now
        return self.jwt

    def attach(self, calls):
        """Calls owns registration and call-devices.json. Never copy its tokens to a second file."""
        self.close()
        self.calls = calls
        if not self.problem:
            calls.wake = self.wake

    def close(self):
        if self.calls is not None and self.calls.wake == self.wake:
            self.calls.wake = None
        self.calls = None
        self.disconnect()

    def disconnect(self):
        if self.writer:
            self.writer.close()
            self.writer = None

    async def exchange(self, host, token, payload):
        # Apple, Establishing a connection to Apple Push Notification service (APNs).
        if not self.writer or self.host != host or self.writer.is_closing():
            self.disconnect()
            context = ssl.create_default_context()
            context.set_alpn_protocols(["h2"])
            self.reader, self.writer = await asyncio.open_connection(host, 443, ssl=context)
            if self.writer.get_extra_info("ssl_object").selected_alpn_protocol() != "h2":
                raise ConnectionError
            self.host = host
            self.h2 = H2Connection()
            self.h2.initiate_connection()
        h = self.h2
        ping = secrets.token_bytes(8)
        if token is None:
            h.ping(ping)
        else:
            # Apple, Sending notification requests to APNs. Never queue a late ring.
            stream = h.get_next_available_stream_id()
            h.send_headers(stream, [
                (":method", "POST"), (":scheme", "https"), (":authority", host),
                NeverIndexedHeaderTuple(":path", "/3/device/" + token),
                NeverIndexedHeaderTuple("authorization", self.authorization()),
                ("apns-push-type", "voip"), ("apns-topic", self.topic),
                ("apns-priority", "10"), ("apns-expiration", "0"),
                ("content-type", "application/json")])
            h.send_data(stream, payload, end_stream=True)
        body = bytearray()
        status = 0
        while True:
            self.writer.write(h.data_to_send())
            await self.writer.drain()
            data = await self.reader.read(16384)
            if not data:
                raise ConnectionError
            for event in h.receive_data(data):
                if isinstance(event, (ConnectionTerminated, StreamReset)):
                    raise ConnectionError
                if isinstance(event, PingAckReceived) and event.ping_data == ping:
                    return 200, None
                if isinstance(event, ResponseReceived):
                    status = int(dict(event.headers)[b":status"])
                if isinstance(event, DataReceived):
                    h.acknowledge_received_data(event.flow_controlled_length, event.stream_id)
                    body.extend(event.data)
                if isinstance(event, StreamEnded):
                    try:
                        reason = json.loads(body).get("reason") if body else None
                    except (ValueError, AttributeError):
                        reason = None
                    return status, reason

    async def request(self, sandbox, token=None, payload=None):
        async with self.lock:
            for attempt in range(2):
                try:
                    status, reason = await asyncio.wait_for(self.exchange(HOST[sandbox], token, payload), TIMEOUT)
                    return status, None if status == 200 else refusal(status, reason)
                except asyncio.CancelledError:
                    self.disconnect()
                    raise
                except (asyncio.TimeoutError, OSError, H2Error, ValueError) as error:
                    self.disconnect()
                    if attempt or not isinstance(error, (ConnectionError, H2Error)):
                        return 0, UNREACHABLE

    def current(self):
        if self.calls is not None:
            return {token: [token, sandbox] for token, sandbox in self.calls.devices.items()}
        return self.devices

    async def wake(self, call_id, number="", devices=None):
        """The hub ends ringing early only if every delivery fails."""
        pending = self.current() if devices is None else {
            entry["push"]: [entry["push"], entry["sandbox"]] for entry in devices
            if valid(entry.get("push"), entry.get("sandbox"))}
        body = json.dumps({"call": call_id, "from": number or ""}).encode()
        problem = self.problem
        delivered = False
        for phone, pair in pending.items():
            if self.problem or self.current().get(phone) != pair:
                continue
            token, sandbox = pair
            status, message = await self.request(sandbox, token, body)
            if self.current().get(phone) != pair:
                continue
            if status == 410:
                self.failures.pop(phone, None)
                if self.calls is not None:
                    self.calls.forget_device(token)
                else:
                    self.device(phone, {"type": "device", "push": None})
            elif status and message:
                self.failures[phone] = message
            elif not message:
                delivered = True
                self.failures.pop(phone, None)
            problem = problem or message
        if not delivered:
            problem = self.problem or problem or NO_PHONE
            if devices is not None:
                raise RuntimeError(problem)
        return problem

    async def check(self):
        current = self.current()
        for removed in self.failures.keys() - current.keys():
            self.failures.pop(removed)
        if self.problem or not current:
            return self.problem or NO_PHONE
        for sandbox in {pair[1] for pair in current.values()}:
            _, problem = await self.request(sandbox)
            if problem:
                return problem
        # A PING proves reachability only. Don't clear a refusal until a real push succeeds.
        return next(iter(self.failures.values()), None)
