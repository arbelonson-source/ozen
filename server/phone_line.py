"""Private FastAGI and AudioSocket bridge for an incoming-only Asterisk instance."""

import asyncio
import hashlib
import hmac
import ipaddress
import os
from pathlib import Path
import re
import secrets
import shutil
import socket
import struct
import sys
import tempfile
import time
import uuid

LOCAL = "127.0.0.1"
REFUSED = "The phone company refused sign-in twice. Check the user name and password. Trying again in one hour."
OFFLINE = "The phone line is offline. Check the internet and the phone company's server settings."
MEDIA = "The phone call lost sound. Check Asterisk and the home network."


def private_file(path, text):
    with os.fdopen(os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "w") as f:
        f.write(text)


def configuration(root, line):
    host, user = line.domain, line.user
    ip, port = line.provider
    if (
        not re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9.-]{0,252}", host)
        or not re.fullmatch(r"[a-zA-Z0-9+_.-]{1,100}", user)
        or not re.fullmatch(r"[^\s;#\\\x00-\x1f]{1,256}", line.password)
        or not 1 <= port <= 65535
        or not line.agi_port
        or not line.audio_port
    ):
        raise ValueError("Check the provider name, port and login.")
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as route:
        route.connect((str(ipaddress.IPv4Address(ip)), port))
        bind = route.getsockname()[0]
    if not ipaddress.ip_address(bind).is_private or (line.srtp and line.tls is None):
        raise ValueError("The line needs a private home network.")
    tls = line.tls is not None
    transport = "tls" if tls else "udp"
    server = host if port == (5061 if tls else 5060) else f"{host}:{port}"
    uri = f"sip:{server};transport={transport}".replace(";", r"\;")
    for name in ("run", "data", "log", "keys", "spool"):
        (root / name).mkdir(mode=0o700)
    files = {
        "asterisk.conf": f"""[directories]
astetcdir => {root}
astmoddir => {next((p for p in Path("/usr/lib").glob("*/asterisk/modules") if (p / "chan_pjsip.so").exists()), "/usr/lib/asterisk/modules")}
astvarlibdir => {root}/data
astdbdir => {root}/data
astdatadir => /usr/share/asterisk
astkeydir => {root}/keys
astagidir => {root}/data
astspooldir => {root}/spool
astrundir => {root}/run
astlogdir => {root}/log
astcachedir => {root}/data
[options]
nocolor=yes
[files]
astctlpermissions=0600
""",
        "modules.conf": "[modules]\nautoload=no\n"
        + "".join(f"load => {module}.so\n" for module in MODULES.split()),
        "logger.conf": "[logfiles]\nconsole => error,warning\n",
        "manager.conf": "[general]\nenabled=no\nwebenabled=no\n",
        "http.conf": "[general]\nenabled=no\n",
        "rtp.conf": "[general]\nrtpstart=18000\nrtpend=18100\nstrictrtp=yes\nicesupport=no\n",
        "extensions.conf": f"""[incoming]
exten => _[+0-9].,1,Goto(s,1)
exten => {user},1,Goto(s,1)
exten => s,1,Set(JITTERBUFFER(adaptive)=200)
 same => n,AGI(agi://127.0.0.1:{line.agi_port}/line,{line.token},${{CALLERID(num-pres)}},${{PJSIP_HEADER(read,Privacy)}})
 same => n,Hangup()
""",
        "password.conf": f"[login]\ntype=auth\nauth_type=userpass\nusername={user}\npassword={line.password}\n",
        "pjsip.conf": f"""[global]
type=global
endpoint_identifier_order=ip
keep_alive_interval=20
[wire]
type=transport
protocol={transport}
bind={bind}:15060
{"verify_server=yes" if tls else ""}
{"ca_list_file=/etc/ssl/certs/ca-certificates.crt" if tls else ""}
#include "password.conf"
[company]
type=registration
transport=wire
outbound_auth=login
server_uri={uri}
client_uri=sip:{user}@{host}
contact_user={user}
expiration=120
retry_interval=10
auth_rejection_permanent=yes
forbidden_retry_interval=0
fatal_retry_interval=0
max_random_initial_delay=0
[peers]
type=aor
contact={uri}
qualify_frequency=20
qualify_timeout=4
[inbound]
type=endpoint
context=incoming
aors=peers
transport=wire
identify_by=ip
trust_id_inbound=yes
disallow=all
allow=g722,ulaw,alaw
allow_transfer=no
direct_media=no
rtp_symmetric=yes
rewrite_contact=yes
force_rport=yes
rtp_keepalive=15
timers=yes
timers_min_se=90
media_encryption={"sdes" if tls else "no"}
media_encryption_optimistic={"yes" if tls and not line.srtp else "no"}
[provider]
type=identify
endpoint=inbound
srv_lookups=yes
match={host}
""",
    }
    for conf in ("udptl", "acl", "features", "cel", "cdr", "pjproject"):
        files[conf + ".conf"] = "[general]\n"
    files["acl.conf"] = ""
    for name, content in files.items():
        private_file(root / name, content)


MODULES = """
res_pjproject res_sorcery_config res_sorcery_memory res_sorcery_astdb
res_sorcery_realtime res_pjsip res_pjsip_authenticator_digest
res_pjsip_outbound_authenticator_digest res_pjsip_endpoint_identifier_ip
res_pjsip_outbound_registration res_pjsip_session res_pjsip_sdp_rtp
res_pjsip_nat res_pjsip_caller_id res_pjsip_header_funcs
res_rtp_asterisk res_srtp res_speech res_pjsip_pubsub res_timing_timerfd chan_pjsip pbx_config res_agi
res_audiosocket app_audiosocket func_callerid func_jitterbuffer
codec_alaw codec_ulaw codec_g722 codec_resample
"""


async def packet(reader):
    kind, size = struct.unpack("!BH", await reader.readexactly(3))
    if size > 6400:
        raise ValueError
    return kind, await reader.readexactly(size)


def upsample(data):
    pcm = bytearray(len(data) * 2)
    pcm[0::4] = pcm[2::4] = data[::2]
    pcm[1::4] = pcm[3::4] = data[1::2]
    return bytes(pcm)


def downsample(data):
    return struct.pack("<160h", *((a + b) // 2 for a, b in struct.iter_unpack("<hh", data)))


async def command(responses, writer, text):
    writer.write(text.encode() + b"\n")
    answer = await asyncio.wait_for(responses.get(), 5)
    if not answer.startswith(b"200 result=0"):
        raise ConnectionError


class Session:
    def __init__(self, line, caller):
        self.line = line
        self.caller = caller
        self.key = uuid.uuid4()
        self.audio = asyncio.get_running_loop().create_future()
        self.responses = asyncio.Queue(4)
        self.answered = asyncio.Event()
        self.out = bytearray()

    async def channel(self, reader):
        while True:
            data = await reader.readline()
            if not data or data.startswith(b"HANGUP"):
                return
            if self.audio.done() or self.responses.full():
                return
            self.responses.put_nowait(data)

    async def control(self, writer):
        async for event in self.caller:
            if isinstance(event, bytes):
                if self.audio.done() and len(event) % 2 == 0:
                    self.out.extend(event)
                    del self.out[:-6400]
            elif event["type"] == "ringing":
                await command(self.responses, writer, "EXEC Ringing")
            elif event["type"] == "connected":
                await command(self.responses, writer, "EXEC Answer 0,i")
                self.line.pending[self.key.bytes] = self.audio
                self.answered.set()
                writer.write(f"EXEC AudioSocket {self.key},{LOCAL}:{self.line.audio_port}\n".encode())

            elif event["type"] in ("ended", "busy", "unavailable"):
                return

    async def play(self, writer):
        loop = asyncio.get_running_loop()
        due = loop.time()
        while True:
            data = bytes(320)
            if len(self.out) >= 640:
                data = downsample(self.out[:640])
                del self.out[:640]
            writer.write(b"\x10\x01@" + data)
            await asyncio.wait_for(writer.drain(), 2)
            due = max(loop.time(), due + 0.02)
            await asyncio.sleep(due - loop.time())

    async def receive(self, reader):
        while True:
            kind, data = await packet(reader)
            if kind == 3:
                continue
            if kind == 0:
                return
            if kind != 16 or not data or len(data) % 2:
                raise ValueError
            self.caller.send_sound(upsample(data))

    async def media(self):
        await self.answered.wait()
        rx, tx = await asyncio.wait_for(asyncio.shield(self.audio), 5)
        tasks = [asyncio.create_task(self.play(tx)), asyncio.create_task(self.receive(rx))]
        try:
            ended, _ = await asyncio.wait(tasks, return_when=asyncio.FIRST_COMPLETED)
            for task in ended:
                task.result()
        finally:
            for task in tasks:
                task.cancel()
            await asyncio.gather(*tasks, return_exceptions=True)

    async def run(self, reader, writer):
        tasks = [
            asyncio.create_task(coro)
            for coro in (self.control(writer), self.channel(reader), self.media())
        ]
        try:
            ended, _ = await asyncio.wait(tasks, return_when=asyncio.FIRST_COMPLETED)
            for task in ended:
                task.result()
            if self.key.bytes in self.line.pending and tasks[1] in ended:
                self.line.problem(MEDIA)
        except (ValueError, asyncio.TimeoutError):
            self.line.problem(MEDIA)
        finally:
            self.line.pending.pop(self.key.bytes, None)
            if self.audio.done() and not self.audio.cancelled():
                self.audio.result()[1].close()
            self.caller.hang_up()
            for task in tasks:
                task.cancel()
            await asyncio.gather(*tasks, return_exceptions=True)


class PhoneLine:
    def __init__(
        self, provider, user, domain, password, relay, *, tls=None, srtp=False, note_problem=None
    ):
        self.provider, self.user, self.domain, self.password = provider, user, domain, password
        self.relay, self.tls, self.srtp = relay, tls, srtp
        self.note_problem = note_problem
        self.login, self.lost = asyncio.Event(), asyncio.Event()
        self.valid_until, self.refused = 0, False
        self.token = secrets.token_hex(32)
        self.pending, self.tasks = {}, set()
        self.closing = False
        self.sip = self.process = self.folder = self.monitor = None
        self.servers = []
        self.status = {"line": False, "message": "Checking the phone line."}

    def is_closing(self):
        return self.closing or self.lost.is_set()

    def problem(self, message):
        self.status.update(line=False, message=message)
        if self.relay is not None and hasattr(self.relay, "status"):
            self.relay.status = {**(self.relay.status or {}), **self.status}
            for phone in getattr(self.relay, "phones", ()):
                phone.put_text({**self.relay.status, "type": "call_status"})
        callback = self.note_problem
        for name in ("ozen_server", "__main__"):
            callback = callback or getattr(sys.modules.get(name), "note_problem", None)
        if callback:
            callback(message, "phone_line")

    async def listen(self):
        for handler in (self.agi, self.audio):
            server = await asyncio.start_server(self.wrap(handler), LOCAL, 0, limit=8192)
            self.servers.append(server)
        self.agi_port, self.audio_port = (s.sockets[0].getsockname()[1] for s in self.servers)

    def wrap(self, handler):
        async def client(reader, writer):
            task = asyncio.current_task()
            self.tasks.add(task)
            try:
                if not await handler(reader, writer):
                    writer.close()
            except (OSError, ValueError, asyncio.IncompleteReadError, asyncio.TimeoutError):
                writer.close()
            except Exception:
                self.problem("The call could not reach Ozen. Check the home computer and try again.")
                writer.close()
            finally:
                self.tasks.discard(task)
                if handler == self.agi or task.cancelling():
                    writer.close()

        return client

    async def audio(self, reader, writer):
        kind, key = await asyncio.wait_for(packet(reader), 3)
        if kind == 1 and key in self.pending:
            self.pending.pop(key).set_result((reader, writer))
            return True

    async def agi(self, reader, writer):
        env = {}
        async with asyncio.timeout(3):
            for _ in range(64):
                raw = await reader.readline()
                if not raw:
                    return
                if not raw.strip():
                    break
                field, value = raw.decode().strip().split(":", 1)
                env[field] = value.strip()
            else:
                return
        if (
            not hmac.compare_digest(env.get("agi_arg_1", "").encode(), self.token.encode())
            or self.valid_until <= asyncio.get_running_loop().time()
            or self.relay is None
        ):
            return
        number = env.get("agi_callerid", "")
        if (
            not env.get("agi_arg_2", "").startswith("allowed")
            or env.get("agi_arg_3", "").lower() not in ("", "none")
            or not re.fullmatch(r"\+?[0-9]{3,20}", number)
        ):
            number = ""
        caller = self.relay.offer("line", name="Phone caller", number=number)
        await Session(self, caller).run(reader, writer)

    async def cli(self, command):
        proc = await asyncio.create_subprocess_exec(
            *self.args,
            "-rx",
            command,
            stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.DEVNULL,
        )
        try:
            data, _ = await asyncio.wait_for(proc.communicate(), 3)
            return data.decode(errors="replace")
        finally:
            if proc.returncode is None:
                proc.kill()
                await asyncio.wait_for(proc.wait(), 3)

    async def start(self):
        try:
            if not sys.platform.startswith("linux") or os.getuid() == 0:
                raise PermissionError("Run the phone line as an ordinary user.")
            self.exe = shutil.which("asterisk") or "/usr/sbin/asterisk"
            if not os.access(self.exe, os.X_OK):
                raise FileNotFoundError
            self.folder = tempfile.TemporaryDirectory(prefix="ozen-line-")
            root = Path(self.folder.name)
            await self.listen()
            configuration(root, self)
            self.args = (self.exe, "-C", str(root / "asterisk.conf"))
            identity = hashlib.sha256(f"{self.user}@{self.domain}".encode()).hexdigest()
            state = Path.home() / ".ozen-calls"
            state.mkdir(mode=0o700, exist_ok=True)
            if state.is_symlink() or state.stat().st_uid != os.getuid() or state.stat().st_mode & 0o077:
                raise PermissionError
            self.pause = state / ("retry-" + identity)
            if self.pause.exists() and time.time() - self.pause.stat().st_mtime < 3600:
                self.refused = True
                self.problem(REFUSED)
                self.login.set()
                return
            await self.launch()
            self.sip = self
            self.monitor = asyncio.create_task(self.watch())
        except Exception:
            self.problem(
                "Cannot start the phone line. Check the Asterisk installation and private settings."
            )
            await self.close()
            raise

    async def launch(self):
        self.process = await asyncio.create_subprocess_exec(
            *self.args,
            "-fn",
            cwd=self.folder.name,
            stdin=asyncio.subprocess.DEVNULL,
            stdout=asyncio.subprocess.DEVNULL,
            stderr=asyncio.subprocess.DEVNULL,
        )

    async def stop(self):
        if self.process and self.process.returncode is None:
            self.process.terminate()
            try:
                await asyncio.wait_for(self.process.wait(), 4)
            except asyncio.TimeoutError:
                self.process.kill()
                await asyncio.wait_for(self.process.wait(), 3)

    async def restart(self):
        await self.stop()
        await self.launch()

    async def watch(self):
        loop = asyncio.get_running_loop()
        deadline = loop.time() + 12
        attempts = 0
        try:
            while self.process.returncode is None:
                await asyncio.sleep(0.5 if not self.login.is_set() else 3)
                state = await self.cli("pjsip show registrations")
                if re.search(r"\bRegistered\b", state):
                    contacts = await self.cli("pjsip show contacts")
                    if "Unavail" in contacts:
                        if loop.time() >= deadline:
                            break
                        continue
                    self.valid_until = loop.time() + 48
                    self.status.update(line=True, message="The line is signed in.")
                    self.login.set()
                    deadline = self.valid_until
                    attempts = 0
                elif "Rejected" in state:
                    if attempts:
                        self.refused = True
                        self.pause.touch(mode=0o600)
                        break
                    attempts += 1
                    await self.restart()
                elif loop.time() >= deadline:
                    break
        except (OSError, asyncio.TimeoutError):
            pass
        self.valid_until = 0
        self.problem(REFUSED if self.refused else OFFLINE)
        self.login.set()
        self.lost.set()

    async def close(self):
        self.closing = True
        self.valid_until = 0
        self.lost.set()
        self.status["line"] = False
        self.login.set()
        for server in self.servers:
            server.close()
        if self.monitor:
            self.monitor.cancel()
            await asyncio.gather(self.monitor, return_exceptions=True)
        for task in self.tasks:
            task.cancel()
        await asyncio.gather(*self.tasks, return_exceptions=True)
        await self.stop()
        if self.folder:
            self.folder.cleanup()
        self.password = None
