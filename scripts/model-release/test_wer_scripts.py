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


class AndroidWer(unittest.TestCase):
    def score(self, device_exit):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            here = root / "scripts" / "model-release"
            (here / "clips").mkdir(parents=True)
            source = Path(__file__).resolve().parent
            for name in ("android-wer.sh", "wer.py"):
                (here / name).write_bytes((source / name).read_bytes())
            (here / "clips" / "refs.jsonl").write_text('{"file": "a.wav", "ref": "one two", "language": "en"}\n')
            (root / "bin").mkdir()
            checksum = root / "bin" / "sha256sum"
            checksum.write_text("#!/bin/sh\nexit 0\n")
            checksum.chmod(0o755)
            heard = [json.dumps({"model": m, "language": "en", "file": "a.wav", "text": "one two"}) for m in ("ggml-base-q5_1.bin", "ggml-small-q5_1.bin", "ggml-ozen-a3-q5_0.bin")]
            device = root / "device.sh"
            device.write_text("mkdir -p android/app/build\n" + "".join(f"echo 'INSTRUMENTATION_STATUS: ozenwer={line}' >> android/app/build/instrument.txt\n" for line in heard) + f"exit {device_exit}\n")
            env = {**os.environ, "PATH": f"{root / 'bin'}:{os.environ['PATH']}", "OZEN_DEVICE_TEST": f"bash {device}", "OZEN_MODELS_DIR": str(root / "models")}
            env.pop("OZEN_WER_CLIPS", None)
            env.pop("WER_TESTS", None)
            run = subprocess.run(["bash", str(here / "android-wer.sh")], capture_output=True, text=True, env=env)
            build = root / "android" / "app" / "build"
            return run, (build / "wer-table.txt").exists(), (build / "wer" / "hypotheses.jsonl").exists()

    def test_a_passed_device_run_is_scored(self):
        run, table, heard = self.score(0)
        self.assertEqual((run.returncode, table, heard), (0, True, True), run.stdout + run.stderr)

    def test_a_failed_device_run_keeps_what_was_heard_and_is_not_scored(self):
        run, table, heard = self.score(1)
        self.assertEqual((run.returncode, table, heard), (1, False, True), run.stdout + run.stderr)


if __name__ == "__main__":
    unittest.main()
