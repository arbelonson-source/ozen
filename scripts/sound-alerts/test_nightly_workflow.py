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


if __name__ == "__main__":
    unittest.main()
