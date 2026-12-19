import re
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

HERE = Path(__file__).parent
REPLAY = HERE.parent.parent / "Tests/OzenPlatformTests/SoundAlertReplayTests.swift"
WORKFLOW = HERE.parent.parent / ".github/workflows/android-wer-nightly.yml"

INDEX_HEADER = ("name", "kind", "source", "label", "background", "three_beep", "title")
INDEX = [
    ("a1", "alarm-alone", "1.mp3", "alarm", "", "1", "smoke alarm"),
    ("a2", "alarm+bg0", "1.mp3", "alarm", "bg-1.wav", "1", "smoke alarm"),
    ("a3", "alarm+bg-6", "1.mp3", "alarm", "bg-1.wav", "1", "smoke alarm"),
    ("a4", "alarm-alone", "soundbible-2022.wav", "alarm", "", "1", "school fire alarm"),
    ("a5", "alarm+bg0", "2.mp3", "alarm", "bg-1.wav", "0", "siren"),
    ("a6", "alarm+bg-6", "2.mp3", "alarm", "bg-1.wav", "0", "siren"),
    ("a7", "alarm-alone", "2.mp3", "alarm", "", "0", "siren"),
    ("n1", "other-alone", "3.mp3", "microwave", "", "0", "microwave"),
    ("n2", "other+bg0", "3.mp3", "microwave", "bg-1.wav", "0", "microwave"),
    ("n3", "other-alone", "4.mp3", "kitchen-timer", "", "0", "timer"),
    ("n4", "other-alone", "5.mp3", "speech", "", "0", "talk"),
]
HEADER = ("name", "alerted", "smoke_confidence", "smoke_label", "smoke_beat", "co_beat", "co_alerted")
RESULTS = [
    ("a1", 1, 0.0, "-", 1, 0, 0),
    ("a2", 1, 0.95, "smoke_detector", 0, 0, 0),
    ("a3", 1, 0.65, "smoke_detector", 0, 0, 0),
    ("a4", 0, 0.45, "smoke_detector", 0, 0, 0),
    ("a5", 0, 0.5, "smoke_detector", 0, 0, 0),
    ("a6", 0, 0.0, "-", 0, 0, 0),
    ("a7", 1, 0.85, "smoke_detector", 0, 1, 1),
    ("n1", 1, 0.7, "smoke_detector", 0, 0, 0),
    ("n2", 0, 0.5, "smoke_detector", 0, 0, 0),
    ("n3", 0, 0.41, "smoke_detector", 0, 0, 0),
    ("n4", 0, 0.0, "-", 0, 0, 0),
]


def lines(*rows):
    return "".join("\t".join(str(cell) for cell in row) + "\n" for row in rows)


class IphoneThresholdsTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)
        self.index = self.folder / "index.tsv"
        self.index.write_text(lines(INDEX_HEADER, *INDEX))
        self.results = self.folder / "results.tsv"
        self.results.write_text(lines(HEADER, *RESULTS))

    def run_script(self, *extra):
        command = [sys.executable, "-I", str(HERE / "iphone_thresholds.py"), str(self.index), str(self.results), *extra]
        return subprocess.run(command, capture_output=True, text=True)

    def table(self, output, title):
        found = output.split(title, 1)[1].split("\n\n")[1]
        return {line.split("|")[1].strip(): [cell.strip() for cell in line.split("|")[2:-1]] for line in found.splitlines()[2:]}

    def test_recall_at_each_threshold_by_type_and_condition(self):
        done = self.run_script("--thresholds", "0.4", "0.6", "0.8")
        self.assertEqual(0, done.returncode, done.stderr)
        real = self.table(done.stdout, "Real alarm tests alerted")
        self.assertEqual(["tests", "beat alone", ">=0.4", ">=0.6 (now)", ">=0.8"], self.header(done.stdout, "Real alarm tests alerted"))
        self.assertEqual(["1", "1", "1 (100%)", "1 (100%)", "1 (100%)"], real["three-beep, alone"])
        self.assertEqual(["1", "0", "1 (100%)", "1 (100%)", "1 (100%)"], real["three-beep, equal loudness"])
        self.assertEqual(["1", "0", "1 (100%)", "1 (100%)", "0"], real["three-beep, 6 dB below"])
        self.assertEqual(["1", "0", "1 (100%)", "0", "0"], real["fire drill, alone"])
        self.assertEqual(["1", "0", "1 (100%)", "0", "0"], real["other alarms, equal loudness"])
        self.assertEqual(["1", "0", "0", "0", "0"], real["other alarms, 6 dB below"])
        self.assertEqual(["1", "0", "1 (100%)", "1 (100%)", "1 (100%)"], real["other alarms, alone"])
        self.assertEqual(["7", "1", "6 (86%)", "4 (57%)", "3 (43%)"], real["all real alarm tests"])

    def header(self, output, title):
        found = output.split(title, 1)[1].split("\n\n")[1].splitlines()[0]
        return [cell.strip() for cell in found.split("|")[2:-1]]

    def test_false_alerts_at_each_threshold(self):
        done = self.run_script("--thresholds", "0.4", "0.6", "0.8")
        false = self.table(done.stdout, "Non-alarm tests falsely alerted")
        self.assertEqual(["3", "0", "2 (67%)", "1 (33%)", "0"], false["alone"])
        self.assertEqual(["1", "0", "1 (100%)", "0", "0"], false["equal loudness"])
        self.assertEqual(["4", "0", "3 (75%)", "1 (25%)", "0"], false["all"])
        self.assertEqual(["2", "0", "2 (100%)", "1 (50%)", "0"], false["microwave"])
        self.assertEqual(["1", "0", "1 (100%)", "0", "0"], false["kitchen-timer"])
        self.assertEqual(["1", "0", "0", "0", "0"], false["speech"])

    def test_carbon_monoxide_is_its_own_count(self):
        done = self.run_script()
        self.assertIn("carbon monoxide alerts: 1 of 7 real alarm tests, 0 of 4 non-alarm tests (the beat detector fired on 1 and 0)", done.stdout)

    def test_carbon_monoxide_tests_are_counted_by_condition_and_kept_out_of_the_smoke_tables(self):
        monoxide = [
            ("c1", "monoxide-alone", "synthetic", "monoxide", "", "0", "3100 Hz tone"),
            ("c2", "monoxide-alone", "synthetic", "monoxide", "", "0", "3400 Hz piezo"),
            ("c3", "monoxide+bg0", "synthetic", "monoxide", "bg-1.wav", "0", "3100 Hz tone"),
            ("c4", "monoxide+bg-6", "synthetic", "monoxide", "bg-1.wav", "0", "3100 Hz tone"),
            ("c5", "monoxide-control", "synthetic", "monoxide-control", "", "0", "four half-second beeps"),
        ]
        rows = [("c1", 0, 0.0, "-", 0, 1, 1), ("c2", 0, 0.0, "-", 0, 1, 1), ("c3", 0, 0.0, "-", 0, 1, 1), ("c4", 0, 0.0, "-", 0, 0, 0), ("c5", 0, 0.0, "-", 0, 0, 0)]
        self.index.write_text(lines(INDEX_HEADER, *INDEX, *monoxide))
        self.results.write_text(lines(HEADER, *RESULTS, *rows))
        done = self.run_script()
        self.assertEqual(0, done.returncode, done.stderr)
        self.assertIn("carbon monoxide alarm tests alerted: alone 2 of 2, equal loudness 1 of 1, 6 dB below 0 of 1; look-alike controls 0 of 1", done.stdout)
        self.assertIn("carbon monoxide alerts: 1 of 7 real alarm tests, 0 of 4 non-alarm tests", done.stdout)
        self.assertIn("recorded alerts agree with the 0.6 rule on 16 of 16 tests", done.stdout)
        self.assertEqual(["7", "1", "6 (86%)"], self.table(done.stdout, "Real alarm tests alerted")["all real alarm tests"][:3])

    def test_the_current_rule_is_checked_against_the_recorded_alerts(self):
        done = self.run_script("--thresholds", "0.4", "0.6", "0.8")
        self.assertIn("recorded alerts agree with the 0.6 rule on 11 of 11 tests", done.stdout)
        self.results.write_text(lines(HEADER, *[row if row[0] != "n3" else ("n3", 1, 0.41, "smoke_detector", 0, 0, 0) for row in RESULTS]))
        done = self.run_script("--thresholds", "0.4", "0.6", "0.8")
        self.assertIn("recorded alerts agree with the 0.6 rule on 10 of 11 tests (differ: n3)", done.stdout)

    def test_a_threshold_below_what_the_replay_records_is_refused(self):
        done = self.run_script("--thresholds", "0.2", "0.6")
        self.assertNotEqual(0, done.returncode)
        self.assertIn("0.3", done.stderr)

    def test_a_result_file_from_before_the_new_columns_is_refused(self):
        self.results.write_text(lines(("name", "alerted"), *[(row[0], row[1]) for row in RESULTS]))
        done = self.run_script()
        self.assertNotEqual(0, done.returncode)
        self.assertIn("smoke_confidence", done.stderr)

    def test_a_clip_without_a_result_is_refused(self):
        self.results.write_text(lines(HEADER, *RESULTS[:-1]))
        done = self.run_script()
        self.assertNotEqual(0, done.returncode)
        self.assertIn("n4", done.stderr)

    def test_the_replay_writes_the_columns_the_script_reads(self):
        header = re.search(r'\["(name\\talerted[^"]*)"\]', REPLAY.read_text())
        self.assertIsNotNone(header, "the replay test writes no header line")
        self.assertEqual(list(HEADER), header.group(1).split("\\t"))

    def test_the_beat_counts_only_up_to_the_confidence_the_app_gives_it(self):
        done = self.run_script("--thresholds", "0.6", "0.9", "0.95")
        real = self.table(done.stdout, "Real alarm tests alerted")
        self.assertEqual(["1", "1", "1 (100%)", "1 (100%)", "0"], real["three-beep, alone"])
        self.assertEqual(["7", "1", "4 (57%)", "2 (29%)", "1 (14%)"], real["all real alarm tests"])
        false = self.table(done.stdout, "Non-alarm tests falsely alerted")
        self.assertEqual(["4", "0", "1 (25%)", "0", "0"], false["all"])

    def test_a_score_just_under_a_threshold_is_not_an_alert(self):
        self.results.write_text(lines(HEADER, *[row if row[0] != "n3" else ("n3", 0, 0.59996, "smoke_detector", 0, 0, 0) for row in RESULTS]))
        done = self.run_script("--thresholds", "0.6")
        self.assertIn("recorded alerts agree with the 0.6 rule on 11 of 11 tests", done.stdout)
        self.assertEqual(["1", "0", "0"], self.table(done.stdout, "Non-alarm tests falsely alerted")["kitchen-timer"])

    def test_the_replay_writes_the_confidence_the_policy_compares(self):
        source = REPLAY.read_text()
        self.assertIn("String(smokeConfidence)", source)
        self.assertNotIn("%.4f", source)

    def test_the_threshold_table_waits_for_a_replay_that_ran_clean(self):
        job = re.search(r"^  sound-alerts-iphone:\n(.*?)(?=^  \S|\Z)", WORKFLOW.read_text(), re.S | re.M).group(1)
        replay = re.search(r"- name: Play the tests to the app's detector\n(.*?)(?=      - name:)", job, re.S).group(1)
        report = re.search(r"- name: Recall and false alerts at several classifier confidences\n(.*?)(?=      - )", job, re.S).group(1)
        step_id = re.search(r"^        id: (\w+)$", replay, re.M)
        self.assertIsNotNone(step_id, "the replay step has no id to test the outcome of")
        self.assertIn("steps.%s.outcome == 'success'" % step_id.group(1), report)

    def test_the_nightly_prints_the_table_from_the_replay_results(self):
        job = re.search(r"^  sound-alerts-iphone:\n(.*?)(?=^  \S|\Z)", WORKFLOW.read_text(), re.S | re.M).group(1)
        self.assertIn("iphone_thresholds.py", job)
        self.assertIn("sound-thresholds-iphone.txt", job.split("upload-artifact", 1)[1])


if __name__ == "__main__":
    unittest.main()
