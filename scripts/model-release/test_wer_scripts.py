import hashlib
import json
import os
import subprocess
import tempfile
import unittest
from pathlib import Path

DEVICE_TESTS = Path(__file__).resolve().parents[1] / "device-tests"
OK = "INSTRUMENTATION_STATUS: test=ozen\nINSTRUMENTATION_STATUS_CODE: 1\nINSTRUMENTATION_STATUS: test=ozen\nINSTRUMENTATION_STATUS_CODE: 0\nINSTRUMENTATION_RESULT: \nINSTRUMENTATION_CODE: -1\n"


class CheckInstrument(unittest.TestCase):
    def verdict(self, text):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "instrument.txt"
            path.write_text(text)
            return subprocess.run(["bash", str(DEVICE_TESTS / "check-instrument.sh"), str(path)], capture_output=True, text=True).returncode

    def test_a_finished_run_with_one_passed_test_is_accepted(self):
        self.assertEqual(self.verdict(OK), 0)

    def test_a_test_that_failed_after_its_last_clip_is_not_accepted(self):
        self.assertEqual(self.verdict(OK.replace("CODE: 0", "CODE: -2")), 1)

    def test_a_skipped_test_is_not_accepted(self):
        self.assertEqual(self.verdict(OK.replace("CODE: 0", "CODE: -3")), 1)

    def test_a_run_that_never_finished_is_not_accepted(self):
        self.assertEqual(self.verdict(OK.replace("INSTRUMENTATION_CODE: -1\n", "")), 1)

    def test_a_crash_is_not_accepted(self):
        self.assertEqual(self.verdict(OK.replace("INSTRUMENTATION_CODE: -1", "shortMsg=Process crashed.\nINSTRUMENTATION_CODE: 0")), 1)

    def test_an_empty_log_is_not_accepted(self):
        self.assertEqual(self.verdict(""), 1)


class ProvisionWerClips(unittest.TestCase):
    def provision(self, clips, source):
        env = {**os.environ, "OZEN_WER_CLIPS": str(clips), "OZEN_WER_SOURCE_DIR": str(source)}
        return subprocess.run(["bash", str(DEVICE_TESTS / "provision-wer-clips.sh")], capture_output=True, text=True, env=env)

    def made(self, clips):
        listing = DEVICE_TESTS.parent / "model-release" / "test-speech" / "he-clips.jsonl"
        clips.mkdir()
        names = [json.loads(l)["file"] for l in listing.read_text().splitlines() if l.strip()]
        for name in names:
            (clips / name).write_bytes(name.encode())
        (clips / "refs.jsonl").write_text("{}\n")
        subprocess.run("sha256sum ./*.wav refs.jsonl | sed 's| ./| |' > files.sha256", shell=True, cwd=clips, check=True)
        (clips / "listing.sha256").write_text(hashlib.sha256(listing.read_bytes()).hexdigest() + "\n")

    def test_intact_cached_clips_are_reused(self):
        with tempfile.TemporaryDirectory() as folder:
            clips = Path(folder) / "clips"
            self.made(clips)
            run = self.provision(clips, Path(folder) / "source")
            self.assertEqual((run.returncode, run.stdout.strip()), (0, "wer clips: present"))

    def test_a_cached_clip_that_changed_is_not_reused(self):
        with tempfile.TemporaryDirectory() as folder:
            clips = Path(folder) / "clips"
            self.made(clips)
            (clips / "he-05.wav").write_bytes(b"damaged")
            source = Path(folder) / "source"
            source.mkdir()
            (source / "test.tar.gz").write_bytes(b"not an archive")
            run = self.provision(clips, source)
            self.assertNotIn("present", run.stdout)
            self.assertNotEqual(run.returncode, 0)


if __name__ == "__main__":
    unittest.main()
