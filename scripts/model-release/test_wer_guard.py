import json
import tempfile
import unittest
from pathlib import Path

import wer_guard

MODEL = "ggml-ozen-a3-q5_0.bin"
NAMES = [f"he-{i:02d}.wav" for i in range(36)]


def wer_text(errors, words=None, names=NAMES):
    text = ""
    for i, name in enumerate(names):
        count = (words or {}).get(name, 10)
        text += f"{name}:\n  fair: {errors.get(name, 0)}/{count} words wrong\n    expected: a b\n    heard:    c d\n  literal: {errors.get(name, 0)}/{count} words wrong\n"
    return text


def hypotheses(names=NAMES, model=MODEL):
    return "".join(json.dumps({"model": model, "language": "he", "pause": 0.7, "variant": "app", "file": n, "text": "x"}) + "\n" for n in names)


class Guard(unittest.TestCase):
    def setUp(self):
        self.dir = Path(tempfile.mkdtemp())
        self.baseline = self.dir / "baseline.json"
        words = {n: 28 for n in NAMES}
        self.words = words
        base = {"he-00.wav": 20}
        clips = wer_guard.parse(wer_text(base, words))
        self.baseline.write_text(json.dumps(wer_guard.baseline_from(clips, MODEL, "abc", "2026-12-09")))

    def run_guard(self, errors, words=None, names=NAMES, heard=None):
        wer = self.dir / "wer.txt"
        wer.write_text(wer_text(errors, words or self.words, names))
        hyp = self.dir / "hyp.jsonl"
        hyp.write_text(hypotheses(names if heard is None else heard))
        return wer_guard.main(["g", "compare", str(wer), str(hyp), str(self.baseline)])

    def test_the_same_score_passes(self):
        self.assertEqual(self.run_guard({"he-00.wav": 20}), 0)

    def test_a_rise_of_1_9_points_passes_and_2_0_fails(self):
        total = 36 * 28
        self.assertEqual(total, 1008)
        passes = int(1.9 * total / 100)
        fails = -(-2 * total // 100)
        self.assertEqual(self.run_guard({"he-00.wav": 20, "he-01.wav": passes}), 0)
        self.assertEqual(self.run_guard({"he-00.wav": 20, "he-01.wav": fails}), 1)

    def test_exactly_two_points_fails(self):
        self.baseline.write_text(json.dumps(wer_guard.baseline_from(wer_guard.parse(wer_text({}, {n: 25 for n in NAMES})), MODEL, "abc", "2026-12-09")))
        words = {n: 25 for n in NAMES}
        self.assertEqual(self.run_guard({"he-03.wav": 18}, words), 1)
        self.assertEqual(self.run_guard({"he-03.wav": 17}, words), 0)

    def test_a_better_score_passes(self):
        self.assertEqual(self.run_guard({}), 0)

    def test_a_clip_with_no_result_fails_loudly(self):
        self.assertEqual(self.run_guard({"he-00.wav": 20}, heard=NAMES[:-1]), 1)

    def test_a_clip_wer_py_did_not_score_fails(self):
        self.assertEqual(self.run_guard({"he-00.wav": 20}, names=NAMES[:-1]), 1)

    def test_a_clip_outside_the_baseline_fails(self):
        self.assertEqual(self.run_guard({"he-00.wav": 20}, words={**self.words, "he-36.wav": 10}, names=NAMES + ["he-36.wav"]), 1)

    def test_changed_reference_words_fail(self):
        self.assertEqual(self.run_guard({"he-00.wav": 20}, words={**self.words, "he-05.wav": 27}), 1)

    def test_another_models_results_do_not_count(self):
        wer = self.dir / "wer.txt"
        wer.write_text(wer_text({"he-00.wav": 20}, self.words))
        hyp = self.dir / "hyp.jsonl"
        hyp.write_text(hypotheses(model="ggml-small-q5_1"))
        self.assertEqual(wer_guard.main(["g", "compare", str(wer), str(hyp), str(self.baseline)]), 1)

    def test_it_names_the_clips_that_got_worse(self):
        wer = self.dir / "wer.txt"
        wer.write_text(wer_text({"he-00.wav": 20, "he-07.wav": 3}, self.words))
        hyp = self.dir / "hyp.jsonl"
        hyp.write_text(hypotheses())
        clips = wer_guard.parse(wer.read_text())
        heard = wer_guard.heard_files(hyp, MODEL, "he")
        problems, worse, rise = wer_guard.compare(clips, heard, json.loads(self.baseline.read_text()))
        self.assertEqual(problems, [])
        self.assertEqual(len(worse), 1)
        self.assertIn("he-07.wav: 0 -> 3 of 28", worse[0])

    def test_write_needs_every_clip(self):
        wer = self.dir / "wer.txt"
        wer.write_text(wer_text({}, names=NAMES[:-1]))
        hyp = self.dir / "hyp.jsonl"
        hyp.write_text(hypotheses(NAMES[:-1]))
        out = self.dir / "new.json"
        self.assertIsInstance(wer_guard.main(["g", "write", str(wer), str(hyp), str(out), "--commit", "abc"]), str)
        self.assertFalse(out.exists())

    def test_write_then_compare_passes(self):
        wer = self.dir / "wer.txt"
        wer.write_text(wer_text({"he-02.wav": 4}))
        hyp = self.dir / "hyp.jsonl"
        hyp.write_text(hypotheses())
        out = self.dir / "new.json"
        self.assertEqual(wer_guard.main(["g", "write", str(wer), str(hyp), str(out), "--commit", "abc", "--date", "2026-12-09"]), 0)
        self.assertEqual(wer_guard.main(["g", "compare", str(wer), str(hyp), str(out)]), 0)


if __name__ == "__main__":
    unittest.main()
