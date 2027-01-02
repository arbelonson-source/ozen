import argparse
import html
import io
import ipaddress
import json
import os
import platform
import re
import socket
import subprocess
import sys
import urllib.parse
import webbrowser
from dataclasses import dataclass

import qrcode
import qrcode.image.svg

import lan_tls
import link_status

TAILSCALE_PATHS = [
    "tailscale",
    os.path.join(os.environ.get("ProgramFiles", r"C:\Program Files"), "Tailscale", "tailscale.exe"),
]


TLS_PORT = 8766
DEFAULT_CERT_DIR = os.path.dirname(os.path.abspath(__file__))
PRIVATE_NETWORKS = ["10.0.0.0/8", "127.0.0.0/8", "192.168.0.0/16", "172.16.0.0/12", "100.64.0.0/10", "169.254.0.0/16",
                    "::1/128", "fe80::/10", "fc00::/7"]


SERVER_PORT = 8765
QR_LABEL = '<svg role="img" aria-label="QR code for pairing a phone. The address and pairing code are written below it." '
FUNNEL_HEADER = re.compile(r"^(?:\|-- )?(https|tcp)://([^\s/:]+)(?::(\d+))? \(([^)]*)\)$")
WEB_ROOT = re.compile(r"^\|-- / +proxy (?:http://)?(?:127\.0\.0\.1|localhost):(\d+)/?$")
TCP_TARGET = re.compile(r"^\|--> tcp://(?:127\.0\.0\.1|localhost):(\d+)$")


def ask(exe, *arguments):
    return subprocess.run([exe, *arguments], capture_output=True, text=True, timeout=20, check=False,
                          creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0)).stdout or ""


def funnel_blocks(status):
    """Each address Tailscale serves, with what it says of it and the lines
    under it: a marker or a target found anywhere in the status let a
    public port to another program, a tailnet-only port to Ozen, or Ozen
    on a path the QR code leaves out pass as a Funnel to Ozen."""
    blocks = []
    for line in status.splitlines():
        line = line.strip()
        header = FUNNEL_HEADER.match(line)
        if header:
            blocks.append((header.groups(), []))
        elif blocks and line.startswith("|--"):
            blocks[-1][1].append(line)
    return blocks


def funnel_address(status, name, port=SERVER_PORT):
    """The public address that reaches the server's port: a web Funnel with
    Ozen at its root, or a TCP Funnel that ends the encryption on the way
    (one that passes it on reaches a port that doesn't speak it)."""
    for (scheme, host, public_port, said), lines in funnel_blocks(status):
        if host.lower() != name.lower():
            continue
        if scheme == "https":
            reaches = said == "Funnel on" and any(int(m.group(1)) == port for m in map(WEB_ROOT.match, lines) if m)
        else:
            reaches = said == "TLS terminated, Funnel on" and any(
                int(m.group(1)) == port for m in map(TCP_TARGET.match, lines) if m)
        if reaches:
            return f"wss://{host}" if public_port in (None, "443") else f"wss://{host}:{public_port}"
    return None


def tailscale_address(port=SERVER_PORT):
    """The Tailscale name answers only through a Funnel to the server's port,
    as the Windows setup checks: with Tailscale merely signed in, the QR code
    carried a name nothing answered on, and the phone couldn't connect even
    at home."""
    for exe in TAILSCALE_PATHS:
        try:
            name = json.loads(ask(exe, "status", "--json"))["Self"]["DNSName"].rstrip(".")
        except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError):
            continue
        if name:
            try:
                status = ask(exe, "funnel", "status")
            except (OSError, subprocess.SubprocessError):
                return None
            return funnel_address(status, name, port)
    return None


def lan_address():
    probe = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        probe.connect(("192.0.2.1", 9))
        return probe.getsockname()[0]
    except OSError:
        return None
    finally:
        probe.close()


def address_parts(address):
    # Check before urlsplit strips tabs and newlines or reads the first
    # part of a bare IPv6 address as a complete host.
    if re.search(r"[\s@%]", address) or address.count("://") > 1:
        return None
    try:
        if "://" not in address and not address.startswith("[") and address.count(":") > 1:
            address = f"[{ipaddress.IPv6Address(address)}]"
        parts = urllib.parse.urlsplit(address if "://" in address else "//" + address)
        if not parts.hostname or parts.scheme not in ("", "ws", "wss"):
            return None
        if parts.port == 0 or parts.netloc.endswith(":") or parts.hostname.isdecimal():
            return None
        # A mistyped scheme such as http//host isn't a computer named http.
        if not parts.scheme and parts.path not in ("", "/"):
            return None
    except ValueError:
        return None
    return parts


def phone_address(address, port=SERVER_PORT):
    if address.lower().startswith("https://"):
        return "wss://" + address[len("https://"):]
    parts = address_parts(address)
    if not parts or parts.scheme == "wss":
        return address
    if parts.port is None and (parts.scheme == "ws" or port != SERVER_PORT) and is_private_host(parts.hostname):
        parts = parts._replace(netloc=f"{parts.netloc}:{port}")
    return parts.geturl().removeprefix("//")


def home_link(address, folder, port=TLS_PORT):
    """A home-network address becomes the encrypted port with the pin of
    this computer's certificate; anything with a real certificate stays,
    and so does everything when the server's encrypted port is off (0)."""
    if not port:
        return address, None
    parts = address_parts(address)
    if not parts or parts.scheme == "wss" or not is_private_host(parts.hostname):
        return address, None
    host = parts.hostname
    cert_path, _ = lan_tls.ensure_certificate(folder)
    shown = f"[{host}]" if ":" in host else host
    return f"wss://{shown}:{port}", lan_tls.certificate_pin(cert_path)


def is_private_host(host):
    name = host.lower()
    if name == "localhost" or name.endswith((".local", ".lan", ".home.arpa", ".ts.net")):
        return True
    try:
        ip = ipaddress.ip_address(name)
    except ValueError:
        return "." not in name and bool(name)
    return any(ip in ipaddress.ip_network(net) for net in PRIVATE_NETWORKS)


@dataclass(frozen=True)
class PairingInstructions:
    message: str
    next_step: str
    show_code: bool = False
    show_qr: bool = False
    funnel: bool = False


def pairing_instructions(address, pin):
    parts = address_parts(address)
    if not parts:
        return PairingInstructions("Ozen cannot pair with this address.", "Check the computer address and make a new QR code.")
    host = parts.hostname
    private = is_private_host(host)
    encrypted = address.lower().startswith("wss://")
    if not encrypted and not private:
        return PairingInstructions("Ozen needs an encrypted address outside the home network.",
                                   "Check the computer address and make a new QR code.")
    funnel = encrypted and not pin and host.endswith(".ts.net")
    if encrypted and not pin and private and not funnel:
        return PairingInstructions("This address is missing the home computer's certificate details.",
                                   "Run setup again to make a new code.")
    scan = ("Scan the QR code with the camera or QR scanner on Android, or with Camera on iPhone or iPad. "
            "Tap the Ozen link. Connect only if the computer name or address matches this page.")
    if not encrypted:
        scan = "Automatic pairing needs an encrypted address."
    manual = "For manual entry, choose Home computer under Transcription engine in Ozen's Settings."
    if pin or not encrypted:
        manual += (" When you type a plain home address, Ozen 0.4.5 or later tries to encrypt the connection "
                   "and asks before connecting without encryption. Earlier versions send sound and the pairing code unencrypted.")
    return PairingInstructions(scan, manual, show_code=True, show_qr=encrypted, funnel=funnel)


def read_code(path):
    with open(path, encoding="utf-8-sig") as f:
        return f.read().strip()


write_private = lan_tls.write_private


def main():
    here = os.path.dirname(os.path.abspath(__file__))
    p = argparse.ArgumentParser(description="Makes the QR code the phone scans to pair with this computer.")
    p.add_argument("--address", help="what the phone connects to, e.g. wss://pc.tailnet.ts.net or 192.168.1.20")
    p.add_argument("--code-file", default=os.path.join(here, "pairing-code"))
    p.add_argument("--out", default=os.path.join(here, "pairing.html"))
    p.add_argument("--no-open", action="store_true")
    p.add_argument("--lan", action="store_true", help="use this computer's address on the home network")
    p.add_argument("--cert-dir", default=DEFAULT_CERT_DIR, help="the server's --cert-dir, where lan-cert.pem is kept")
    p.add_argument("--tls-port", type=int, default=TLS_PORT, help="the server's --tls-port; 0 when it is off")
    p.add_argument("--port", type=int, default=SERVER_PORT, help="the server's --port for manual entry and Tailscale Funnel discovery")
    p.add_argument("--funnel-check", action="store_true",
                   help="only say, by the exit code, whether a Tailscale Funnel reaches --port (0 when one does)")
    args = p.parse_args()
    if args.funnel_check:
        sys.exit(0 if tailscale_address(args.port) else 1)

    address = args.address or (None if args.lan else tailscale_address(args.port))
    discovered_funnel = bool(address and not args.address)
    if not address:
        if "microsoft" in platform.release().lower():
            sys.exit("Your phone may not reach the address inside WSL. Use the Windows installer for home Wi-Fi, "
                     "or give --address an address the phone can reach.")
        address = lan_address()
        if address and not args.lan:
            print(f"No Tailscale Funnel reaches port {args.port} (tailscale funnel --bg {args.port}); this QR code works on "
                  "the home Wi-Fi only.", file=sys.stderr)
    if not address:
        sys.exit("Couldn't work out this computer's address; pass --address wss://... or --address 192.168.1.20")
    address = phone_address(address, args.port)
    code = read_code(args.code_file)
    # Typed by hand, a home address can't carry the pin, and the computer's own
    # certificate is refused without it: the page shows the plain address,
    # which works (and the phone says it isn't encrypted).
    typed = address
    address, pin = home_link(address, args.cert_dir, args.tls_port)
    fields = {"address": address, "code": code}
    if pin:
        fields["pin"] = pin
    link = "ozen://pair?" + urllib.parse.urlencode(fields)

    instructions = pairing_instructions(address, pin)
    internet_note = ""
    if instructions.show_qr and (discovered_funnel or instructions.funnel):
        internet_note = ("<p>This QR code uses the internet address. Both devices need internet access for captions "
                         "from this computer, even on your home Wi-Fi.</p>\n")
    qr = ""
    if instructions.show_qr:
        svg = io.BytesIO()
        qrcode.make(link, image_factory=qrcode.image.svg.SvgPathImage, box_size=12, border=2).save(svg)
        qr = svg.getvalue().decode().replace("<svg ", QR_LABEL, 1)
    code_line = privacy_note = ""
    if instructions.show_code:
        code_line = f"<br>Pairing code: <code>{html.escape(code)}</code>"
        privacy_note = "<p>Anyone with this code can use this computer for captions. Keep it in the family.</p>\n"
    page = f"""<!doctype html><html lang="en"><meta charset="utf-8"><title>Ozen pairing</title>
<style>body{{font:18px system-ui;text-align:center;margin:40px;background:#fff;color:#111}}svg{{width:360px;height:360px}}code{{font-size:16px}}</style>
<h1>Ozen: pair a phone with this computer</h1>
{internet_note}<p>{instructions.message}</p>
{qr}
<p>{instructions.next_step}</p>
<p>Address: <code>{html.escape(typed)}</code>{code_line}</p>
{privacy_note}<p>Ozen on this computer: <code>{html.escape(link_status.server_release())}</code></p>"""
    link_status.write_page(args.out, page, args.cert_dir)
    print(f"Pairing page: {args.out}")
    if address_parts(address):
        print(f"Link: {link}")
    if not args.no_open:
        webbrowser.open("file://" + os.path.abspath(args.out))


if __name__ == "__main__":
    main()
