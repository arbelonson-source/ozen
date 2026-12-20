import contextlib
import csv
import importlib.util
import http.server
import io
import re
import sys
import tempfile
import threading
import unittest
import urllib.error
import urllib.request
from pathlib import Path
from unittest import mock

import numpy

HERE = Path(__file__).parent
sys.path.insert(0, str(HERE))
LICENCES = {"CC0", "Public domain", "CC BY 4.0", "CC BY-SA 3.0", "CC BY-SA 4.0", "CC BY-SA 3.0 au"}
HOSTS = ("https://upload.wikimedia.org/",)


def load(name, file):
    spec = importlib.util.spec_from_file_location(name, HERE / file)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def rows():
    with open(HERE / "siren-set.tsv") as handle:
        return list(csv.DictReader(handle, delimiter="\t"))


def refused(code):
    return urllib.error.HTTPError("https://example.invalid", code, "refused", {}, None)


class ManifestTest(unittest.TestCase):
    def test_every_recording_has_a_free_licence_a_source_page_and_a_checksum(self):
        found = rows()
        self.assertGreaterEqual(len(found), 10)
        for row in found:
            self.assertIn(row["licence"], LICENCES, row["stem"])
            self.assertTrue(row["url"].startswith(HOSTS), row["stem"])
            self.assertTrue(row["page"].startswith("https://commons.wikimedia.org/wiki/"), row["stem"])
            self.assertTrue(row["author"] and row["title"], row["stem"])
            self.assertRegex(row["sha256"], r"^[0-9a-f]{64}$")
            self.assertTrue(row["licence_url"] or row["licence"] == "Public domain", row["stem"])

    def test_names_are_unique_and_do_not_clash_with_the_alarm_set(self):
        stems = [row["stem"] for row in rows()]
        self.assertEqual(len(stems), len(set(stems)))
        with open(HERE / "alarm-set.tsv") as handle:
            used = {line.split("\t")[0][:-4] for line in handle}
        self.assertFalse(used & set(stems))
        for stem in stems:
            self.assertRegex(stem, r"^[a-z0-9-]+$")


class FetchTest(unittest.TestCase):
    def test_a_throttled_download_waits_a_minute_longer_each_time_and_tries_again(self):
        fetch = load("fetch_siren_set", "fetch-siren-set.py")
        with mock.patch.object(fetch.fsd50k, "fetch", side_effect=[refused(429), refused(429), b"sound"]) as inner, mock.patch("time.sleep") as slept:
            self.assertEqual(b"sound", fetch.download("https://example.invalid/a.ogg"))
        self.assertEqual([mock.call(60), mock.call(120)], slept.call_args_list)
        self.assertEqual(3, inner.call_count)

    def test_a_download_throttled_every_time_gives_up_after_seven_tries(self):
        fetch = load("fetch_siren_set", "fetch-siren-set.py")
        with mock.patch.object(fetch.fsd50k, "fetch", side_effect=refused(429)) as inner, mock.patch("time.sleep") as slept:
            with self.assertRaises(urllib.error.HTTPError):
                fetch.download("https://example.invalid/a.ogg")
        self.assertEqual(7, inner.call_count)
        self.assertEqual([mock.call(60 * n) for n in range(1, 7)], slept.call_args_list)

    def test_a_missing_file_is_not_retried(self):
        fetch = load("fetch_siren_set", "fetch-siren-set.py")
        with mock.patch("urllib.request.urlopen", side_effect=[refused(404)]) as opened, mock.patch("time.sleep"):
            with self.assertRaises(urllib.error.HTTPError):
                fetch.download("https://example.invalid/a.ogg")
        self.assertEqual(1, opened.call_count)


def serve(robots, seen):
    def reply(request, timeout=None):
        seen.append(request.full_url)
        if request.full_url.endswith("/robots.txt"):
            if isinstance(robots, int):
                raise refused(robots)
            return io.BytesIO(robots.encode())
        return io.BytesIO(b"sound")
    return reply


FORBIDS_UPLOAD = "User-agent: *\nDisallow: /UPLOAD/\n"


class RobotsTest(unittest.TestCase):
    def allowed(self, robots, url):
        fetch = load("fetch_siren_set", "fetch-siren-set.py")
        with mock.patch("urllib.request.urlopen", side_effect=serve(robots, [])), mock.patch("time.sleep"):
            return fetch.allowed(url)

    def test_a_path_the_host_disallows_for_every_agent_is_refused_and_the_rest_is_allowed(self):
        self.assertFalse(self.allowed(FORBIDS_UPLOAD, "https://example.invalid/UPLOAD/flac/1.flac"))
        self.assertTrue(self.allowed(FORBIDS_UPLOAD, "https://example.invalid/page.html"))

    def test_a_host_without_robots_txt_is_allowed_and_one_that_refuses_it_or_fails_is_not(self):
        url = "https://example.invalid/a.ogg"
        self.assertTrue(self.allowed(404, url))
        self.assertFalse(self.allowed(403, url))
        self.assertFalse(self.allowed(500, url))
    def test_a_group_that_names_the_downloader_or_the_wildcard_refuses_it(self):
        url = "https://example.invalid/a.ogg"
        self.assertFalse(self.allowed("User-agent: sound-alert-measurement\nDisallow: /\n", url))
        self.assertFalse(self.allowed("User-agent: sound-alert-measurement\nAllow: /\n\nUser-agent: *\nDisallow: /\n", url))
        self.assertTrue(self.allowed("User-agent: sound-alert-measurement\nAllow: /\n\nUser-agent: other-bot\nDisallow: /\n", url))

    def test_the_downloader_sends_the_name_that_robots_txt_is_checked_for(self):
        fetch = load("fetch_siren_set", "fetch-siren-set.py")
        sent = []
        def reply(request, timeout=None):
            sent.append(request.get_header("User-agent"))
            return io.BytesIO(b"User-agent: *\nAllow: /\n")
        with mock.patch("urllib.request.urlopen", side_effect=reply):
            fetch.allowed("https://example.invalid/a.ogg")
        self.assertEqual(["sound-alert-measurement/1.0"], sent)

    def test_nothing_is_downloaded_when_one_recording_is_disallowed(self):
        fetch = load("fetch_siren_set", "fetch-siren-set.py")
        seen = []
        with tempfile.TemporaryDirectory() as root:
            manifest = Path(root) / "set.tsv"
            lines = ["stem\tfile\turl\tsha256"]
            for name, path in (("open", "a.ogg"), ("shut", "UPLOAD/b.ogg")):
                lines.append("%s\t%s\thttps://example.invalid/%s\t%s" % (name, path.split("/")[-1], path, "0" * 64))
            manifest.write_text("\n".join(lines) + "\n")
            with mock.patch("urllib.request.urlopen", side_effect=serve(FORBIDS_UPLOAD, seen)), mock.patch("time.sleep"):
                with self.assertRaises(SystemExit):
                    fetch.main(str(manifest), str(Path(root) / "out"))
        self.assertEqual(["https://example.invalid/robots.txt"], seen)


class Site:
    def __init__(self, robots, redirect=None, robots_hops=0, a_to=None, robots_to=None):
        self.seen = []
        seen = self.seen
        class Handler(http.server.BaseHTTPRequestHandler):
            def do_GET(self):
                seen.append(self.path)
                to = a_to if self.path == "/a.ogg" else robots_to if self.path == "/robots.txt" else None
                if to:
                    self.send_response(302)
                    self.send_header("Location", to)
                    self.end_headers()
                    return
                hop = 0 if self.path == "/robots.txt" else int(self.path[7:]) if self.path.startswith("/policy") else None
                if hop is not None and hop < robots_hops:
                    self.send_response(302)
                    self.send_header("Location", "/policy%d" % (hop + 1))
                    self.end_headers()
                    return
                if hop is not None:
                    body = robots.encode()
                elif redirect and self.path == "/a.ogg":
                    self.send_response(302)
                    self.send_header("Location", redirect + "/b.ogg")
                    self.end_headers()
                    return
                else:
                    body = b"sound"
                self.send_response(200)
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)

            def log_message(self, *args):
                pass
        self.server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        self.url = "http://127.0.0.1:%d" % self.server.server_address[1]
        threading.Thread(target=self.server.serve_forever, daemon=True).start()

    def close(self):
        self.server.shutdown()
        self.server.server_close()


class RedirectTest(unittest.TestCase):
    def start(self, robots, redirect=None, robots_hops=0, a_to=None, robots_to=None):
        site = Site(robots, redirect, robots_hops, a_to, robots_to)
        self.addCleanup(site.close)
        return site

    def setUp(self):
        self.addCleanup(urllib.request.install_opener, None)

    def test_a_redirect_to_a_host_that_disallows_the_file_is_not_followed(self):
        fetch = load("fetch_siren_set", "fetch-siren-set.py")
        target = self.start("User-agent: *\nDisallow: /\n")
        origin = self.start("User-agent: *\nAllow: /\n", target.url)
        with self.assertRaises(urllib.error.HTTPError):
            fetch.download(origin.url + "/a.ogg")
        self.assertNotIn("/b.ogg", target.seen)

    def test_a_redirect_to_a_host_that_allows_the_file_is_followed(self):
        fetch = load("fetch_siren_set", "fetch-siren-set.py")
        target = self.start("User-agent: *\nAllow: /\n")
        origin = self.start("User-agent: *\nAllow: /\n", target.url)
        self.assertEqual(b"sound", fetch.download(origin.url + "/a.ogg"))
        self.assertIn("/b.ogg", target.seen)

    def test_a_redirect_to_a_host_whose_robots_txt_is_itself_redirected_is_followed(self):
        fetch = load("fetch_siren_set", "fetch-siren-set.py")
        target = self.start("User-agent: *\nAllow: /\n", robots_hops=1)
        origin = self.start("User-agent: *\nAllow: /\n", target.url)
        self.assertEqual(b"sound", fetch.download(origin.url + "/a.ogg"))
        self.assertEqual(["/robots.txt", "/policy1", "/b.ogg"], target.seen)

    def test_a_robots_txt_redirected_in_a_long_chain_counts_as_refusing_the_file(self):
        fetch = load("fetch_siren_set", "fetch-siren-set.py")
        target = self.start("User-agent: *\nAllow: /\n", robots_hops=6)
        origin = self.start("User-agent: *\nAllow: /\n", target.url)
        with self.assertRaises(urllib.error.HTTPError):
            fetch.download(origin.url + "/a.ogg")
        self.assertNotIn("/b.ogg", target.seen)
        self.assertLessEqual(len(target.seen), 5)

    def test_a_recording_redirected_through_a_robots_txt_path_is_still_checked_where_it_lands(self):
        fetch = load("fetch_siren_set", "fetch-siren-set.py")
        target = self.start("User-agent: *\nDisallow: /b.ogg\n")
        origin = self.start("", a_to="/robots.txt", robots_to=target.url + "/b.ogg")
        fetch.ROBOTS[origin.url] = fetch.urllib.robotparser.RobotFileParser()
        fetch.ROBOTS[origin.url].allow_all = True
        with self.assertRaises(urllib.error.HTTPError):
            fetch.download(origin.url + "/a.ogg")
        self.assertNotIn("/b.ogg", target.seen)

    def test_a_robots_txt_redirect_is_checked_by_the_preflight_too(self):
        fetch = load("fetch_siren_set", "fetch-siren-set.py")
        site = self.start("User-agent: *\nDisallow: /a.ogg\n", robots_hops=1)
        self.assertFalse(fetch.allowed(site.url + "/a.ogg"))
        self.assertTrue(fetch.allowed(site.url + "/other.ogg"))


class MixTest(unittest.TestCase):
    def test_the_mix_manifest_holds_the_sirens_as_alarms_and_the_backgrounds_as_before(self):
        mix = load("mix_siren_set", "mix-siren-set.py")
        with tempfile.TemporaryDirectory() as root:
            root = Path(root)
            (root / "sirens").mkdir()
            (root / "backgrounds").mkdir()
            (root / "sirens" / "one-siren.wav").write_bytes(b"x")
            (root / "backgrounds" / "11.wav").write_bytes(b"y")
            (root / "alarm.tsv").write_text("file\tlabel\ttitle\n11.wav\tbg-music\tsong\n5.wav\talarm\tbell\n")
            (root / "sirens.tsv").write_text("stem\ttitle\none-siren\tWail\n")
            with mock.patch("subprocess.run") as run:
                mix.main(str(root / "sirens"), str(root / "backgrounds"), str(root / "alarm.tsv"), str(root / "sirens.tsv"), str(root / "out"))
            text = (root / "out" / "mix-manifest.tsv").read_text().splitlines()
            self.assertEqual(["file\tlabel\ttitle", "11.wav\tbg-music\tsong", "one-siren.wav\talarm\tWail"], text)
            self.assertTrue((root / "out" / "clips" / "one-siren.wav").is_symlink())
            self.assertTrue(re.search(r"mix-alarm-set\.py$", run.call_args.args[0][2]))


    def test_a_rerun_into_the_same_folder_with_other_input_folders_links_the_new_recordings(self):
        mix = load("mix_siren_set", "mix-siren-set.py")
        with tempfile.TemporaryDirectory() as root:
            root = Path(root)
            for run in ("one", "two"):
                (root / run / "sirens").mkdir(parents=True)
                (root / run / "backgrounds").mkdir()
                (root / run / "sirens" / "a-siren.wav").write_bytes(run.encode())
                (root / run / "backgrounds" / "11.wav").write_bytes(run.encode())
            (root / "alarm.tsv").write_text("file\tlabel\ttitle\n11.wav\tbg-music\tsong\n")
            (root / "sirens.tsv").write_text("stem\ttitle\na-siren\tWail\n")
            for run in ("one", "two", "two"):
                with mock.patch("subprocess.run"):
                    mix.main(str(root / run / "sirens"), str(root / run / "backgrounds"), str(root / "alarm.tsv"), str(root / "sirens.tsv"), str(root / "out"))
                self.assertEqual(run.encode(), (root / "out" / "clips" / "a-siren.wav").read_bytes())
                self.assertEqual(run.encode(), (root / "out" / "clips" / "11.wav").read_bytes())


class ReportTest(unittest.TestCase):
    def report(self, speech_sizes):
        heldout = load("siren_heldout", "siren-heldout.py")
        with tempfile.TemporaryDirectory() as root:
            root = Path(root)
            (root / "nonalarm").mkdir()
            (root / "speech").mkdir()
            (root / "cache").mkdir()
            (root / "nonalarm" / "index.tsv").write_text("name\tkind\nclip-alone\tother-alone\nclip-0\tother-bg0\n")
            for name in ("clip-alone", "clip-0"):
                numpy.zeros(16000 * 4, dtype="<i2").tofile(root / "nonalarm" / (name + ".pcm"))
            for number, size in enumerate(speech_sizes):
                numpy.zeros(size, dtype="<i2").tofile(root / "speech" / ("s%d.pcm" % number))
            out = io.StringIO()
            with contextlib.redirect_stdout(out):
                heldout.false_alerts(str(root / "nonalarm"), str(root / "speech"), str(root / "cache"), serial=True)
            return out.getvalue().splitlines()[1]

    def test_the_report_says_what_it_counts_and_how_many_inputs_gave_no_frame(self):
        line = self.report([16000 * 3, 100, 0])
        self.assertIn("non-alarm tests 0 of 2 measured", line)
        self.assertIn("clips looped to 24 s 0 of 1 measured", line)
        self.assertIn("speech recordings 0 of 1 measured, 2 too short to measure", line)

    def test_the_report_does_not_mention_inputs_that_were_all_measured(self):
        self.assertNotIn("too short", self.report([16000 * 3]))


def frequency_line(seconds, pitch):
    count = round(seconds * 16000)
    t = numpy.arange(count) / 16000
    phase = 2 * numpy.pi * numpy.cumsum(pitch(t)) / 16000
    return (0.5 * numpy.sin(phase) * 32767).astype("<i2")


def wail(period):
    return lambda t: 700 * 2 ** (numpy.abs((t / period) % 1 * 2 - 1))


def hi_lo(t):
    return numpy.where((t % 1.0) < 0.5, 700.0, 930.0)


class RuleTest(unittest.TestCase):
    def counts(self, pitch):
        heldout = load("siren_heldout", "siren-heldout.py")
        with tempfile.TemporaryDirectory() as root:
            path = Path(root) / "siren.pcm"
            frequency_line(24, pitch).tofile(path)
            return heldout.runs(str(path), root, "siren")

    def test_a_fast_wail_alerts_at_the_unchanged_setting(self):
        self.assertGreaterEqual(self.counts(wail(2.0))[0], 4)

    def test_a_wail_too_slow_for_four_sweeps_in_the_clip_and_a_two_note_siren_do_not(self):
        self.assertLess(self.counts(wail(40.0))[0], 4)
        self.assertLess(self.counts(hi_lo)[0], 4)


if __name__ == "__main__":
    unittest.main()
