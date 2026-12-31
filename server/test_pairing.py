import errno
import io
import ipaddress
import json
import os
import re
import runpy
import tempfile
import threading
import unittest
import urllib.parse
from unittest import mock

import lan_tls
import link_status
import pairing

_certificates = tempfile.TemporaryDirectory()
_cert_dir = mock.patch.object(pairing, "DEFAULT_CERT_DIR", _certificates.name)


def setUpModule():
    _cert_dir.start()


def tearDownModule():
    _cert_dir.stop()
    _certificates.cleanup()


class Done:
    def __init__(self, stdout):
        self.stdout = stdout


STATUS = json.dumps({"Self": {"DNSName": "desktop.tail0example.ts.net."}})
FUNNEL_ON = ("# Funnel on:\n#     - https://desktop.tail0example.ts.net\n\n"
             "https://desktop.tail0example.ts.net (Funnel on)\n|-- / proxy http://127.0.0.1:8765\n")


def answers(funnel):
    def run(command, **options):
        if not (options.get("capture_output") and options.get("text")):
            return Done(None)
        return Done(funnel if command[1:] == ["funnel", "status"] else STATUS)
    return run


class TailscaleAddress(unittest.TestCase):
    def test_a_fresh_install_is_found_by_its_full_path(self):
        def run(command, **options):
            if command[0] == "tailscale":
                raise FileNotFoundError("not on PATH yet")
            return answers(FUNNEL_ON)(command, **options)

        with mock.patch("subprocess.run", run):
            self.assertEqual(pairing.tailscale_address(), "wss://desktop.tail0example.ts.net")

    @unittest.skipIf(os.name == "nt", "the stand-in is a shell script")
    def test_a_real_tailscale_on_the_path_is_asked_and_answers(self):
        with tempfile.TemporaryDirectory() as folder:
            fake = os.path.join(folder, "tailscale")
            with open(fake, "w", encoding="utf-8") as f:
                answer = json.dumps({"Self": {"DNSName": "desktop.tail0example.ts.net."}})
                f.write(f"#!/bin/sh\n[ \"$*\" = \"status --json\" ] && echo '{answer}'\n"
                        f"[ \"$*\" = \"funnel status\" ] && printf '{FUNNEL_ON}'\n")
            os.chmod(fake, 0o755)
            with mock.patch.dict("os.environ", {"PATH": folder}):
                self.assertEqual(pairing.tailscale_address(), "wss://desktop.tail0example.ts.net")

    def test_the_full_path_follows_where_windows_keeps_its_programs(self):
        import importlib
        try:
            with mock.patch.dict("os.environ", {"ProgramFiles": "D:\\Apps"}):
                importlib.reload(pairing)
                self.assertEqual(pairing.TAILSCALE_PATHS[1], os.path.join("D:\\Apps", "Tailscale", "tailscale.exe"))
        finally:
            importlib.reload(pairing)

    def test_tailscale_without_a_funnel_to_ozen_gives_no_address(self):
        for funnel in ("No serve config\n", "", FUNNEL_ON.replace("127.0.0.1:8765", "127.0.0.1:3000"),
                       FUNNEL_ON.replace("(Funnel on)", "(tailnet only)"),
                       FUNNEL_ON.replace("127.0.0.1:8765", "127.0.0.1:87650")):
            with mock.patch("subprocess.run", answers(funnel)):
                self.assertIsNone(pairing.tailscale_address(), funnel)

    def test_a_funnel_to_ozen_by_name_counts_too(self):
        with mock.patch("subprocess.run", answers(FUNNEL_ON.replace("127.0.0.1", "localhost"))):
            self.assertEqual(pairing.tailscale_address(), "wss://desktop.tail0example.ts.net")

    def test_a_funnel_to_a_server_on_another_port_counts_for_that_port(self):
        funnel = FUNNEL_ON.replace("127.0.0.1:8765", "127.0.0.1:9000")
        with mock.patch("subprocess.run", answers(funnel)):
            self.assertEqual(pairing.tailscale_address(port=9000), "wss://desktop.tail0example.ts.net")
            self.assertIsNone(pairing.tailscale_address())

    def test_a_funnel_that_reaches_ozen_only_on_a_path_gives_no_address(self):
        for mount in ("/ozen", "/ozen/"):
            with mock.patch("subprocess.run", answers(FUNNEL_ON.replace("|-- / proxy", f"|-- {mount} proxy"))):
                self.assertIsNone(pairing.tailscale_address(), mount)

    def test_the_root_of_a_funnel_with_other_paths_still_counts(self):
        funnel = FUNNEL_ON.replace("|-- / proxy http://127.0.0.1:8765",
                                   "|-- /      proxy http://127.0.0.1:8765\n|-- /files path /srv/files")
        with mock.patch("subprocess.run", answers(funnel)):
            self.assertEqual(pairing.tailscale_address(), "wss://desktop.tail0example.ts.net")

    def test_a_public_port_to_another_service_and_a_tailnet_only_port_to_ozen_gives_no_address(self):
        funnel = ("https://desktop.tail0example.ts.net (Funnel on)\n|-- / proxy http://127.0.0.1:3000\n\n"
                  "https://desktop.tail0example.ts.net:8443 (tailnet only)\n|-- / proxy http://127.0.0.1:8765\n")
        with mock.patch("subprocess.run", answers(funnel)):
            self.assertIsNone(pairing.tailscale_address())

    def test_the_address_is_the_public_port_that_reaches_ozen(self):
        funnel = ("https://desktop.tail0example.ts.net (Funnel on)\n|-- / proxy http://127.0.0.1:3000\n\n"
                  "https://desktop.tail0example.ts.net:8443 (Funnel on)\n|-- / proxy http://127.0.0.1:8765\n")
        with mock.patch("subprocess.run", answers(funnel)):
            self.assertEqual(pairing.tailscale_address(), "wss://desktop.tail0example.ts.net:8443")

    def test_a_tcp_funnel_that_ends_the_encryption_and_reaches_ozen_counts(self):
        funnel = ("|-- tcp://desktop.tail0example.ts.net:443 (TLS terminated, Funnel on)\n"
                  "|-- tcp://100.64.0.7:443\n|--> tcp://localhost:8765\n")
        with mock.patch("subprocess.run", answers(funnel)):
            self.assertEqual(pairing.tailscale_address(), "wss://desktop.tail0example.ts.net")
        for passed_on in (funnel.replace("TLS terminated", "TLS over TCP"), funnel.replace("Funnel on", "tailnet only")):
            with mock.patch("subprocess.run", answers(passed_on)):
                self.assertIsNone(pairing.tailscale_address(), passed_on)

    def test_no_tailscale_anywhere_gives_no_address(self):
        def run(command, **_):
            raise FileNotFoundError(command[0])

        with mock.patch("subprocess.run", run):
            self.assertIsNone(pairing.tailscale_address())


class LanAddress(unittest.TestCase):
    def find(self, reachable=True):
        probes = []

        class Probe:
            def __init__(self, *args):
                self.peer, self.closed = None, False
                probes.append(self)

            def connect(self, peer):
                if not reachable:
                    raise OSError("network is unreachable")
                self.peer = peer

            def getsockname(self):
                return ("192.168.1.20", 50000) if self.peer else ("0.0.0.0", 0)

            def close(self):
                self.closed = True

        with mock.patch.object(pairing.socket, "socket", Probe):
            return pairing.lan_address(), probes

    def test_the_home_address_is_the_one_a_probe_to_a_documentation_address_leaves_from(self):
        address, probes = self.find()
        self.assertEqual(address, "192.168.1.20")
        self.assertTrue(probes[0].closed)
        self.assertIn(ipaddress.ip_address(probes[0].peer[0]), ipaddress.ip_network("192.0.2.0/24"))

    def test_no_network_gives_no_address_and_still_closes_the_probe(self):
        address, probes = self.find(reachable=False)
        self.assertIsNone(address)
        self.assertTrue(probes[0].closed)


class PhoneAddress(unittest.TestCase):
    def test_the_funnel_https_address_becomes_wss(self):
        self.assertEqual(pairing.phone_address("https://pc.tail0example.ts.net"), "wss://pc.tail0example.ts.net")
        self.assertEqual(pairing.phone_address("HTTPS://pc.tail0example.ts.net"), "wss://pc.tail0example.ts.net")

    def test_a_plain_home_url_uses_the_server_port_instead_of_the_browser_default(self):
        self.assertEqual(pairing.phone_address("ws://pc.local"), "ws://pc.local:8765")
        self.assertEqual(pairing.phone_address("ws://pc.local:8080"), "ws://pc.local:8080")
        self.assertEqual(pairing.phone_address("wss://pc.example/captions"), "wss://pc.example/captions")

    def test_other_addresses_are_left_alone(self):
        for address in ["wss://pc.tail0example.ts.net", "192.168.1.20", "ws://100.64.0.7:8765"]:
            self.assertEqual(pairing.phone_address(address), address)


class PairingPage(unittest.TestCase):
    def setUp(self):
        self.umask = os.umask(0o022)

    def tearDown(self):
        os.umask(self.umask)

    def make_page(self, folder, address="192.168.1.20", *options):
        code = os.path.join(folder, "pairing-code")
        with open(code, "w", encoding="utf-8") as f:
            f.write("example-code-123\n")
        out = os.path.join(folder, "pairing.html")
        argv = ["pairing.py", "--address", address, "--code-file", code, "--out", out, "--no-open", *options]
        with mock.patch("sys.argv", argv), mock.patch("sys.stdout", io.StringIO()):
            pairing.main()
        return out

    def test_the_home_page_offers_scanning_on_both_phones_before_warning_about_manual_entry(self):
        with tempfile.TemporaryDirectory() as folder:
            with open(self.make_page(folder), encoding="utf-8") as f:
                page = f.read()
        start = page.index("Scan the QR code")
        square = page.index("<svg")
        self.assertLess(start, square)
        self.assertIn("camera or QR scanner on Android", page[start:square])
        self.assertIn("Camera on iPhone or iPad", page[start:square])
        self.assertIn("matches this page", page[start:square])
        self.assertLess(square, page.index("sends sound and the pairing code without encryption"))
        self.assertLess(page.index("without encryption"), page.index("Address: <code>"))

    def test_the_page_does_not_call_an_encrypted_internet_address_plain(self):
        with tempfile.TemporaryDirectory() as folder:
            with open(self.make_page(folder, "wss://pc.tail0example.ts.net"), encoding="utf-8") as f:
                page = f.read()
        self.assertIn("Scan the QR code", page)
        self.assertNotIn("without encryption", page)

    def test_the_page_does_not_recommend_scanning_a_link_the_phone_will_refuse(self):
        for options, reason, manual_entry in [
            (("192.168.1.20", "--tls-port", "0"), "needs an encrypted address", True),
            (("wss://192.168.1.20:8766",), "missing the home computer's certificate details", False),
            (("ws://203.0.113.9:8765",), "needs an encrypted address outside the home network", False),
            (("wss://user@pc.example",), "cannot pair with this address", False),
            (("home pc.local",), "cannot pair with this address", False),
            (("http//192.168.1.20",), "cannot pair with this address", False),
            (("3405803785",), "cannot pair with this address", False),
            (("ws://home\tpc.local",), "cannot pair with this address", False),
            (("wss://home pc.example",), "cannot pair with this address", False),
            (("192.168.1.20:wrong",), "cannot pair with this address", False),
        ]:
            with self.subTest(options=options), tempfile.TemporaryDirectory() as folder:
                with open(self.make_page(folder, *options), encoding="utf-8") as f:
                    page = f.read()
                self.assertIn(reason, page)
                self.assertNotIn("Scan the QR code", page)
                self.assertNotIn("<svg", page)
                if manual_entry:
                    self.assertIn("For manual entry", page)
                    self.assertIn("without encryption", page)
                    self.assertIn("Pairing code: <code>example-code-123</code>", page)
                else:
                    self.assertNotIn("example-code-123", page)
                    self.assertNotIn("Anyone with this code", page)

    def test_the_address_to_type_is_the_plain_one_that_works_without_the_pin(self):
        with tempfile.TemporaryDirectory() as folder:
            with open(self.make_page(folder), encoding="utf-8") as f:
                page = f.read()
        self.assertIn("Address: <code>192.168.1.20</code>", page)
        self.assertNotIn("<code>wss://", page)

    def test_the_page_says_which_release_the_computer_runs(self):
        with tempfile.TemporaryDirectory() as folder:
            with mock.patch.object(link_status, "server_release", lambda *a: "v0.4.130"), \
                    open(self.make_page(folder), encoding="utf-8") as f:
                page = f.read()
        self.assertIn("Ozen on this computer: <code>v0.4.130</code>", page)

    def test_the_page_holding_the_code_is_readable_only_by_its_owner(self):
        with tempfile.TemporaryDirectory() as folder:
            out = self.make_page(folder)
            self.assertEqual(os.stat(out).st_mode & 0o777, 0o600)
            with open(out, encoding="utf-8") as f:
                self.assertIn("example-code-123", f.read())

    def test_a_page_an_older_version_left_readable_is_closed(self):
        with tempfile.TemporaryDirectory() as folder:
            out = os.path.join(folder, "pairing.html")
            with open(out, "w", encoding="utf-8") as f:
                f.write("old page")
            os.chmod(out, 0o644)
            self.make_page(folder)
            self.assertEqual(os.stat(out).st_mode & 0o777, 0o600)

    def test_the_page_shows_a_code_the_camera_can_scan(self):
        with tempfile.TemporaryDirectory() as folder:
            with open(self.make_page(folder), encoding="utf-8") as f:
                page = f.read()
            self.assertIn("<svg", page)
            self.assertIn("<path", page)

    def test_running_the_file_makes_the_page(self):
        with tempfile.TemporaryDirectory() as folder:
            code = os.path.join(folder, "pairing-code")
            with open(code, "w", encoding="utf-8") as f:
                f.write("example-code-123\n")
            out = os.path.join(folder, "pairing.html")
            argv = ["pairing.py", "--address", "192.168.1.20", "--code-file", code, "--out", out, "--no-open", "--cert-dir", folder]
            with mock.patch("sys.argv", argv), mock.patch("sys.stdout", io.StringIO()):
                runpy.run_path(pairing.__file__, run_name="__main__")
            self.assertTrue(os.path.exists(out))

    def test_the_page_carries_the_funnel_to_the_servers_own_port(self):
        with tempfile.TemporaryDirectory() as folder:
            code = os.path.join(folder, "pairing-code")
            with open(code, "w", encoding="utf-8") as f:
                f.write("example-code-123\n")
            out = os.path.join(folder, "pairing.html")
            argv = ["pairing.py", "--port", "9000", "--code-file", code, "--out", out, "--no-open", "--cert-dir", folder]
            printed = io.StringIO()
            funnel = answers(FUNNEL_ON.replace("127.0.0.1:8765", "127.0.0.1:9000"))
            with mock.patch("sys.argv", argv), mock.patch("sys.stdout", printed), mock.patch("subprocess.run", funnel):
                pairing.main()
            self.assertIn(urllib.parse.quote("wss://desktop.tail0example.ts.net", safe=""), printed.getvalue())

    def test_a_page_whose_permissions_cannot_be_changed_is_still_made(self):
        with tempfile.TemporaryDirectory() as folder, mock.patch("os.chmod", side_effect=PermissionError("locked")):
            out = self.make_page(folder)
            with open(out, encoding="utf-8") as f:
                self.assertIn("example-code-123", f.read())
            self.assertEqual(os.stat(out).st_mode & 0o777, 0o600)


class FunnelCheck(unittest.TestCase):
    """The Windows setup asks pairing.py whether a Funnel reaches the
    server, so it offers the away-from-home address only when the QR code
    would carry one."""

    def check(self, funnel, *extra):
        with mock.patch("sys.argv", ["pairing.py", "--funnel-check", *extra]), \
                mock.patch("subprocess.run", answers(funnel)), self.assertRaises(SystemExit) as done:
            pairing.main()
        return done.exception.code

    def test_it_succeeds_only_when_the_qr_code_would_carry_the_funnel(self):
        self.assertIn(self.check(FUNNEL_ON), (0, None))
        loose = ("https://desktop.tail0example.ts.net (Funnel on)\n|-- / proxy http://127.0.0.1:3000\n"
                 "https://desktop.tail0example.ts.net:8443 (tailnet only)\n|-- / proxy http://127.0.0.1:8765\n")
        for funnel in (loose, FUNNEL_ON.replace("|-- / proxy", "|-- /ozen proxy"), "No serve config\n"):
            self.assertEqual(self.check(funnel), 1, funnel)

    def test_it_asks_about_the_servers_own_port(self):
        funnel = FUNNEL_ON.replace("127.0.0.1:8765", "127.0.0.1:9000")
        self.assertEqual(self.check(funnel), 1)
        self.assertIn(self.check(funnel, "--port", "9000"), (0, None))

    def test_windows_explains_the_internet_requirement_before_asking_for_away_access(self):
        with open(os.path.join(os.path.dirname(os.path.abspath(pairing.__file__)), "setup-windows.ps1"),
                  encoding="utf-8") as f:
            setup = f.read()
        prompt = re.search(r"if \(-not \$awayReady -and \(Ask \((.*?)\)\)\) \{", setup, re.S)
        self.assertIsNotNone(prompt)
        question = "".join(re.findall(r'"([^"]*)"', prompt.group(1)))
        self.assertIn("internet access for captions from this computer, even on your home Wi-Fi", question)
        self.assertIn("Choose No", question)

    def test_the_windows_setup_asks_pairing_py_about_the_port_it_funnels(self):
        with open(os.path.join(os.path.dirname(os.path.abspath(pairing.__file__)), "setup-windows.ps1"),
                  encoding="utf-8") as f:
            setup = f.read()
        body = re.search(r"function FunnelIsOn \{(.*?)\n\}", setup, re.S).group(1)
        self.assertIn("'pairing.py') --funnel-check --port $ServerPort", body)
        self.assertNotIn("funnel status", body)
        self.assertIn("RunTailscale @('funnel', '--bg', \"$ServerPort\")", setup)
        self.assertIn("$ServerPort = 8765", setup)
        self.assertEqual(pairing.SERVER_PORT, 8765)


class PairingLink(unittest.TestCase):
    def test_the_link_is_one_the_phones_pairing_rule_accepts_with_this_address_and_code(self):
        here = os.path.dirname(os.path.abspath(__file__))
        with open(os.path.join(here, "..", "Sources", "OzenKit", "HomeServer.swift"), encoding="utf-8") as f:
            swift = f.read()
        scheme = re.search(r'public static let scheme = "(\w+)"', swift).group(1)
        host = re.search(r'parts\.host = "(\w+)"', swift).group(1)
        with tempfile.TemporaryDirectory() as folder:
            code = os.path.join(folder, "pairing-code")
            with open(code, "w", encoding="utf-8") as f:
                f.write("example-code-123\n")
            argv = ["pairing.py", "--address", "wss://pc.tail0example.ts.net", "--code-file", code,
                    "--out", os.path.join(folder, "pairing.html"), "--no-open"]
            out = io.StringIO()
            with mock.patch("sys.argv", argv), mock.patch("sys.stdout", out):
                pairing.main()
        link = urllib.parse.urlsplit(out.getvalue().split("Link: ")[1].strip())
        self.assertEqual((link.scheme, link.netloc), (scheme, host))
        self.assertEqual(urllib.parse.parse_qs(link.query),
                         {"address": ["wss://pc.tail0example.ts.net"], "code": ["example-code-123"]})


class AddressChoice(unittest.TestCase):
    def run_main(self, folder, extra, tailscale, lan, open_page=False):
        code = os.path.join(folder, "pairing-code")
        with open(code, "w", encoding="utf-8") as f:
            f.write("example-code-123\n")
        argv = ["pairing.py", "--code-file", code, "--out", os.path.join(folder, "pairing.html")] \
            + ([] if open_page else ["--no-open"]) + extra
        out, err = io.StringIO(), io.StringIO()
        asked = mock.Mock(return_value=tailscale)
        self.opened = mock.Mock()
        with mock.patch("sys.argv", argv), mock.patch("sys.stdout", out), mock.patch("sys.stderr", err), \
                mock.patch.object(pairing, "tailscale_address", asked), \
                mock.patch.object(pairing, "lan_address", return_value=lan), \
                mock.patch.object(pairing.webbrowser, "open", self.opened):
            pairing.main()
        return out.getvalue(), err.getvalue(), asked.called

    def test_the_page_opens_in_the_browser_unless_told_not_to(self):
        with tempfile.TemporaryDirectory() as folder:
            self.run_main(folder, [], "wss://pc.tail0example.ts.net", None, open_page=True)
            page = "file://" + os.path.abspath(os.path.join(folder, "pairing.html"))
            self.opened.assert_called_once_with(page)
            self.run_main(folder, [], "wss://pc.tail0example.ts.net", None)
            self.opened.assert_not_called()

    def test_the_pairing_page_warns_only_when_setup_chooses_the_internet_address(self):
        remote = "wss://pc.tail0example.ts.net"
        home = "192.168.1.20"
        warning = "internet access for captions from this computer, even on your home Wi-Fi"
        for extra, funnel, uses_internet in [
            ([], remote, True),
            ([], None, False),
            (["--lan"], remote, False),
            (["--address", home], remote, False),
            (["--address", remote], None, True),
            (["--address", "HTTPS://PC.tail0example.TS.NET:8443"], None, True),
            (["--address", "ws://pc.tail0example.ts.net"], None, False),
        ]:
            with self.subTest(extra=extra, funnel=funnel), tempfile.TemporaryDirectory() as folder:
                _, _, asked = self.run_main(folder, extra, funnel, home)
                if "--address" in extra:
                    self.assertFalse(asked)
                with open(os.path.join(folder, "pairing.html"), encoding="utf-8") as f:
                    page = f.read()
                if uses_internet:
                    self.assertIn(warning, page[:page.index("<svg")])
                else:
                    self.assertNotIn(warning, page)

    def test_the_tailscale_address_is_used_when_there_is_one(self):
        with tempfile.TemporaryDirectory() as folder:
            out, err, _ = self.run_main(folder, [], "wss://pc.tail0example.ts.net", "192.168.1.20")
            self.assertIn("address=wss%3A%2F%2Fpc.tail0example.ts.net", out)
            self.assertEqual(err, "")

    @mock.patch("platform.release", return_value="5.15.153.1-microsoft-standard-WSL2")
    def test_wsl_does_not_offer_its_private_address_to_the_phone(self, _):
        for extra in ([], ["--lan"]):
            with self.subTest(extra=extra), tempfile.TemporaryDirectory() as folder:
                with self.assertRaisesRegex(SystemExit, "WSL.*Windows"):
                    self.run_main(folder, extra, None, "172.28.45.2", open_page=True)
                self.opened.assert_not_called()
                self.assertFalse(os.path.exists(os.path.join(folder, "pairing.html")))

    @mock.patch("platform.release", return_value="4.4.0-Microsoft")
    def test_wsl_keeps_a_funnel_or_an_address_given_by_hand(self, _):
        remote = "wss://pc.tail0example.ts.net"
        with tempfile.TemporaryDirectory() as folder:
            out, _, _ = self.run_main(folder, [], remote, "172.28.45.2")
            self.assertIn("pc.tail0example.ts.net", out)
            out, _, _ = self.run_main(folder, ["--address", "192.168.1.20"], None, "172.28.45.2")
            self.assertIn("192.168.1.20", out)

    def test_without_tailscale_the_home_address_is_used_and_said_to_work_at_home_only(self):
        with tempfile.TemporaryDirectory() as folder:
            out, err, _ = self.run_main(folder, [], None, "192.168.1.20")
            self.assertIn("address=wss%3A%2F%2F192.168.1.20%3A8766", out)
            self.assertIn("home Wi-Fi only", err)

    def test_with_no_address_at_all_it_stops_and_says_how_to_give_one(self):
        with tempfile.TemporaryDirectory() as folder:
            with self.assertRaises(SystemExit) as stopped:
                self.run_main(folder, [], None, None)
            self.assertIn("--address", str(stopped.exception.code))
            self.assertFalse(os.path.exists(os.path.join(folder, "pairing.html")))

    def test_a_discovered_home_address_includes_the_custom_port_for_manual_entry_only(self):
        for extra in (["--lan"], []):
            with self.subTest(extra=extra), tempfile.TemporaryDirectory() as folder:
                out, _, _ = self.run_main(folder, extra + ["--port", "9000", "--tls-port", "9443"], None, "192.168.1.20")
                with open(os.path.join(folder, "pairing.html"), encoding="utf-8") as page:
                    self.assertIn("Address: <code>192.168.1.20:9000</code>", page.read())
                self.assertIn("address=wss%3A%2F%2F192.168.1.20%3A9443", out)

    def test_manual_home_hosts_use_the_server_port_and_scan_on_the_encrypted_port(self):
        for supplied, typed, host in [
            ("192.168.1.20", "192.168.1.20:9000", "192.168.1.20"),
            ("ws://pc.local", "ws://pc.local:9000", "pc.local"),
            ("fd00::5", "[fd00::5]:9000", "[fd00::5]"),
            ("[fd00::5]:8000", "[fd00::5]:8000", "[fd00::5]"),
        ]:
            with self.subTest(address=supplied), tempfile.TemporaryDirectory() as folder:
                extra = ["--address", supplied, "--port", "9000", "--tls-port", "9443"]
                out, _, _ = self.run_main(folder, extra, None, None)
                with open(os.path.join(folder, "pairing.html"), encoding="utf-8") as page:
                    self.assertIn(f"Address: <code>{typed}</code>", page.read())
                query = urllib.parse.parse_qs(urllib.parse.urlsplit(out.split("Link: ")[1].strip()).query)
                self.assertEqual(query["address"], [f"wss://{host}:9443"])
                self.assertEqual(query["pin"], [lan_tls.certificate_pin(os.path.join(_certificates.name, "lan-cert.pem"))])

    def test_bare_ipv6_with_encryption_off_keeps_the_manual_port_without_a_qr_code(self):
        with tempfile.TemporaryDirectory() as folder:
            extra = ["--address", "fd00::5", "--port", "9000", "--tls-port", "0"]
            self.run_main(folder, extra, None, None)
            with open(os.path.join(folder, "pairing.html"), encoding="utf-8") as page:
                body = page.read()
            self.assertIn("Address: <code>[fd00::5]:9000</code>", body)
            self.assertIn("without encryption", body)
            self.assertNotIn("<svg", body)

    def test_an_explicit_address_keeps_its_own_port(self):
        with tempfile.TemporaryDirectory() as folder:
            self.run_main(folder, ["--address", "192.168.1.20:8000", "--port", "9000"], None, None)
            with open(os.path.join(folder, "pairing.html"), encoding="utf-8") as page:
                self.assertIn("Address: <code>192.168.1.20:8000</code>", page.read())

    def test_lan_asks_only_for_the_home_address(self):
        with tempfile.TemporaryDirectory() as folder:
            out, err, asked_tailscale = self.run_main(folder, ["--lan"], "wss://pc.tail0example.ts.net", "192.168.1.20")
            self.assertIn("address=wss%3A%2F%2F192.168.1.20%3A8766", out)
            self.assertFalse(asked_tailscale)
            self.assertEqual(err, "")


class EncryptedHomeLink(unittest.TestCase):
    def link(self, folder, address, *more, cert_dir=None):
        code = os.path.join(folder, "pairing-code")
        with open(code, "w", encoding="utf-8") as f:
            f.write("example-code-123\n")
        argv = ["pairing.py", "--address", address, "--code-file", code,
                "--out", os.path.join(folder, "pairing.html"), "--no-open", "--cert-dir", cert_dir or folder, *more]
        out = io.StringIO()
        with mock.patch("sys.argv", argv), mock.patch("sys.stdout", out):
            pairing.main()
        return urllib.parse.parse_qs(urllib.parse.urlsplit(out.getvalue().split("Link: ")[1].strip()).query)

    def test_a_home_network_address_becomes_wss_on_8766_with_the_pin_of_the_served_certificate(self):
        for address in ["192.168.1.20", "192.168.1.20:8765", "ws://192.168.1.20:8765", "grandma-pc", "ws://pc.local:8765"]:
            with tempfile.TemporaryDirectory() as folder:
                query = self.link(folder, address)
                host = address.replace("ws://", "").split(":")[0]
                pin = lan_tls.certificate_pin(os.path.join(folder, "lan-cert.pem"))
            self.assertEqual(query, {"address": [f"wss://{host}:8766"], "code": ["example-code-123"], "pin": [pin]}, address)

    def test_the_link_text_orders_address_then_code_then_pin(self):
        with tempfile.TemporaryDirectory() as folder:
            code = os.path.join(folder, "pairing-code")
            with open(code, "w", encoding="utf-8") as f:
                f.write("example-code-123\n")
            argv = ["pairing.py", "--address", "192.168.1.20", "--code-file", code,
                    "--out", os.path.join(folder, "pairing.html"), "--no-open", "--cert-dir", folder]
            out = io.StringIO()
            with mock.patch("sys.argv", argv), mock.patch("sys.stdout", out):
                pairing.main()
        link = out.getvalue().split("Link: ")[1].strip()
        self.assertRegex(link, r"^ozen://pair\?address=wss%3A%2F%2F192\.168\.1\.20%3A8766&code=example-code-123&pin=[A-Za-z0-9_-]{43}$")

    def test_a_wss_address_gets_no_pin_and_no_certificate(self):
        for address in ["wss://pc.tail0example.ts.net", "https://pc.tail0example.ts.net", "wss://192.168.1.20:9000"]:
            with tempfile.TemporaryDirectory() as folder:
                query = self.link(folder, address)
                self.assertNotIn("pin", query, address)
                self.assertEqual(os.listdir(folder).count("lan-cert.pem"), 0, address)
        self.assertEqual(query["address"], ["wss://192.168.1.20:9000"])

    def test_a_custom_home_port_leaves_public_and_funnel_addresses_alone(self):
        for supplied, expected in [
            ("wss://pc.example", "wss://pc.example"),
            ("https://pc.tail0example.ts.net:8443", "wss://pc.tail0example.ts.net:8443"),
            ("wss://pc.tail0example.ts.net", "wss://pc.tail0example.ts.net"),
            ("ws://203.0.113.9", "ws://203.0.113.9"),
        ]:
            with self.subTest(address=supplied), tempfile.TemporaryDirectory() as folder:
                query = self.link(folder, supplied, "--port", "9000", "--tls-port", "9443")
                self.assertEqual(query["address"], [expected])
                self.assertNotIn("pin", query)

    def test_the_link_follows_the_servers_tls_port_and_stays_plain_when_it_is_off(self):
        with tempfile.TemporaryDirectory() as folder:
            query = self.link(folder, "192.168.1.20", "--tls-port", "9443")
            pin = lan_tls.certificate_pin(os.path.join(folder, "lan-cert.pem"))
        self.assertEqual(query, {"address": ["wss://192.168.1.20:9443"], "code": ["example-code-123"], "pin": [pin]})
        with tempfile.TemporaryDirectory() as folder:
            query = self.link(folder, "192.168.1.20", "--tls-port", "0")
            self.assertNotIn("lan-cert.pem", os.listdir(folder))
        self.assertEqual(query, {"address": ["192.168.1.20"], "code": ["example-code-123"]})

    def test_the_pin_is_of_the_certificate_in_the_servers_folder_not_beside_the_code_file(self):
        with tempfile.TemporaryDirectory() as codes, tempfile.TemporaryDirectory() as server:
            query = self.link(codes, "192.168.1.20", cert_dir=server)
            self.assertNotIn("lan-cert.pem", os.listdir(codes))
            self.assertEqual(query["pin"], [lan_tls.certificate_pin(os.path.join(server, "lan-cert.pem"))])

    def test_a_plain_address_out_on_the_internet_is_left_alone(self):
        with tempfile.TemporaryDirectory() as folder:
            query = self.link(folder, "ws://203.0.113.9:8765")
        self.assertEqual(query, {"address": ["ws://203.0.113.9:8765"], "code": ["example-code-123"]})


class CodeFile(unittest.TestCase):
    def test_a_code_saved_again_by_notepad_loses_its_byte_order_mark(self):
        with tempfile.TemporaryDirectory() as folder:
            path = os.path.join(folder, "pairing-code")
            with open(path, "w", encoding="utf-8-sig", newline="") as f:
                f.write("example-code-123\r\n")
            self.assertEqual(pairing.read_code(path), "example-code-123")


class EncryptedLinkProblem(unittest.TestCase):
    def make_page(self, folder):
        code = os.path.join(folder, "code")
        with open(code, "w", encoding="utf-8") as f:
            f.write("a-code")
        out = os.path.join(folder, "pairing.html")
        argv = ["pairing.py", "--address", "192.168.1.20", "--code-file", code, "--out", out, "--no-open",
                "--cert-dir", folder]
        with mock.patch("sys.argv", argv), mock.patch("sys.stdout", io.StringIO()):
            runpy.run_path(pairing.__file__, run_name="__main__")
        with open(out, encoding="utf-8") as f:
            return f.read()

    def test_the_page_says_why_the_encrypted_connection_could_not_start(self):
        with tempfile.TemporaryDirectory() as folder:
            link_status.record(folder, OSError(errno.EADDRINUSE, "in use"), 8766)
            page = self.make_page(folder)
        self.assertIn("The encrypted connection couldn&#x27;t start: another program is already using port 8766", page)
        self.assertIn("Phones paired to it can&#x27;t connect until this is fixed", page)

    def test_a_screen_reader_gets_the_language_the_code_and_each_problem(self):
        with tempfile.TemporaryDirectory() as folder:
            link_status.record(folder, OSError(errno.EADDRINUSE, "in use"), 8766)
            link_status.record_problem(folder, "A phone gave the wrong pairing code.", "pairing-code")
            page = self.make_page(folder)
        self.assertIn('<html lang="en">', page)
        self.assertRegex(page, r'<svg[^>]*role="img"[^>]*aria-label="[^"]+"')
        self.assertEqual(page.count('role="alert"'), 2)

    def test_the_page_has_no_warning_when_the_encrypted_connection_is_fine(self):
        with tempfile.TemporaryDirectory() as folder:
            self.assertNotIn("couldn", self.make_page(folder))

    def test_a_page_made_earlier_gets_the_warning_and_loses_it_when_fixed(self):
        with tempfile.TemporaryDirectory() as folder:
            page_path = os.path.join(folder, "pairing.html")
            before = self.make_page(folder)
            link_status.record(folder, ImportError("cryptography"), 8766)
            with open(page_path, encoding="utf-8") as f:
                self.assertIn("library is missing", f.read())
            link_status.clear(folder)
            with open(page_path, encoding="utf-8") as f:
                self.assertEqual(before, f.read())


class PageWritesDoNotCollide(unittest.TestCase):
    def page(self, code):
        return f"<h1>Ozen</h1>\n<p>QR {code}</p>\n<p>end</p>"

    def read(self, path):
        with open(path, encoding="utf-8") as f:
            return f.read()

    def test_a_page_written_between_a_refresh_read_and_its_write_is_not_overwritten(self):
        with tempfile.TemporaryDirectory() as folder:
            path = os.path.join(folder, "pairing.html")
            link_status.write_page(path, self.page("old"), folder)
            with open(os.path.join(folder, link_status.LAST_FILE), "w", encoding="utf-8") as f:
                f.write("phone\nA phone was turned away.\n")
            writer = threading.Thread(target=link_status.write_page, args=(path, self.page("new"), folder))
            real = link_status.put_block
            started = []

            def slow(page, notice):
                if not started:
                    started.append(True)
                    writer.start()
                    writer.join(0.3)
                return real(page, notice)

            with mock.patch.object(link_status, "put_block", slow):
                link_status.refresh_page(folder)
            writer.join(10)
            shown = self.read(path)
            self.assertIn("QR new", shown)
            self.assertNotIn("QR old", shown)
            self.assertIn("A phone was turned away.", shown)

    def test_a_reader_never_sees_a_partial_page_while_two_writers_take_turns(self):
        with tempfile.TemporaryDirectory() as folder:
            path = os.path.join(folder, "pairing.html")
            link_status.write_page(path, self.page("0"), folder)
            stop = threading.Event()
            seen = []

            def read():
                while not stop.is_set():
                    text = self.read(path)
                    if not text.endswith("<p>end</p>") or "<h1>" not in text:
                        seen.append(text)

            def problems():
                for i in range(150):
                    link_status.record_problem(folder, f"problem {i}", "phone")
                    link_status.clear_problem(folder, "phone")

            reader, noisy = threading.Thread(target=read), threading.Thread(target=problems)
            reader.start()
            noisy.start()
            for i in range(1, 150):
                link_status.write_page(path, self.page(str(i)), folder)
            noisy.join()
            stop.set()
            reader.join()
            self.assertEqual(seen, [])
            self.assertIn("QR 149<", self.read(path) + "<")
            self.assertNotIn("problem", self.read(path))

    def test_a_failed_write_leaves_the_old_page_and_no_scraps(self):
        with tempfile.TemporaryDirectory() as folder:
            path = os.path.join(folder, "pairing.html")
            link_status.write_page(path, self.page("old"), folder)
            with mock.patch.object(link_status.os, "replace", side_effect=OSError("disk full")):
                with self.assertRaises(OSError):
                    link_status.write_page(path, self.page("new"), folder)
            self.assertIn("QR old", self.read(path))
            self.assertEqual(sorted(os.listdir(folder)), ["pairing.html"])


if __name__ == "__main__":
    unittest.main()
