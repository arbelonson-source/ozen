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
        (self.folder / "classifier.tsv").write_text(lines(header, *rows))
        files = [str(self.index), str(self.folder / "classifier.tsv"), str(self.folder / "exact.tsv")]
        written = subprocess.run([sys.executable, str(HERE / "sound_guard.py"), "write", *files, "--column", "iphone-app", "--exact", "--reason", "first"], capture_output=True, text=True)
        self.assertEqual(0, written.returncode, written.stderr)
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


MONOXIDE = [("co-alone", "monoxide-alone"), ("co-bg", "monoxide+bg0"), ("co-quiet", "monoxide+bg-6"), ("co-control", "monoxide-control")]


class MonoxideColumnsTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)
        self.index = self.folder / "index.tsv"
        self.index.write_text(lines(("name", "kind"), *INDEX, *MONOXIDE))
        self.baseline = self.folder / "baseline.tsv"
        self.names = [name for name, _ in INDEX + MONOXIDE]
        self.results((1, 0, 1, 0, 0, 0, 0, 0), (0, 0, 0, 0, 1, 1, 0, 0), (1, 0, 1, 0, 0, 0, 0, 0), (0, 0, 0, 0, 1, 1, 1, 0))
        self.assertEqual(0, self.run_guard("write", "--reason", "first").returncode)

    def results(self, android, android_co, iphone, iphone_co):
        for phone, alerted, co in (("android", android, android_co), ("iphone", iphone, iphone_co)):
            rows = [(name, a, c) for name, a, c in zip(self.names, alerted, co)]
            (self.folder / (phone + ".tsv")).write_text(lines(("name", "alerted", "co_alerted"), *rows))

    def run_guard(self, command, *extra):
        files = [str(self.index), str(self.folder / "android.tsv"), str(self.folder / "iphone.tsv"), str(self.baseline)]
        return subprocess.run([sys.executable, str(HERE / "sound_guard.py"), command, *files, *extra], capture_output=True, text=True)

    def test_the_baseline_has_a_column_for_each_phone_and_one_for_its_carbon_monoxide_alert(self):
        header = [line for line in self.baseline.read_text().splitlines() if not line.startswith("#")][0]
        self.assertEqual("name\tkind\tandroid\tiphone\tandroid-co\tiphone-co", header)

    def test_same_results_pass(self):
        done = self.run_guard("compare")
        self.assertEqual(0, done.returncode, done.stdout)
        self.assertIn("android-co: carbon monoxide alarm tests alerted: 2 of 3", done.stdout)

    def test_a_missed_carbon_monoxide_alarm_fails_and_is_named(self):
        self.results((1, 0, 1, 0, 0, 0, 0, 0), (0, 0, 0, 0, 0, 1, 0, 0), (1, 0, 1, 0, 0, 0, 0, 0), (0, 0, 0, 0, 1, 1, 1, 0))
        done = self.run_guard("compare")
        self.assertEqual(1, done.returncode)
        self.assertIn("NOW MISSED android-co: co-alone", done.stdout)

    def test_a_carbon_monoxide_alert_on_a_smoke_clip_or_a_look_alike_fails(self):
        self.results((1, 0, 1, 0, 0, 0, 0, 0), (0, 1, 0, 0, 1, 1, 0, 0), (1, 0, 1, 0, 0, 0, 0, 0), (0, 0, 0, 0, 1, 1, 1, 1))
        done = self.run_guard("compare")
        self.assertEqual(1, done.returncode)
        self.assertIn("NEW FALSE ALERT android-co: fire-tap-6", done.stdout)
        self.assertIn("NEW FALSE ALERT iphone-co: co-control", done.stdout)

    def test_a_smoke_alert_on_a_carbon_monoxide_clip_is_a_false_alert(self):
        self.results((1, 0, 1, 0, 0, 1, 0, 0), (0, 0, 0, 0, 1, 1, 0, 0), (1, 0, 1, 0, 0, 0, 0, 0), (0, 0, 0, 0, 1, 1, 1, 0))
        done = self.run_guard("compare")
        self.assertEqual(1, done.returncode)
        self.assertIn("NEW FALSE ALERT android: co-bg", done.stdout)

    def test_the_summary_reports_smoke_alerts_on_carbon_monoxide_clips_and_controls(self):
        self.results((1, 0, 1, 0, 0, 1, 0, 1), (0, 0, 0, 0, 1, 1, 0, 0), (1, 0, 1, 0, 0, 0, 0, 0), (0, 0, 0, 0, 1, 1, 1, 0))
        done = self.run_guard("compare")
        self.assertIn("android: smoke alerts on carbon monoxide clips and controls: 2 of 4", done.stdout)
        self.assertIn("iphone: smoke alerts on carbon monoxide clips and controls: 0 of 4", done.stdout)
        self.assertNotIn("android-co: smoke alerts", done.stdout)

    def test_results_without_the_carbon_monoxide_column_fail_when_the_baseline_has_it(self):
        (self.folder / "iphone.tsv").write_text(lines(("name", "alerted"), *[(name, 0) for name in self.names]))
        done = self.run_guard("compare")
        self.assertNotEqual(0, done.returncode)
        self.assertIn("co_alerted", done.stdout + done.stderr)

    def test_a_baseline_without_the_carbon_monoxide_columns_fails_when_the_results_have_them(self):
        self.baseline.write_text(lines(("name", "kind", "android", "iphone"), *[(name, kind, 0, 0) for name, kind in INDEX + MONOXIDE]))
        done = self.run_guard("compare")
        self.assertNotEqual(0, done.returncode)
        self.assertIn("android-co", done.stdout + done.stderr)

    def test_the_committed_baselines_watch_carbon_monoxide(self):
        for file, columns in (("alarm-baseline.tsv", "name\tkind\tandroid\tiphone\tandroid-co\tiphone-co"), ("alarm-baseline-iphone-classifier.tsv", "name\tkind\tiphone-app\tiphone-app-co")):
            header = [line for line in (HERE / file).read_text().splitlines() if not line.startswith("#")][0]
            self.assertEqual(columns, header, file)
            kinds = {line.split("\t")[1] for line in (HERE / file).read_text().splitlines() if not line.startswith("#")}
            self.assertTrue({"monoxide-alone", "monoxide+bg0", "monoxide+bg-6", "monoxide-control"} <= kinds, file)


if __name__ == "__main__":
    unittest.main()
