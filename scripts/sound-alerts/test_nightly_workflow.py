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


if __name__ == "__main__":
    unittest.main()
