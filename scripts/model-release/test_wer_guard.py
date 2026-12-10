import json
import tempfile
import unittest
from pathlib import Path

import wer_guard

MODEL = "ggml-ozen-a3-q5_0.bin"
NAMES = [f"he-{i:02d}.wav" for i in range(36)]


def wer_text(errors, words=None, names=NAMES, refs=None):
    text = ""
    for i, name in enumerate(names):
        count = (words or {}).get(name, 10)
        ref = (refs or {}).get(name, f"word{i} b")
        text += f"{name}:\n  fair: {errors.get(name, 0)}/{count} words wrong\n    expected: {ref}\n    heard:    c d\n  literal: {errors.get(name, 0)}/{count} words wrong\n"
    return text


def listing_text(names=NAMES, audio=None):
    return "".join(json.dumps({"file": n, "sha256": (audio or {}).get(n, f"{i:064x}"), "ref": "x"}) + "\n" for i, n in enumerate(names))


def hypotheses(names=NAMES, model=MODEL, empty=()):
    return "".join(json.dumps({"model": model, "language": "he", "pause": 0.7, "variant": "app", "file": n, "text": "" if n in empty else "x"}) + "\n" for n in names)


class Guard(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.dir = Path(temp.name)
        self.baseline = self.dir / "baseline.json"
        words = {n: 28 for n in NAMES}
        self.words = words
        base = {"he-00.wav": 20}
        self.listing = self.dir / "listing.jsonl"
        self.listing.write_text(listing_text())
        clips = wer_guard.parse(wer_text(base, words))
        self.baseline.write_text(json.dumps(wer_guard.baseline_from(clips, MODEL, "abc", "2026-12-09", self.listing)))

    def run_guard(self, errors, words=None, names=NAMES, heard=None, refs=None, empty=()):
        wer = self.dir / "wer.txt"
        wer.write_text(wer_text(errors, words or self.words, names, refs))
        hyp = self.dir / "hyp.jsonl"
        hyp.write_text(hypotheses(names if heard is None else heard, empty=empty))
        return wer_guard.main(["g", "compare", str(wer), str(hyp), str(self.baseline), "--listing", str(self.listing)])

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
        self.baseline.write_text(json.dumps(wer_guard.baseline_from(wer_guard.parse(wer_text({}, {n: 25 for n in NAMES})), MODEL, "abc", "2026-12-09", self.listing)))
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

    def test_an_otherwise_passing_run_with_an_empty_clip_fails_and_names_it(self):
        self.assertEqual(self.run_guard({"he-00.wav": 20}, empty=("he-07.wav",)), 1)
        self.assertEqual(self.run_guard({"he-00.wav": 20}), 0)

    def test_an_empty_clip_the_baseline_already_had_does_not_fail(self):
        base = json.loads(self.baseline.read_text())
        base["empty_clips"] = 1
        self.baseline.write_text(json.dumps(base))
        self.assertEqual(self.run_guard({"he-00.wav": 20}, empty=("he-07.wav",)), 0)
        self.assertEqual(self.run_guard({"he-00.wav": 20}, empty=("he-07.wav", "he-08.wav")), 1)

    def test_the_baseline_records_the_number_of_empty_clips(self):
        wer = self.dir / "wer.txt"
        wer.write_text(wer_text({}))
        hyp = self.dir / "hyp.jsonl"
        hyp.write_text(hypotheses(empty=("he-01.wav",)))
        out = self.dir / "new.json"
        wer_guard.main(["g", "write", str(wer), str(hyp), str(out), "--commit", "abc", "--listing", str(self.listing)])
        self.assertEqual(json.loads(out.read_text())["empty_clips"], 1)

    def test_a_reference_that_changed_but_kept_its_word_count_fails(self):
        self.assertEqual(self.run_guard({"he-00.wav": 20}, refs={"he-05.wav": "other words"}), 1)

    def test_a_clip_whose_audio_checksum_changed_fails(self):
        self.listing.write_text(listing_text(audio={"he-09.wav": "f" * 64}))
        self.assertEqual(self.run_guard({"he-00.wav": 20}), 1)

    def test_a_listing_with_other_clip_names_fails(self):
        other = [n.replace("he-", "xx-") for n in NAMES]
        self.listing.write_text(listing_text(other))
        self.assertEqual(self.run_guard({"he-00.wav": 20}), 1)

    def test_write_refuses_clip_names_that_are_not_the_listing(self):
        other = [n.replace("he-", "xx-") for n in NAMES]
        wer = self.dir / "wer.txt"
        wer.write_text(wer_text({}, names=other))
        hyp = self.dir / "hyp.jsonl"
        hyp.write_text(hypotheses(other))
        out = self.dir / "new.json"
        self.assertIsInstance(wer_guard.main(["g", "write", str(wer), str(hyp), str(out), "--commit", "abc", "--listing", str(self.listing)]), str)
        self.assertFalse(out.exists())

    def test_the_checked_in_baseline_is_the_checked_in_clip_list(self):
        here = Path(wer_guard.__file__).parent
        listing = [json.loads(l) for l in (here / "test-speech" / "he-clips.jsonl").read_text().splitlines() if l.strip()]
        baseline = json.loads((here / "wer-baseline.json").read_text())
        self.assertEqual(sorted(baseline["per_clip"]), sorted(c["file"] for c in listing))
        for c in listing:
            self.assertEqual(baseline["per_clip"][c["file"]]["audio_sha256"], c["sha256"])

    def test_changed_reference_words_fail(self):
        self.assertEqual(self.run_guard({"he-00.wav": 20}, words={**self.words, "he-05.wav": 27}), 1)

    def test_another_models_results_do_not_count(self):
        wer = self.dir / "wer.txt"
        wer.write_text(wer_text({"he-00.wav": 20}, self.words))
        hyp = self.dir / "hyp.jsonl"
        hyp.write_text(hypotheses(model="ggml-small-q5_1"))
        self.assertEqual(wer_guard.main(["g", "compare", str(wer), str(hyp), str(self.baseline), "--listing", str(self.listing)]), 1)

    def test_it_names_the_clips_that_got_worse(self):
        wer = self.dir / "wer.txt"
        wer.write_text(wer_text({"he-00.wav": 20, "he-07.wav": 3}, self.words))
        hyp = self.dir / "hyp.jsonl"
        hyp.write_text(hypotheses())
        clips = wer_guard.parse(wer.read_text())
        heard = wer_guard.heard_files(hyp, MODEL, "he")
        problems, worse, rise = wer_guard.compare(clips, heard, json.loads(self.baseline.read_text()), wer_guard.load_listing(self.listing))
        self.assertEqual(problems, [])
        self.assertEqual(len(worse), 1)
        self.assertIn("he-07.wav: 0 -> 3 of 28", worse[0])

    def test_write_needs_every_clip(self):
        wer = self.dir / "wer.txt"
        wer.write_text(wer_text({}, names=NAMES[:-1]))
        hyp = self.dir / "hyp.jsonl"
        hyp.write_text(hypotheses(NAMES[:-1]))
        out = self.dir / "new.json"
        self.assertIsInstance(wer_guard.main(["g", "write", str(wer), str(hyp), str(out), "--commit", "abc", "--listing", str(self.listing)]), str)
        self.assertFalse(out.exists())

    def test_write_then_compare_passes(self):
        wer = self.dir / "wer.txt"
        wer.write_text(wer_text({"he-02.wav": 4}))
        hyp = self.dir / "hyp.jsonl"
        hyp.write_text(hypotheses())
        out = self.dir / "new.json"
        self.assertEqual(wer_guard.main(["g", "write", str(wer), str(hyp), str(out), "--commit", "abc", "--date", "2026-12-09", "--listing", str(self.listing)]), 0)
        self.assertEqual(wer_guard.main(["g", "compare", str(wer), str(hyp), str(out), "--listing", str(self.listing)]), 0)


if __name__ == "__main__":
    unittest.main()
