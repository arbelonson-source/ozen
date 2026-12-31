import asyncio, hashlib, re, socket, time
from urllib.request import parse_http_list, parse_keqv_list
from phone_line import PhoneLine
import sys, tempfile, os


class Relay:
    call = None

    def offer(self, source, name, number):
        self.call = True
        return self

    async def __aiter__(self):
        yield {"type": "ringing"}
        await asyncio.sleep(45)

    def hang_up(self):
        pass


class Provider:
    def __init__(self, **o):
        self.o = o
        self.sock = self.udp()
        self.media = self.udp()
        self.addr = None
        self.got = []
        self.registers = 0
        self.wrong = 0
        self.new = asyncio.Event()

    def udp(self, ip="172.29.92.3"):
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.bind((ip, 0))
        s.setblocking(False)
        return s

    async def run(self):
        while True:
            data, peer = await asyncio.get_running_loop().sock_recvfrom(self.sock, 65535)
            self.addr = peer
            m = data.decode(errors="replace")
            self.got.append((time.monotonic(), m))
            self.new.set()
            if m.startswith("REGISTER") and "Expires: 0" not in m:
                self.registers += 1
                self.register(m)

    def h(self, m, name):
        return re.search(rf"(?im)^{name}: (.*?)\r$", m)[1]

    def via(self, m):
        v = re.sub(r";rport(?=;|$)", "", self.h(m, "Via")) + ";rport"
        port = self.addr[1]
        how = self.o.get("via", "inplace")
        if how == "inplace":
            return v.replace(";rport", f";rport={port}") + ";received=203.0.113.9"
        base, branch = re.match(r"(.*?);(branch=[^;]+)", v).groups()
        if how == "received first":
            return f"{base};{branch};received=203.0.113.9;rport={port}"
        if how == "rport before branch":
            return f"{base};rport={port};received=203.0.113.9;{branch}"

    def register(self, m):
        o = self.o
        same = f"Via: {self.via(m)}\r\nFrom: {self.h(m, 'From')}\r\nTo: {self.h(m, 'To')};tag=srv\r\nCall-ID: {self.h(m, 'Call-ID')}\r\nCSeq: {self.h(m, 'CSeq')}\r\n"
        send = lambda status, extra: self.sock.sendto(
            f"SIP/2.0 {status}\r\n{same}{extra}Content-Length: 0\r\n\r\n".encode(), self.addr
        )
        qop = "" if o.get("noqop") else ', qop="auth"'
        chal = (
            f'WWW-Authenticate: Digest realm="prov", nonce="n{self.registers}"{qop}, algorithm=MD5\r\n'
        )
        if o.get("two"):
            chal = (
                f'WWW-Authenticate: Digest realm="prov", nonce="n", qop="auth", algorithm=SHA-256\r\n'
                + chal
            )
        a = re.search(r"(?m)^(?:Proxy-)?Authorization: Digest (.*)\r$", m)
        if o.get("open"):
            pass
        elif not a:
            if o.get("proxyauth"):
                return send("407 Proxy Authentication Required", chal.replace("WWW-", "Proxy-"))
            return send("401 Unauthorized", chal)
        else:
            f = parse_keqv_list(parse_http_list(a[1]))
            if o.get("two"):
                print("algorithm selected", f.get("algorithm"))
            algorithm = (
                hashlib.sha256
                if o.get("check_sha") and f.get("algorithm") == "SHA-256"
                else hashlib.md5
            )

            def digest(value):
                return algorithm(value.encode()).hexdigest()

            a1, a2 = digest(f"{f['username']}:prov:{o.get('password', 'pw')}"), digest(f"REGISTER:{f['uri']}")
            good = (
                digest(f"{a1}:{f['nonce']}:{a2}")
                if o.get("noqop")
                else digest(f"{a1}:{f['nonce']}:{f['nc']}:{f['cnonce']}:auth:{a2}")
            )
            if f["response"] != good:
                self.wrong += 1
                return send(o.get("reject", "401 Unauthorized"), chal if "reject" not in o else "")
        if o.get("brief") and "Expires: 600" not in m:
            return send("423 Interval Too Brief", "Min-Expires: 600\r\n")
        self.contact = re.search(r"Contact: <([^>]+)>", m)[1]
        self.lcontact = self.contact
        c = f"<{self.contact}>;expires=300"
        if o.get("rewritten"):
            c = f"<{self.contact.split('@')[0]}@203.0.113.9:{self.addr[1]}>;expires=300"
        if o.get("oldcontact"):
            c = "<sip:alice@192.168.1.5:49999>;expires=171, " + c
        if o.get("twolines"):
            c = "<sip:alice@192.168.1.5:49999>;expires=171\r\nContact: " + c
        if o.get("quoted"):
            c = f'"alice" {c}'
        send(
            "200 OK",
            ("m" if o.get("compact") else "Contact")
            + f": {c}\r\nDate: Thu, 31 Dec 2026 08:00:00 GMT\r\n",
        )

    def sdp(
        self, ip="172.29.92.3", formats="8 0 101", ptime="a=ptime:20\r\n", more="", level="", port=None
    ):
        port = port or self.media.getsockname()[1]
        return (
            f"v=0\r\no=- 1 1 IN IP4 {ip}\r\ns=call\r\nc=IN IP4 {ip}\r\nt=0 0\r\nm=audio {port} RTP/AVP {formats}\r\n{level}"
            f"a=rtpmap:8 PCMA/8000\r\na=rtpmap:0 PCMU/8000\r\na=rtpmap:101 telephone-event/8000\r\na=fmtp:101 0-16\r\n{ptime}a=sendrecv\r\n{more}"
        )

    def request(
        self,
        method,
        tag="",
        n=1,
        uri=None,
        extra="",
        body="",
        frm='"0501234567" <sip:0501234567@prov.example>;tag=abc',
        branch=None,
        vias=None,
        contact=None,
        ctype="application/sdp",
        callid="c1",
        raw=None,
    ):
        port = self.sock.getsockname()[1]
        via = vias or f"Via: SIP/2.0/UDP 172.29.92.3:{port};branch=z9hG4bK{branch or n}\r\n"
        t = f"Content-Type: {ctype}\r\n" if body else ""
        m = (
            f"{method} {uri or self.contact} SIP/2.0\r\n{via}Max-Forwards: 69\r\nFrom: {frm}\r\nTo: <sip:alice@prov.example>{tag}\r\nCall-ID: {callid}\r\nCSeq: {n} {method}\r\n"
            f"Contact: {contact or f'<sip:prov@172.29.92.3:{port}>'}\r\n{extra}{t}Content-Length: {len(body.encode())}\r\n\r\n{body}"
        )
        self.sock.sendto(raw(m) if raw else m.encode(), self.addr)

    async def answers(self, seconds=0.4):
        n = len(self.got)
        await asyncio.sleep(seconds)
        return [m.split("\r\n")[0] for _, m in self.got[n:]]


async def client():
    reader, writer = await asyncio.open_connection("172.29.92.3", 8090)
    while raw := await reader.readline():
        with tempfile.TemporaryDirectory() as home:
            os.environ["HOME"] = home
            relay = Relay()
            host = "172.29.92.3"
            line = PhoneLine((host, int(raw)), "alice", host, "pw", relay)
            try:
                await line.start()
                await asyncio.wait_for(line.login.wait(), 16)
                writer.write(b"ok\n" if line.valid_until else b"failed\n")
                await reader.readline()
                writer.write(b"yes\n" if relay.call else b"no\n")
                await line.close()
                writer.write(b"closed\n")
            finally:
                if not line.lost.is_set():
                    await line.close()


async def signed_in(**options):
    provider = Provider(**options)
    task = asyncio.create_task(provider.run())
    writer.write(f"{provider.sock.getsockname()[1]}\n".encode())
    ok = await reader.readline() == b"ok\n"
    if task.done():
        task.result()
    return provider, ok, task


async def done(provider, task):
    writer.write(b"finish\n")
    rings = await reader.readline() == b"yes\n"
    assert await reader.readline() == b"closed\n"
    task.cancel()
    await asyncio.gather(task, return_exceptions=True)
    provider.sock.close()
    provider.media.close()
    return rings


async def main():
    global reader, writer
    ready = asyncio.Queue()
    server = await asyncio.start_server(lambda r, w: ready.put_nowait((r, w)), "172.29.92.3", 8090)
    reader, writer = await asyncio.wait_for(ready.get(), 60)
    server.close()
    print("Registration")
    for name, o in [
        ("baseline", {}),
        ("reply Via: ...;branch;received=;rport=   (Asterisk's older SIP)", dict(via="received first")),
        (
            "reply Via: ...;rport=;received=;branch  (Asterisk's newer SIP)",
            dict(via="rport before branch"),
        ),
        ("challenge without qop (older Asterisk)", dict(noqop=1)),
        ("two challenges, SHA-256 and MD5", dict(two=1)),
        ("control with SHA-256 verification", dict(two=1, check_sha=True)),
        ("407 instead of 401", dict(proxyauth=1)),
        ("423, shortest time 600 s", dict(brief=1)),
        ("200 lists the contact with its public address", dict(rewritten=1)),
        ("200 also lists the contact from before a restart", dict(oldcontact=1)),
        ("same, as two Contact lines", dict(twolines=1)),
        ("compact 'm:' for Contact", dict(compact=1)),
        ("no challenge at all", dict(open=1)),
    ]:
        p, ok, t = await signed_in(**o)
        print(
            f"  {'signed in ' if ok else 'NEVER     '} {name}"
            + (f"  [password counted as wrong {p.wrong}x]" if p.wrong else "")
        )
        await done(p, t)
    print("== INVITE after a good sign-in: what the provider hears back, and whether the phone rings")
    port = lambda p: p.sock.getsockname()[1]
    two = lambda p: (
        f"Via: SIP/2.0/UDP 172.29.92.3:{port(p)};branch=z9hG4bKa\r\nVia: SIP/2.0/UDP 10.1.1.1:5060;branch=z9hG4bKb\r\n"
    )
    for name, f in [
        ("baseline", lambda p: dict(body=p.sdp())),
        ("two Via lines (any proxy in the path)", lambda p: dict(body=p.sdp(), vias=two(p))),
        (
            "two Vias in one line",
            lambda p: dict(
                body=p.sdp(),
                vias=f"Via: SIP/2.0/UDP 172.29.92.3:{port(p)};branch=z9hG4bKa, SIP/2.0/UDP 10.1.1.1:5060;branch=z9hG4bKb\r\n",
            ),
        ),
        (
            "Record-Route (Kamailio, OpenSIPS)",
            lambda p: dict(body=p.sdp(), extra=f"Record-Route: <sip:172.29.92.3:{port(p)};lr>\r\n"),
        ),
        ("sound from a separate media server's address", lambda p: dict(body=p.sdp(ip="172.29.92.4"))),
        (
            "address on session and media level (Cisco)",
            lambda p: dict(body=p.sdp(level="c=IN IP4 172.29.92.3\r\n")),
        ),
        ("ptime 30", lambda p: dict(body=p.sdp(ptime="a=ptime:30\r\n"))),
        (
            "a second, refused-looking video line",
            lambda p: dict(body=p.sdp(more="m=video 0 RTP/AVP 96\r\n")),
        ),
        ("G.729, G.722, Opus first, then G.711", lambda p: dict(body=p.sdp(formats="18 9 96 8 0 101"))),
        (
            "control with the Opus payload identified",
            lambda p: dict(body=p.sdp(formats="18 9 96 8 0 101", more="a=rtpmap:96 opus/48000/2\r\n")),
        ),
        ("no SDP (delayed offer, Cisco)", lambda p: dict()),
        (
            "addressed to the public address",
            lambda p: dict(body=p.sdp(), uri=f"sip:alice@203.0.113.9:{p.addr[1]}"),
        ),
        (
            "addressed to the number",
            lambda p: dict(body=p.sdp(), uri=f"sip:97231234567@{p.contact.split('@')[1]}"),
        ),
        (
            "contact with ;transport=udp added",
            lambda p: dict(body=p.sdp(), uri=p.contact + ";transport=udp"),
        ),
        (
            "compact headers (v f t i m c l)",
            lambda p: dict(
                body=p.sdp(),
                raw=lambda m: re.sub(
                    r"(?m)^(Via|From|To|Call-ID|Contact|Content-Type|Content-Length):",
                    lambda x: (
                        {
                            "Via": "v",
                            "From": "f",
                            "To": "t",
                            "Call-ID": "i",
                            "Contact": "m",
                            "Content-Type": "c",
                            "Content-Length": "l",
                        }[x[1]]
                        + ":"
                    ),
                    m,
                ).encode(),
            ),
        ),
        (
            "Hebrew caller name in an older encoding",
            lambda p: dict(
                body=p.sdp(),
                frm='"\u05d3\u05e0\u05d4" <sip:0501234567@prov.example>;tag=abc',
                raw=lambda m: m.encode("cp1255"),
            ),
        ),
        (
            "two Diversion lines",
            lambda p: dict(
                body=p.sdp(),
                extra="Diversion: <sip:0541111111@op>;reason=unconditional\r\nDiversion: <sip:0541111111@op2>;reason=unconditional\r\n",
            ),
        ),
        (
            "two P-Asserted-Identity lines (sip and tel)",
            lambda p: dict(
                body=p.sdp(),
                extra="P-Asserted-Identity: <sip:+972501234567@op>\r\nP-Asserted-Identity: <tel:+972501234567>\r\n",
            ),
        ),
        (
            "contact with a parameter after >",
            lambda p: dict(body=p.sdp(), contact=f"<sip:prov@172.29.92.3:{port(p)}>;isfocus"),
        ),
        (
            "a folded header line",
            lambda p: dict(body=p.sdp(), extra="Allow: INVITE, ACK,\r\n BYE, CANCEL\r\n"),
        ),
    ]:
        p, ok, t = await signed_in()
        assert ok
        p.request("INVITE", **f(p))
        r = await p.answers(1)
        rings = await done(p, t)
        print(f"  {'RINGS   ' if rings else 'NO RING '} {name}: {[x[8:] for x in r] or 'SILENCE'}")
    p, ok, t = await signed_in(password="different")
    await done(p, t)
    print("wrong password attempts", p.wrong)
    assert not ok and p.wrong == 2
    writer.close()


if __name__ == "__main__":
    asyncio.run(main() if sys.argv[1] == "company" else client())
