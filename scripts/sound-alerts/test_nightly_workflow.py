import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
NIGHTLY = (ROOT / ".github/workflows/android-wer-nightly.yml").read_text()


def job(name):
    match = re.search(rf"^  {name}:\n(.*?)(?=^  \S|\Z)", NIGHTLY, re.S | re.M)
    assert match, name
    return match.group(1)


class SoundAlertJobTests(unittest.TestCase):
    def test_swift_is_installed_before_the_replay_needs_it(self):
        text = job("sound-alerts")
        install = text.find("Install Swift")
        use = text.find("swift --version")
        self.assertNotEqual(install, -1, "the job never installs Swift")
        self.assertLess(install, use)

    def test_swift_release_matches_the_one_ci_uses(self):
        ci = (ROOT / ".github/workflows/ci.yml").read_text()
        wanted = re.search(r"swift-(\d+\.\d+\.\d+)-release", ci).group(1)
        self.assertIn(f"swift-{wanted}-release", job("sound-alerts"))

    def test_the_iphone_replay_has_room_to_finish(self):
        limit = int(re.search(r"timeout-minutes: (\d+)", job("sound-alerts-iphone")).group(1))
        self.assertGreaterEqual(limit, 170, "the replay needs about two hours; run 50451562554 was cut off at 2100 of 2301 clips")

    def test_the_threshold_tables_need_a_successful_replay(self):
        text = job("sound-alerts-iphone")
        step = text[text.index("Recall and false alerts at several classifier confidences"):]
        condition = re.search(r"if: (.*)", step).group(1)
        self.assertIn("steps.replay.outcome == 'success'", condition)


class NightlyReportTests(unittest.TestCase):
    def test_every_check_is_reported_under_its_own_name(self):
        jobs = NIGHTLY[NIGHTLY.index("\njobs:\n"):]
        checks = {name: re.search(r"^    name: (.*)", job(name), re.M).group(1)
                  for name in re.findall(r"^  ([a-z-]+):$", jobs, re.M) if name != "nightly-report"}
        report = job("nightly-report")
        reported = dict(re.findall(r'- id: (\S+)\n\s+job: "(.*)"', report))
        self.assertEqual(reported, checks)
        self.assertEqual(set(re.search(r"needs: \[(.*)\]", report).group(1).split(", ")), set(checks))


class CarbonMonoxideInTheSetTests(unittest.TestCase):
    def test_the_mixed_set_holds_the_synthetic_carbon_monoxide_alarms(self):
        mixing = (ROOT / "scripts/sound-alerts/mix-alarm-set.py").read_text()
        for kind in ("monoxide-alone", "monoxide+bg0", "monoxide+bg-6", "monoxide-control"):
            self.assertIn(kind, mixing + (ROOT / "scripts/sound-alerts/make-monoxide-set.py").read_text())

    def test_every_replay_writes_a_carbon_monoxide_alert_column(self):
        for path in ("android/core/src/test/kotlin/com/arbelonson/ozen/core/SoundAlertReplay.kt",
                     "scripts/sound-alerts/replay-swift/Sources/SmokeAlarmReplay/main.swift"):
            self.assertIn("co_alerted", (ROOT / path).read_text(), path)

    def test_the_iphone_job_compares_the_carbon_monoxide_column_too(self):
        self.assertIn("alarm-baseline-iphone-classifier.tsv", job("sound-alerts-iphone"))
        self.assertIn("iphone_thresholds.py", job("sound-alerts-iphone"))


if __name__ == "__main__":
    unittest.main()
