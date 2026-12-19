import re
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

HERE = Path(__file__).parent
ROOT = HERE.parent.parent

INDEX = [("fire-alone", "alarm-alone"), ("fire-tap-6", "alarm+bg-6"), ("egg-alone", "other-alone"), ("egg-tap-0", "other+bg0")]


def lines(*rows):
    return "".join("\t".join(str(cell) for cell in row) + "\n" for row in rows)


class SoundGuardTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)
        self.index = self.folder / "index.tsv"
        self.index.write_text(lines(("name", "kind"), *INDEX))
        self.baseline = self.folder / "baseline.tsv"
        self.results((1, 0, 1, 0), (1, 0, 0, 0))
        self.assertEqual(0, self.run_guard("write", "--reason", "first").returncode)

    def results(self, android, iphone):
        for phone, alerted in (("android", android), ("iphone", iphone)):
            rows = [(name, value) for (name, _), value in zip(INDEX, alerted)]
            (self.folder / (phone + ".tsv")).write_text(lines(("name", "alerted"), *rows))

    def run_guard(self, command, *extra):
        files = [str(self.index), str(self.folder / "android.tsv"), str(self.folder / "iphone.tsv"), str(self.baseline)]
        return subprocess.run([sys.executable, str(HERE / "sound_guard.py"), command, *files, *extra], capture_output=True, text=True)

    def test_same_results_pass(self):
        self.assertEqual(0, self.run_guard("compare").returncode)

    def test_new_false_alert_fails_and_is_named(self):
        for phone, android, iphone in (("android", (1, 0, 1, 1), (1, 0, 0, 0)), ("iphone", (1, 0, 1, 0), (1, 0, 1, 0))):
            self.results(android, iphone)
            done = self.run_guard("compare")
            self.assertEqual(1, done.returncode, phone)
            self.assertIn("NEW FALSE ALERT " + phone, done.stdout)

    def test_missed_alarm_fails_and_is_named(self):
        for phone, android, iphone in (("android", (0, 0, 1, 0), (1, 0, 0, 0)), ("iphone", (1, 0, 1, 0), (0, 0, 0, 0))):
            self.results(android, iphone)
            done = self.run_guard("compare")
            self.assertEqual(1, done.returncode, phone)
            self.assertIn("NOW MISSED %s: fire-alone" % phone, done.stdout)

    def test_improvement_passes_and_is_named(self):
        self.results((1, 1, 0, 0), (1, 0, 0, 0))
        done = self.run_guard("compare")
        self.assertEqual(0, done.returncode)
        self.assertIn("better android: fire-tap-6", done.stdout)
        self.assertIn("better android: egg-alone", done.stdout)

    def test_a_clip_without_a_result_fails(self):
        (self.folder / "android.tsv").write_text(lines(("name", "alerted"), ("fire-alone", 1)))
        done = self.run_guard("compare")
        self.assertNotEqual(0, done.returncode)
        self.assertIn("egg-alone", done.stdout + done.stderr)

    def test_a_different_clip_list_fails(self):
        self.index.write_text(lines(("name", "kind"), *INDEX[:3]))
        done = self.run_guard("compare")
        self.assertEqual(1, done.returncode)
        self.assertIn("egg-tap-0", done.stdout)

    def test_a_clip_that_changed_kind_fails(self):
        self.index.write_text(lines(("name", "kind"), ("fire-alone", "other-alone"), *INDEX[1:]))
        self.results((0, 0, 1, 0), (0, 0, 0, 0))
        done = self.run_guard("compare")
        self.assertEqual(1, done.returncode)
        self.assertIn("CHANGED KIND: fire-alone", done.stdout)

    def test_write_needs_a_reason_and_keeps_the_earlier_ones(self):
        self.assertNotEqual(0, self.run_guard("write").returncode)
        self.assertEqual(0, self.run_guard("write", "--reason", "second").returncode)
        notes = [line for line in self.baseline.read_text().splitlines() if line.startswith("#")]
        self.assertEqual(2, len(notes))
        self.assertTrue(notes[0].endswith("first") and notes[1].endswith("second"))

    def run_exact(self, command, heard, *extra):
        result = self.folder / "classifier.tsv"
        result.write_text(lines(("name", "alerted"), *[(name, value) for (name, _), value in zip(INDEX, heard)]))
        files = [str(self.index), str(result), str(self.folder / "exact.tsv")]
        options = ["--column", "iphone-app", "--exact", *extra]
        return subprocess.run([sys.executable, str(HERE / "sound_guard.py"), command, *files, *options], capture_output=True, text=True)

    def test_exact_comparison_fails_on_a_change_either_way(self):
        self.assertEqual(0, self.run_exact("write", (1, 0, 1, 0), "--reason", "first").returncode)
        self.assertEqual(0, self.run_exact("compare", (1, 0, 1, 0)).returncode)
        done = self.run_exact("compare", (0, 1, 0, 1))
        self.assertEqual(1, done.returncode)
        for wanted in ("NOW MISSED iphone-app: fire-alone", "NOW HEARD iphone-app: fire-tap-6",
                       "NO LONGER FALSE iphone-app: egg-alone", "NEW FALSE ALERT iphone-app: egg-tap-0"):
            self.assertIn(wanted, done.stdout)

    def test_columns_beside_the_verdict_do_not_change_the_comparison(self):
        rows = [(name, value, "0.6123", "smoke_detector", 1, 0, 0) for (name, _), value in zip(INDEX, (1, 0, 1, 0))]
        header = ("name", "alerted", "smoke_confidence", "smoke_label", "smoke_beat", "co_beat", "co_alerted")
        self.assertEqual(0, self.run_exact("write", (1, 0, 1, 0), "--reason", "first").returncode)
        (self.folder / "classifier.tsv").write_text(lines(header, *rows))
        files = [str(self.index), str(self.folder / "classifier.tsv"), str(self.folder / "exact.tsv")]
        same = subprocess.run([sys.executable, str(HERE / "sound_guard.py"), "compare", *files, "--column", "iphone-app", "--exact"], capture_output=True, text=True)
        self.assertEqual(0, same.returncode, same.stdout)
        rows[2] = ("egg-alone", 0, "0.6123", "smoke_detector", 1, 0, 0)
        (self.folder / "classifier.tsv").write_text(lines(header, *rows))
        changed = subprocess.run([sys.executable, str(HERE / "sound_guard.py"), "compare", *files, "--column", "iphone-app", "--exact"], capture_output=True, text=True)
        self.assertEqual(1, changed.returncode)
        self.assertIn("NO LONGER FALSE iphone-app: egg-alone", changed.stdout)

    def test_classifier_windows_are_the_apps(self):
        kotlin = (ROOT / "android/core/src/main/kotlin/com/arbelonson/ozen/core/YamnetSounds.kt").read_text()
        python = (HERE / "replay-yamnet.py").read_text()
        for app, replay in (("SAMPLES_PER_WINDOW", "WINDOW"), ("SAMPLES_BETWEEN_WINDOWS", "HOP")):
            wanted = int(re.search(app + r" = ([0-9_]+)", kotlin).group(1))
            self.assertEqual(wanted, int(re.search("^%s = ([0-9_]+)" % replay, python, re.M).group(1)))


if __name__ == "__main__":
    unittest.main()
