"""Calls: someone calls from a private page in a browser, or on an ordinary
phone line, and a phone with Ozen gets the call as if it were a microphone.

This file only carries the call. It has no speech model, needs no graphics
card, records nothing and is kept apart from captions: if anything here
fails, calls stop and captions go on.

A phone says hello with "purpose": "calls" at the usual address, with the
pairing code (`Calls.phone`). A caller from a browser comes to /call/<key>,
a page, and its web socket is /call/<key>/talk (`Calls.browser`). Everything
runs on the server's event loop, and what changes a call never waits in
between, so two phones that answer at once can't both win.

Being a caller
--------------
The browser's socket and phone_line.py both do it this way:

    caller = calls.offer("line", number="+97231234567")   # starts ringing
    async for event in caller:                 # ends when the call is over
        if isinstance(event, bytes):
            ...                                # the person's voice
        elif event["type"] == "connected":
            ...                                # answered: only now pick up
        elif event["type"] == "ended":
            ...                                # event["reason"]
    caller.send_sound(pcm)
    caller.hang_up()

Sound is 16-bit little-endian PCM, 16 kHz, mono, both ways, in frames of 20
to 200 ms. `send_sound` never waits; it returns False for sound that was
dropped: outside a connected call, faster than people talk, not whole
samples, or over MAX_FRAME bytes. Read the events all the time: sound that
isn't read is dropped after a second. `hang_up` is right at any moment, also
twice, and also when the program that calls is shutting down. All of it
belongs on the event loop; from another thread use
loop.call_soon_threadsafe(caller.send_sound, pcm).

The events, in order:
    {"type": "ringing"}
    {"type": "connected", "name": "<the phone's name>"}
    {"type": "say", "text": ...}        typed by the person, for the caller
    {"type": "heard", "text": ...}      what the phone understood so far
    {"type": "ending", "seconds": 60}   the longest a call may last is near
and one of these last:
    {"type": "ended", "reason": "declined" | "no_answer" | "hung_up" |
                                "caller_left" | "line_lost"}
    {"type": "busy"}                    another call is going on
    {"type": "unavailable"}             no phone is connected or can be woken
A browser gets "no_answer" for "declined". An ordinary call takes the place
of a browser's that only rings; only links go quiet after unanswered calls.

Waking a phone
--------------
call_push.py sets `calls.wake`, an async function, called as a call starts
to ring:
    async def wake(call_id, number, devices): ...
`number` may be empty; `devices` is [{"push": "<token>", "sandbox": bool}],
every phone that sent one, also those that look connected, because a phone
that just fell asleep still does. It is cancelled when the ringing stops, so
it may try again until then. If no phone can be reached it should raise, and
callers don't wait for nothing. calls.forget_device(token) drops a token the
push service no longer knows.
"""
import asyncio
import collections
import contextlib
import hmac
import json
import logging
import os
import re
import secrets
import socket
import time
import traceback
import unicodedata
import urllib.parse

import websockets
from websockets.exceptions import ConnectionClosed

import link_status

log = logging.getLogger("ozen")

PROTOCOL = 1
SOURCES = ("link", "line")

BYTES_PER_SECOND = 32_000
MAX_FRAME = 32_000
# A frame counts as at least 10 ms, so a flood of tiny ones is a flood too.
LEAST_FRAME = BYTES_PER_SECOND // 100
MOST_AHEAD_SECONDS = 2.0
MOST_SOUND_WAITING = BYTES_PER_SECOND
MOST_TEXT_WAITING = 64 * 1024

RING_SECONDS = 45
ANSWER_RETRY_SECONDS = 10
LONGEST_CALL_SECONDS = 4 * 3600
WARN_BEFORE_SECONDS = 60
HELLO_SECONDS = 10
# A connection that has gone dead takes nothing, and the library's own ping
# then waits behind what is stuck: the line stayed busy for five minutes.
SEND_SECONDS = 10
ALIVE_SECONDS = 5
ALIVE = {"type": "alive"}
MAX_NAME = 40
MAX_TEXT = 500
MAX_JSON = 4096
MAX_PARTS = 64

MAX_PHONES = 16
MAX_CALLER_SOCKETS = 8
PAGES_PER_SECOND = 5
PAGES_AT_ONCE = 20
WRONG_KEY_DELAY = 1.0
# The library gives a request 10 s from start to end, so a longer queue
# would only hold sockets it then cuts.
MAX_QUEUED_WRONG_KEYS = 8
# A caller that sends more than a call needs is read this slowly, so a flood
# waits in its own connection instead of taking the time captions need.
FLOOD_PAUSE = 0.005
GOODBYE_WAIT = 1

UNANSWERED_LIMIT = 3
UNANSWERED_WITHIN = 600
QUIET_SECONDS = (600, 1200, 2400, 3600)
# For whoever leaves a little more time between calls.
MANY_UNANSWERED = 6
MANY_WITHIN = MANY_QUIET_SECONDS = 3 * 3600

# A woken phone that connects this long after its call ended is told so.
RECENTLY_ENDED_SECONDS = 60
# After a decline, how long a phone that connects has to say which it is
# before it rings: it may be the one that declined.
WHO_IS_IT_SECONDS = 1

LINKS_FILE = "call-links.json"
DEVICES_FILE = "call-devices.json"
PAGE_FILE = "call-page.html"
KEY = re.compile(r"[A-Za-z0-9_-]{22}")
PUSH_TOKEN = re.compile(r"[A-Za-z0-9_:-]{16,512}")
NUMBER = re.compile(r"\+?[0-9]{2,20}")
# How the library shows a frame when everything is logged: with its text,
# which is people's words or part of a key.
LOGGED_FRAME = re.compile(r"^([<>] (?:TEXT|CONT|BINARY)\b).*", re.DOTALL)
CALL_PATH = re.compile(r"/call/[^\s\"'<>]*")
HOST = re.compile(r"[A-Za-z0-9.-]+(:\d{1,5})?|\[[0-9A-Fa-f:.]+\](:\d{1,5})?")
# Joiners are part of spelling in some languages and of some emoji.
JOINERS = "\u200c\u200d"
BLANK_LETTERS = "\u115f\u1160\u2800\u3164\uffa0"


class KeepKeysOut(logging.Filter):
    """A call's link is its only lock, and the web socket library writes
    request lines and errors to the same log as everything else."""

    def __init__(self):
        super().__init__()
        self.keys = set()

    def without_keys(self, text):
        text = CALL_PATH.sub("/call/...", LOGGED_FRAME.sub(r"\1 ...", text))
        for key in self.keys:
            text = text.replace(key, "...")
        return text

    def filter(self, record):
        try:
            text = record.getMessage()
            cleaned = self.without_keys(text)
            if cleaned != text:
                record.msg, record.args = cleaned, ()
            if record.exc_info:
                trace = record.exc_text or "".join(traceback.format_exception(*record.exc_info)).rstrip("\n")
                cleaned = self.without_keys(trace)
                if cleaned != trace:
                    record.exc_info, record.exc_text = None, cleaned
        except Exception:
            record.msg, record.args, record.exc_info, record.exc_text = "(a log line that can't be shown)", (), None, None
        return True


keep_keys_out = KeepKeysOut()


def plain(text, most):
    """One line of text with nothing in it that could hide, reorder or
    break other text: strangers type this and a phone shows it."""
    if not isinstance(text, str):
        return ""
    kept = []
    for c in text[:most * 8]:
        if c.isspace() or c in BLANK_LETTERS:
            kept.append(" ")
        elif c in JOINERS or unicodedata.category(c) not in ("Cc", "Cf", "Cs", "Co", "Zl", "Zp"):
            kept.append(c)
    line = " ".join("".join(kept).split())[:most].strip()
    return line if any(unicodedata.category(c)[0] in "LNPS" for c in line) else ""


def phone_number(text):
    """Digits with a plus or not, or nothing: what a phone company says about
    a caller is not to be trusted with more."""
    digits = re.sub(r"[\s().-]", "", text) if isinstance(text, str) and len(text) < 100 else ""
    return digits if NUMBER.fullmatch(digits) else ""


def parsed(message, most=MAX_JSON):
    if not isinstance(message, str) or len(message) > most:
        return {}
    try:
        frame = json.loads(message)
    except (ValueError, RecursionError):
        return {}
    return frame if isinstance(frame, dict) else {}


def cost(frame):
    return max(len(frame), LEAST_FRAME)


class Pace:
    """Lets sound through as fast as people talk, with a little to spare for
    a connection that stalled and caught up."""

    def __init__(self):
        self.until = 0.0

    def allows(self, frame, now):
        until = max(self.until, now) + cost(frame) / BYTES_PER_SECOND
        if until - now > MOST_AHEAD_SECONDS:
            return False
        self.until = until
        return True


class Outbox:
    """What waits to go to one phone or caller. Old sound is dropped, text
    isn't: a reader too slow even for text is let go (`full`). The last event
    always arrives, also then."""

    def __init__(self):
        self.items = collections.deque()
        self.sound_waiting = 0
        self.text_waiting = 0
        self.closed = False
        self.full = False
        self.ready = asyncio.Event()

    def put_text(self, frame):
        if self.closed or self.full:
            return
        text = json.dumps(frame)
        self.text_waiting += len(text)
        self.items.append((frame, len(text)))
        self.ready.set()
        if self.text_waiting > MOST_TEXT_WAITING:
            self.full = True
            self.items.clear()
            self.sound_waiting = self.text_waiting = 0

    def put_newest(self, frame):
        """For what each one makes the one before it pointless."""
        for i, (item, size) in enumerate(self.items):
            if isinstance(item, dict) and item["type"] == frame["type"]:
                self.text_waiting -= size
                del self.items[i]
                break
        self.put_text(frame)

    def put_sound(self, frame):
        if self.closed or self.full:
            return
        self.items.append((frame, cost(frame)))
        self.sound_waiting += cost(frame)
        while self.sound_waiting > MOST_SOUND_WAITING:
            oldest = next(i for i, (item, _) in enumerate(self.items) if isinstance(item, bytes))
            self.sound_waiting -= self.items[oldest][1]
            del self.items[oldest]
        self.ready.set()

    def close(self):
        self.closed = True
        self.ready.set()

    def __aiter__(self):
        return self

    async def __anext__(self):
        while not self.items:
            if self.closed:
                raise StopAsyncIteration
            self.ready.clear()
            await self.ready.wait()
        item, size = self.items.popleft()
        if isinstance(item, bytes):
            self.sound_waiting -= size
        else:
            self.text_waiting -= size
        return item


class Caller(Outbox):
    """Whoever is calling. The top of this file says how to use one."""

    def __init__(self, calls, source, name="", number="", link=None):
        super().__init__()
        self.calls, self.source, self.name, self.number, self.link = calls, source, name, number, link
        self.pace = Pace()

    def send_sound(self, frame):
        return self.calls.sound_from_caller(self, frame)

    def hang_up(self):
        self.calls.caller_left(self)

    def finish(self, frame):
        if not self.closed:
            self.items.append((frame, 0))
            self.close()


class Phone(Outbox):
    def __init__(self, name):
        super().__init__()
        self.name = name
        self.device = None
        self.pace = Pace()
        self.told_over = collections.deque(maxlen=20)

    def tell_over(self, frame):
        self.told_over.append(frame["id"])
        self.put_text(frame)


class Call:
    def __init__(self, caller):
        self.id = secrets.token_urlsafe(9)
        self.caller = caller
        self.ringing = []
        # Connected after someone declined, and may be the same phone.
        self.held = []
        self.declined_by = []
        # By push token: those that were woken, and of them those that may
        # still ring.
        self.sent_to = frozenset()
        self.woken = set()
        self.phone = None
        self.began = None
        self.heard_phone = False
        self.ended = None
        self.reason = None
        self.timers = {}

    def later(self, name, seconds, act, *args):
        self.timers[name] = asyncio.get_running_loop().call_later(max(0, seconds), act, *args)

    def stop_timers(self):
        for timer in self.timers.values():
            timer.cancel()
        self.timers.clear()

    def frame(self, state, **more):
        return {"type": "call", "id": self.id, "state": state, "source": self.caller.source, **more}

    def with_caller(self, state):
        caller = self.caller
        return self.frame(state, name=caller.name, **({"from": caller.number} if caller.source == "line" else {}))


class Link:
    """One private address. After three calls in ten minutes that nobody
    took it goes quiet, longer each time, and after six in three hours for
    three hours, so a link that got around can't ring all night."""

    def __init__(self, key):
        self.key = key
        self.unanswered_at = collections.deque(maxlen=MANY_UNANSWERED)
        self.times_quiet = 0
        self.quiet_until = None

    @property
    def path(self):
        return "/call/" + self.key

    def is_quiet(self, now):
        return self.quiet_until is not None and now < self.quiet_until

    def unanswered(self, now):
        def within(seconds):
            return sum(now - at < seconds for at in self.unanswered_at)

        self.unanswered_at.append(now)
        if within(UNANSWERED_WITHIN) >= UNANSWERED_LIMIT:
            self.quiet_until = now + QUIET_SECONDS[min(self.times_quiet, len(QUIET_SECONDS) - 1)]
            self.times_quiet += 1
        if within(MANY_WITHIN) >= MANY_UNANSWERED:
            self.quiet_until = now + MANY_QUIET_SECONDS

    def answered(self):
        self.unanswered_at.clear()
        self.times_quiet = 0
        self.quiet_until = None


class SlowLane:
    """Wrong keys are answered one a second, apart from wrong pairing codes:
    strangers guessing links must not take the turns of a phone whose code
    is out of date."""

    def __init__(self):
        self.next = 0.0

    async def turn(self):
        now = time.monotonic()
        slot = max(now, self.next)
        if slot - now > WRONG_KEY_DELAY * MAX_QUEUED_WRONG_KEYS:
            return False
        self.next = slot + WRONG_KEY_DELAY
        await asyncio.sleep(slot - now)
        return True


def read_links(path):
    """The file has room for more than one link, each with more than a key."""
    try:
        with open(path, encoding="utf-8") as f:
            entries = json.load(f)["links"]
        keys = [entry["key"] for entry in entries]
        if keys and all(isinstance(key, str) and KEY.fullmatch(key) for key in keys):
            if os.name != "nt":
                with contextlib.suppress(OSError):
                    os.chmod(path, 0o600)
            return [Link(key) for key in keys]
    except FileNotFoundError:
        return []
    except (OSError, ValueError, KeyError, TypeError, RecursionError):
        pass
    log.warning("%s can't be read; the next phone that takes calls gets a new link", LINKS_FILE)
    return []


def read_devices(path):
    try:
        with open(path, encoding="utf-8") as f:
            entries = json.load(f)["devices"]
        return {entry["push"]: entry.get("sandbox") is True for entry in entries if PUSH_TOKEN.fullmatch(entry["push"])}
    except FileNotFoundError:
        return {}
    except (OSError, ValueError, KeyError, TypeError, AttributeError, RecursionError):
        log.warning("%s can't be read; phones are woken for calls again after each has connected once", DEVICES_FILE)
        return {}


def same_origin(headers):
    """Browsers always say which page opened a socket, and another site's
    page must not. Other programs don't say. The second header is what the
    tunnel adds, and a page can't set it."""
    origins = headers.get_all("Origin")
    if not origins:
        return True
    if len(origins) > 1:
        return False
    try:
        origin = urllib.parse.urlsplit(origins[0])
    except ValueError:
        return False
    usual = {"https": ":443", "http": ":80"}.get(origin.scheme)
    if usual is None or not origin.netloc:
        return False
    hosts = headers.get_all("Host") + headers.get_all("X-Forwarded-Host")
    return origin.netloc.lower().removesuffix(usual) in [host.lower().removesuffix(usual) for host in hosts]


def limit_frames(ws, most):
    # Named max_size before version 16 of the library.
    for name in ("max_message_size", "max_size"):
        if hasattr(ws.protocol, name):
            setattr(ws.protocol, name, most)


def keep_buffers_small(ws):
    """Sound that waits in the system's own buffers arrives late instead of
    being dropped, seconds of it by default."""
    with contextlib.suppress(Exception):
        ws.transport.set_write_buffer_limits(high=8192)
        ws.transport.get_extra_info("socket").setsockopt(socket.SOL_SOCKET, socket.SO_SNDBUF, 16_384)


async def messages(ws):
    """Whole messages, like `async for message in ws`, but a message in
    endless empty pieces ends the connection instead of piling up."""
    while True:
        parts = []
        async for part in ws.recv_streaming():
            parts.append(part)
            if len(parts) > MAX_PARTS:
                await ws.close(1009)
                return
        yield (b"" if isinstance(parts[0], bytes) else "").join(parts)


async def send_all(ws, outbox):
    try:
        async for item in outbox:
            if outbox.full:
                ws.transport.abort()
                return
            await asyncio.wait_for(ws.send(item if isinstance(item, bytes) else json.dumps(item)), SEND_SECONDS)
        await ws.close()
    except asyncio.TimeoutError:
        ws.transport.abort()
    except ConnectionClosed:
        pass


async def let_go_if_stuck(ws, outbox):
    """The library answers pings by itself, whether or not the answers are
    ever read."""
    while ws.transport.get_write_buffer_size() <= MOST_TEXT_WAITING and not outbox.full:
        await asyncio.sleep(1)
    ws.transport.abort()


@contextlib.asynccontextmanager
async def carried(ws, outbox):
    tasks = [asyncio.create_task(send_all(ws, outbox)), asyncio.create_task(let_go_if_stuck(ws, outbox))]
    try:
        yield
    except ConnectionClosed:
        pass
    finally:
        for task in tasks:
            task.cancel()


class Calls:
    def __init__(self, folder, release="", clock=time.monotonic, note=lambda text: None):
        """`note` shows the family a problem with calls, or with nothing in
        it says that it is over."""
        if int(websockets.__version__.split(".")[0]) < 14:
            raise RuntimeError("the 'websockets' library is too old. Run setup again")
        with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), PAGE_FILE), encoding="utf-8") as f:
            self.page = f.read()
        for name in ("ozen", "asyncio", "websockets", "websockets.server"):
            logging.getLogger(name).addFilter(keep_keys_out)
        self.folder, self.release, self.clock, self.note = folder, release, clock, note
        self.links = []
        self.use_links(read_links(self.links_path))
        self.devices = read_devices(self.devices_path)
        keep_keys_out.keys.update(self.devices)
        self.wake = None
        self.line_problem = self.wake_problem = ""
        self.status = self.devices_changed = None
        self.phones = []
        self.call = None
        self.over = collections.deque(maxlen=20)
        self.wrong_keys = SlowLane()
        self.pages_left = PAGES_AT_ONCE
        self.pages_counted = clock()
        self.caller_sockets = {}

    # The link

    @property
    def links_path(self):
        return os.path.join(self.folder, LINKS_FILE)

    @property
    def devices_path(self):
        return os.path.join(self.folder, DEVICES_FILE)

    def use_links(self, links):
        keep_keys_out.keys.update(link.key for link in links)
        self.links = links

    def new_link(self):
        """The old address stops working whatever happens to the file."""
        link = Link(secrets.token_urlsafe(16))
        self.use_links([link])
        try:
            link_status.atomic_write(self.links_path, json.dumps({"links": [{"key": link.key}]}) + "\n")
        except OSError as error:
            log.error("could not save the link for calls (%s); it changes when Ozen starts again", type(error).__name__)
            with contextlib.suppress(OSError):
                os.remove(self.links_path)
        if self.link_rings():
            self.end("declined")
        for ws, caller in list(self.caller_sockets.items()):
            if caller is None:
                self.cut(ws)
        return link

    def link_for(self, key):
        found = None
        for link in self.links:
            if hmac.compare_digest(link.key.encode(), key.encode(errors="surrogateescape")):
                found = link
        return found

    # Requests

    async def answer_request(self, connection, request):
        """The library asks this before every web socket. None means go on.
        Until a phone has asked for calls there is no link, and every request
        gets the answer it got before there were calls."""
        if not self.links:
            return None
        try:
            return await self.choose_answer(connection, request)
        except Exception as error:
            log.error("a request about calls failed (%s)", type(error).__name__)
            return connection.respond(404, "Not found\n")

    async def choose_answer(self, connection, request):
        def not_found():
            return connection.respond(404, "Not found\n")

        socket_wanted = any("websocket" in value.lower() for value in request.headers.get_all("Upgrade"))
        method = getattr(request, "method", "GET")
        path = request.path.split("?", 1)[0]
        if not path.startswith("/call/"):
            return None if socket_wanted or method != "GET" else not_found()
        key, slash, rest = path[len("/call/"):].partition("/")
        link = self.link_for(key)
        if link is None:
            if not await self.wrong_keys.turn():
                connection.transport.abort()
                await asyncio.sleep(0)
            return not_found()
        if method != "GET":
            return not_found()
        if socket_wanted:
            if rest != "talk" or not same_origin(request.headers):
                return not_found()
            limit_frames(connection, MAX_FRAME)
            connection.call_link = link
            return None
        if slash:
            return not_found()
        return self.page_answer(connection, request)

    def page_answer(self, connection, request):
        now = self.clock()
        self.pages_left = min(PAGES_AT_ONCE, self.pages_left + (now - self.pages_counted) * PAGES_PER_SECOND)
        self.pages_counted = now
        if self.pages_left < 1:
            answer = connection.respond(503, "Too many visitors. Try again in a moment.\n")
            answer.headers["Retry-After"] = "3"
            return answer
        self.pages_left -= 1
        nonce = secrets.token_urlsafe(16)
        answer = connection.respond(200, self.page.replace("{{nonce}}", nonce))
        # Older iPhones don't count the page's own address as allowed for a
        # web socket unless it is written out.
        hosts = [host for host in request.headers.get_all("Host") if HOST.fullmatch(host)]
        sockets = f" wss://{hosts[0]} ws://{hosts[0]}" if len(hosts) == 1 else ""
        del answer.headers["Content-Type"]
        for name, value in {
            "Content-Type": "text/html; charset=utf-8",
            "Content-Security-Policy": f"default-src 'none'; script-src 'nonce-{nonce}' blob:; worker-src blob:; "
                                       f"style-src 'nonce-{nonce}'; img-src data:; connect-src 'self'{sockets}; "
                                       "base-uri 'none'; form-action 'none'; frame-ancestors 'none'",
            "Referrer-Policy": "no-referrer",
            "Cache-Control": "no-store",
            "X-Robots-Tag": "noindex, nofollow, noarchive",
            "X-Content-Type-Options": "nosniff",
            "X-Frame-Options": "DENY",
            "Permissions-Policy": "microphone=(self), camera=(), geolocation=()",
            "Cross-Origin-Opener-Policy": "same-origin",
            "Cross-Origin-Resource-Policy": "same-origin",
        }.items():
            answer.headers[name] = value
        return answer

    # Callers

    def offer(self, source, name="", number="", link=None):
        """Starts a call, see the top of this file. `link` is the browser's."""
        if source not in SOURCES:
            raise ValueError(f"unknown source {source!r}")
        caller = Caller(self, source, plain(name, MAX_NAME), phone_number(number), link)
        if source == "link" and (link not in self.links or link.is_quiet(self.clock())):
            caller.finish({"type": "unavailable"})
            return caller
        if source == "line" and self.link_rings():
            self.end("caller_left", {"type": "busy"})
        if self.call:
            caller.finish({"type": "busy"})
        elif self.phones or (self.wake and self.devices):
            self.ring(caller)
        else:
            caller.finish({"type": "unavailable"})
        return caller

    def link_rings(self):
        return self.call is not None and self.call.phone is None and self.call.caller.source == "link"

    def ring(self, caller):
        call = self.call = Call(caller)
        call.later("ring", RING_SECONDS, self.end, "no_answer")
        call.later("alive", ALIVE_SECONDS, self.say_alive, call)
        caller.put_text({"type": "ringing"})
        for phone in self.phones:
            self.ring_on(phone)
        if self.wake and self.devices:
            call.sent_to, call.woken = frozenset(self.devices), set(self.devices)
            call.timers["wake"] = asyncio.ensure_future(self.wake_phones(call))

    def note_line(self, problem):
        self.line_problem = problem
        self.note(problem or self.wake_problem)

    def note_wake(self, problem):
        self.wake_problem = problem
        self.note(self.line_problem or problem)

    async def wake_phones(self, call):
        try:
            await self.wake(call.id, call.caller.number, [{"push": token, "sandbox": sandbox}
                                                          for token, sandbox in self.devices.items()])
            self.note_wake("")
        except Exception as error:
            log.error("no phone could be woken for a call (%s)", type(error).__name__)
            self.note_wake("A call came in and Ozen could not wake the phone for it, so it may have been missed. Check this "
                      "computer's internet connection, open Ozen on the phone once, and call again.")
            if self.call is call and call.phone is None:
                call.woken.clear()
                self.end_if_nobody_rings("line_lost")

    def ring_on(self, phone):
        self.call.ringing.append(phone)
        phone.put_text(self.call.with_caller("ringing"))

    def stop_ringing_on(self, phone, reason):
        """The others ring on: a phone that is set not to ring at night turns
        every call away by itself, and must not do it for the whole family."""
        call = self.call
        if phone not in call.ringing + call.held:
            return
        (call.ringing if phone in call.ringing else call.held).remove(phone)
        phone.tell_over(call.frame("ended", reason=reason))
        if reason == "declined":
            call.declined_by.append(phone)
            call.woken.discard(phone.device)
        self.end_if_nobody_rings(reason)

    def end_if_nobody_rings(self, reason):
        if not self.call.ringing and not self.call.held and not self.call.woken:
            self.end(reason)

    def ring_if_held(self, call, phone):
        if self.call is call and phone in call.held:
            call.held.remove(phone)
            self.ring_on(phone)

    def talking(self, caller):
        return self.call is not None and self.call.caller is caller and self.call.phone is not None

    def sound_from_caller(self, caller, frame):
        if (not self.talking(caller) or not frame or len(frame) % 2 or len(frame) > MAX_FRAME
                or not caller.pace.allows(frame, self.clock())):
            return False
        self.call.phone.put_sound(bytes(frame))
        return True

    def caller_left(self, caller):
        if self.call and self.call.caller is caller:
            self.end("caller_left")
        caller.close()

    def takes(self, ws):
        return getattr(ws, "call_link", None) is not None

    def cut(self, ws):
        self.caller_sockets.pop(ws, None)
        ws.transport.abort()

    def make_room(self):
        """The one that has waited longest goes, not the newest: a few silent
        sockets could otherwise keep a real caller out."""
        spare = [ws for ws, caller in self.caller_sockets.items()
                 if caller is None or self.call is None or self.call.caller is not caller]
        while len(spare) >= MAX_CALLER_SOCKETS:
            self.cut(spare.pop(0))

    async def browser(self, ws):
        """The page's socket. It takes a hello, sound and hang_up; anything a
        phone would send means nothing here."""
        self.make_room()
        self.caller_sockets[ws] = None
        ws.close_timeout = GOODBYE_WAIT
        keep_buffers_small(ws)
        incoming = messages(ws)
        caller = None
        try:
            hello = parsed(await asyncio.wait_for(incoming.__anext__(), HELLO_SECONDS))
            if hello.get("type") != "hello":
                await ws.close(1008)
                return
            if ws not in self.caller_sockets:
                # Let go while its hello was on the way.
                return
            caller = self.caller_sockets[ws] = self.offer("link", hello.get("name"), link=ws.call_link)
            async with carried(ws, caller):
                async for message in incoming:
                    if isinstance(message, bytes):
                        if caller.send_sound(message):
                            # Its turn to go on now, or a burst after a gap
                            # would push out its own beginning.
                            await asyncio.sleep(0)
                            continue
                    elif parsed(message).get("type") == "hang_up":
                        caller.hang_up()
                    await asyncio.sleep(FLOOD_PAUSE)
        except (ConnectionClosed, asyncio.TimeoutError, StopAsyncIteration):
            pass
        except Exception as error:
            log.error("a call failed (%s)", type(error).__name__)
        finally:
            self.caller_sockets.pop(ws, None)
            if caller is not None:
                caller.hang_up()

    # Phones

    async def phone(self, ws, hello):
        """A phone on the line, its pairing code already checked."""
        peer = ws.remote_address
        if len(self.phones) >= MAX_PHONES:
            with contextlib.suppress(ConnectionClosed):
                await ws.send(json.dumps({"type": "error", "code": "busy", "detail": ""}))
            return
        link = self.links[0] if self.links else self.new_link()
        limit_frames(ws, 2 * MAX_FRAME)
        ws.close_timeout = GOODBYE_WAIT
        keep_buffers_small(ws)
        phone = Phone(plain(hello.get("name"), MAX_NAME))
        phone.put_text({"type": "ready", "model": "", "version": 1, "server": self.release,
                        "calls": {"protocol": PROTOCOL, "path": link.path}})
        for call in self.lately_over():
            if call.phone is None and call.sent_to:
                phone.tell_over(call.frame("ended", reason=call.reason))
        call = self.call
        if call and call.phone is None:
            if any(each.device for each in call.declined_by):
                call.held.append(phone)
                asyncio.get_running_loop().call_later(WHO_IS_IT_SECONDS, self.ring_if_held, call, phone)
            else:
                self.ring_on(phone)
        if self.status:
            phone.put_text(self.status)
        self.phones.append(phone)
        log.info("line from %s: %s", peer, plain(hello.get("client"), 80) or "unknown app")
        try:
            async with carried(ws, phone):
                async for message in ws:
                    if isinstance(message, bytes):
                        self.sound_from_phone(phone, message)
                        await asyncio.sleep(0)
                    else:
                        self.phone_says(phone, parsed(message, 2 * MAX_FRAME))
        except Exception as error:
            log.error("a phone's line failed (%s)", type(error).__name__)
        finally:
            self.phones.remove(phone)
            call = self.call
            if call and call.phone is phone:
                # A pushed phone may have sent Answer but missed Connected.
                # Never extend the original deadline or resume a conversation.
                remaining = ANSWER_RETRY_SECONDS - (self.clock() - call.began)
                if (call.caller.source == "line" and not call.heard_phone and remaining > 0
                        and (phone.device in call.sent_to or (not phone.device and len(call.sent_to) == 1))):
                    call.later("retry", remaining, self.end, "line_lost")
                else:
                    self.end("line_lost")
            elif self.call:
                self.stop_ringing_on(phone, "line_lost")
            log.info("line from %s ended", peer)

    def sound_from_phone(self, phone, frame):
        """Sound frames don't say which call they are for, so they count only
        between this phone's own answer and the end of that call."""
        call = self.call
        if call is None or call.phone is not phone:
            return
        if len(frame) > MAX_FRAME:
            self.end("line_lost")
        elif frame and len(frame) % 2 == 0 and phone.pace.allows(frame, self.clock()):
            call.heard_phone = True
            call.caller.put_sound(frame)

    def phone_says(self, phone, frame):
        kind, call = frame.get("type"), self.call
        if kind == "new_link":
            path = self.new_link().path
            for each in self.phones:
                each.put_text({"type": "link", "path": path})
        elif kind == "device":
            self.keep_device(phone, frame)
        elif (kind == "answer" and call and frame.get("id") == call.id and "retry" in call.timers
              and self.clock() - call.began < ANSWER_RETRY_SECONDS and call.id not in phone.told_over
              and call.phone.device == phone.device):
            call.timers.pop("retry").cancel()
            call.phone = phone
            phone.pace = Pace()
            phone.put_text(call.with_caller("connected"))
        elif kind == "answer" and (call is None or phone not in call.ringing + call.held or frame.get("id") != call.id):
            self.answered_too_late(phone, frame.get("id"))
        elif call is None or frame.get("id") != call.id:
            return
        elif call.phone is None:
            if kind == "answer":
                self.connect(phone)
            elif kind in ("decline", "hang_up"):
                self.stop_ringing_on(phone, "declined")
        elif call.phone is phone:
            if kind == "hang_up":
                self.end("hung_up")
            elif kind == "say" and plain(frame.get("text"), MAX_TEXT):
                call.caller.put_text({"type": "say", "text": plain(frame["text"], MAX_TEXT)})
            elif kind == "heard" and isinstance(frame.get("text"), str):
                call.caller.put_newest({"type": "heard", "text": plain(frame["text"][-MAX_TEXT:], MAX_TEXT)})
            if call.caller.full:
                self.end("caller_left")

    def answered_too_late(self, phone, call_id):
        """A phone that was woken may answer after the caller gave up, and the
        person must see that, not wait."""
        call = self.call
        if not isinstance(call_id, str) or len(call_id) > 100 or call_id in phone.told_over \
                or (call and call.phone is phone and call.id == call_id):
            return
        reason = "caller_left"
        for each in [*self.over, *([call] if call else [])]:
            if each.id == call_id:
                reason = "answered_elsewhere" if self.taken_by_another(each, phone) else each.reason or "declined"
        phone.tell_over({"type": "call", "id": call_id, "state": "ended", "reason": reason})

    def taken_by_another(self, call, phone):
        return call.phone is not None and call.phone is not phone and (not phone.device or call.phone.device != phone.device)

    def lately_over(self):
        return [call for call in self.over if self.clock() - call.ended < RECENTLY_ENDED_SECONDS]

    def keep_device(self, phone, frame):
        """How to wake this phone when Ozen is closed on it. Null forgets it."""
        token = frame.get("push")
        if token is None:
            target = frame.get("forget", phone.device)
            if isinstance(target, str) and PUSH_TOKEN.fullmatch(target):
                if target == phone.device:
                    phone.device = None
                self.forget_device(target)
            return
        if not isinstance(token, str) or not PUSH_TOKEN.fullmatch(token):
            return
        before = dict(self.devices)
        if phone.device != token:
            self.devices.pop(phone.device, None)
        phone.device = token
        keep_keys_out.keys.add(token)
        self.devices[token] = frame.get("sandbox") is True
        while len(self.devices) > MAX_PHONES:
            del self.devices[next(iter(self.devices))]
        self.recognize(phone)
        if self.devices != before:
            self.save_devices()

    def recognize(self, phone):
        """Now that the phone has said which one it is, it can hear what
        became of a call it was woken for, and one it declined before its
        connection dropped doesn't ring on it again."""
        call, token = self.call, phone.device
        for each in [*self.lately_over(), *([call] if call else [])]:
            if token in each.sent_to and self.taken_by_another(each, phone) and each.id not in phone.told_over:
                phone.tell_over(each.frame("ended", reason="answered_elsewhere"))
        if call is None or call.phone is not None:
            return
        if phone in call.declined_by:
            call.woken.discard(token)
            self.end_if_nobody_rings("declined")
        elif phone in call.held:
            if token in [each.device for each in call.declined_by]:
                self.stop_ringing_on(phone, "declined")
            else:
                self.ring_if_held(call, phone)

    def forget_device(self, token):
        if self.devices.pop(token, None) is None:
            return
        self.save_devices()
        if self.call and self.call.phone is None:
            self.call.woken.discard(token)
            self.end_if_nobody_rings("line_lost")

    def save_devices(self):
        if self.devices_changed:
            self.devices_changed()
        try:
            link_status.atomic_write(self.devices_path, json.dumps({"devices": [
                {"push": token, "sandbox": sandbox} for token, sandbox in self.devices.items()]}) + "\n")
        except OSError as error:
            log.error("could not save how to wake phones for calls (%s)", type(error).__name__)

    # The call

    def connect(self, phone):
        call = self.call
        call.stop_timers()
        for other in call.ringing + call.held:
            if other is not phone:
                other.tell_over(call.frame("ended", reason="answered_elsewhere"))
        call.ringing.clear()
        call.held.clear()
        call.phone, call.began = phone, self.clock()
        phone.pace = Pace()
        call.later("warn", LONGEST_CALL_SECONDS - WARN_BEFORE_SECONDS, self.warn, call)
        call.later("end", LONGEST_CALL_SECONDS, self.end, "hung_up")
        call.later("alive", ALIVE_SECONDS, self.say_alive, call)
        if call.caller.link:
            call.caller.link.answered()
        phone.put_text(call.with_caller("connected"))
        call.caller.put_text({"type": "connected", "name": phone.name})
        log.info("call began")

    def say_alive(self, call):
        """A page or a phone that stops getting these knows that the line is
        dead, which a person who can't hear would otherwise never learn. Only
        during a call: an idle phone would have to wake up for each one."""
        for phone in [call.phone] if call.phone else call.ringing:
            phone.put_newest(ALIVE)
        if call.caller.source == "link":
            call.caller.put_newest(ALIVE)
        call.later("alive", ALIVE_SECONDS, self.say_alive, call)

    def warn(self, call):
        call.phone.put_text(call.frame("ending", seconds=WARN_BEFORE_SECONDS))
        call.caller.put_text({"type": "ending", "seconds": WARN_BEFORE_SECONDS})

    def end(self, reason, told=None):
        """`told` is for a browser that gives way to an ordinary call, which
        isn't a call nobody took."""
        call, self.call = self.call, None
        call.stop_timers()
        call.ended, call.reason = self.clock(), reason
        self.over.append(call)
        for phone in [call.phone] if call.phone else call.ringing + call.held:
            phone.tell_over(call.frame("ended", reason=reason))
        if call.phone:
            log.info("call ended after %d s", call.ended - call.began)
        elif call.caller.link and reason != "line_lost" and not told:
            call.caller.link.unanswered(call.ended)
        # Whether someone pressed Decline or wasn't there is the person's own
        # business, not that of whoever has the link.
        if call.caller.source == "link" and reason == "declined":
            reason = "no_answer"
        call.caller.finish(told or {"type": "ended", "reason": reason})
