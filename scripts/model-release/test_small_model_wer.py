import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

script = Path(__file__).parent / "small-model-wer.py"


class StaleReports(unittest.TestCase):
    def test_a_folder_holding_an_earlier_run_is_refused_before_any_model_is_loaded(self):
        for name in ("he-00.txt", "he-00.json"):
            with self.subTest(name), tempfile.TemporaryDirectory() as tmp:
                clips, out = Path(tmp, "clips"), Path(tmp, "out")
                clips.mkdir()
                out.mkdir()
                (clips / "refs.jsonl").write_text(json.dumps({"file": "he-00.wav", "ref": "x"}) + "\n", encoding="utf-8")
                (out / name).write_text("old", encoding="utf-8")
                run = subprocess.run([sys.executable, str(script), "no/such-model", str(clips), str(out)], capture_output=True, text=True)
                self.assertNotEqual(run.returncode, 0)
                self.assertIn("already holds transcripts", run.stderr)


if __name__ == "__main__":
    unittest.main()
