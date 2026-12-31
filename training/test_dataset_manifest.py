"""Run from the repo's root in the training venv:

    venv/bin/python -m unittest training/test_dataset_manifest.py
"""
import importlib.util
import io
import json
import tempfile
import unittest
from pathlib import Path

try:
    import numpy as np
    import pyarrow
    import pyarrow.parquet
    import soundfile
except ImportError as missing:
    raise unittest.SkipTest(f"needs the training venv of training/README.md ({missing.name})")

spec = importlib.util.spec_from_file_location("dataset_manifest", Path(__file__).parent / "dataset_manifest.py")
script = importlib.util.module_from_spec(spec)
spec.loader.exec_module(script)

SETS = [{"repo": "a/read", "use": "train", "files": "data/train-*.parquet"}, {"repo": "a/exam", "use": "exam", "files": "data/*.parquet"}]


def sound(seconds, pitch):
    out = io.BytesIO()
    t = np.arange(int(16000 * seconds)) / 16000
    soundfile.write(out, (0.2 * np.sin(2 * np.pi * pitch * t)).astype("float32"), 16000, format="WAV")
    return out.getvalue()


def row(audio, text="שלום", **extra):
    return {"audio": {"bytes": audio}, "text": text, "extra_data": {"skipped": False, "multiple_speakers": False, **extra}}


class Manifest(unittest.TestCase):
    def make(self, train, exam):
        with tempfile.TemporaryDirectory() as hub:
            for repo, name, rows in (("a/read", "train-0", train), ("a/exam", "test-0", exam)):
                folder = Path(hub, "datasets--" + repo.replace("/", "--"), "snapshots", "abc123", "data")
                folder.mkdir(parents=True)
                pyarrow.parquet.write_table(pyarrow.Table.from_pylist(rows), folder / f"{name}.parquet")
            return script.manifest(SETS, hub, lambda text: text.strip())

    def test_counts_what_training_reads_and_names_why_the_rest_is_left_out(self):
        made, both = self.make(
            [row(sound(18, 200)), row(sound(18, 210)), row(sound(2, 220), " "), row(sound(0.3, 230)), row(sound(31, 240)),
             row(b"not sound"), row(sound(2, 250), multiple_speakers=True)],
            [row(sound(5, 300))])
        self.assertEqual(both, [])
        self.assertEqual(made["training"], {"clips": 2, "hours": 0.01})
        read = made["sets"][0]
        self.assertEqual((read["revision"], read["parquet_files"], read["clips"]), ("abc123", 1, 2))
        self.assertEqual(read["left_out"], {"multiple_speakers": 1, "no words": 1, "under half a second or over 30 seconds": 2, "unreadable sound": 1})

    def test_a_training_clip_that_is_in_the_exam_is_named(self):
        shared = sound(3, 400)
        _, both = self.make([row(sound(2, 200)), row(shared)], [row(sound(5, 300)), row(shared, "same sound, other words")])
        self.assertEqual(both, [("a/read (train-0.parquet, clip 2)", "a/exam (test-0.parquet, clip 2)")])

    def test_exam_scores_skipped_rows_but_training_does_not(self):
        shared, excluded = sound(3, 400), sound(2, 200)
        _, both = self.make([row(shared), row(excluded, skipped=True)],
                            [row(excluded), row(shared, skipped=True)])
        self.assertEqual(both, [("a/read (train-0.parquet, clip 1)", "a/exam (test-0.parquet, clip 2)")])

    def test_the_same_copies_give_the_same_file(self):
        rows = [row(sound(2, 200)), row(sound(3, 210))]
        self.assertEqual(json.dumps(self.make(rows, [row(sound(5, 300))])[0]), json.dumps(self.make(rows, [row(sound(5, 300))])[0]))

    def test_a_set_that_was_never_downloaded_or_is_there_twice_stops_the_run(self):
        with tempfile.TemporaryDirectory() as hub:
            with self.assertRaisesRegex(SystemExit, "download.py"):
                script.snapshot(hub, "a/read")
            for revision in ("one", "two"):
                Path(hub, "datasets--a--read", "snapshots", revision).mkdir(parents=True)
            with self.assertRaisesRegex(SystemExit, "2 versions"):
                script.snapshot(hub, "a/read")

    def test_every_listed_training_set_is_one_the_readme_trains_on_as_often(self):
        listed = json.loads(Path(__file__).with_name("datasets.json").read_text(encoding="utf-8"))["sets"]
        readme = Path(__file__).with_name("README.md").read_text(encoding="utf-8")
        fetched = Path(__file__).with_name("download.py").read_text(encoding="utf-8")
        for item in listed:
            self.assertIn(f'"{item["repo"]}"', fetched)
            if item["use"] == "train":
                often = f"@{item['weight']}" if item["weight"] > 1 else ""
                self.assertIn(f'datasets--{item["repo"].replace("/", "--")}/snapshots/*/{item["files"]}{often}"', readme)


if __name__ == "__main__":
    unittest.main()
