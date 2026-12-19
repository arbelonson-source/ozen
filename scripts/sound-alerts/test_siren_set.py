import csv
import importlib.util
import io
import re
import sys
import tempfile
import unittest
import urllib.error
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
    def test_a_throttled_download_waits_and_tries_again(self):
        fetch = load("fetch_siren_set", "fetch-siren-set.py")
        with mock.patch("urllib.request.urlopen", side_effect=[refused(429), io.BytesIO(b"sound")]), mock.patch("time.sleep") as slept:
            self.assertEqual(b"sound", fetch.download("https://example.invalid/a.ogg"))
        self.assertEqual(1, slept.call_count)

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
