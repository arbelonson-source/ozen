import contextlib
import io
import json
import sys
import tempfile
import unittest
from pathlib import Path

import wer

REFS = [json.loads(l) for l in (Path(wer.__file__).parent / "clips" / "refs.jsonl").read_text().splitlines() if l.strip()]


class Normalize(unittest.TestCase):
    def test_the_hebrew_hyphen_splits_words_like_a_space(self):
        self.assertEqual(wer.normalize("בית־ספר"),
                         wer.normalize("בית ספר"))

    def test_vowel_marks_and_punctuation_are_not_words(self):
        self.assertEqual(wer.normalize("שָׁלוֹם, עוֹלָם!"),
                         ["שלום", "עולם"])

    def test_letter_case_is_not_an_error(self):
        self.assertEqual(wer.normalize("2.5GHz"), wer.normalize("2.5Ghz"))


class SpokenHebrew(unittest.TestCase):
    def test_digit_and_latin_tokens_are_dropped_from_both_sides(self):
        ref = "סטנדרט של 802.11 n פועל בתדרים של 2.5Ghz וגם 5.0Ghz."
        self.assertEqual(wer.normalize(ref), ["סטנדרט", "של", "פועל", "בתדרים", "של", "וגם"])
        self.assertEqual(wer.normalize_counting(ref)[1], 4)
        spoken = "סטנדרט של שמונה מאות ושתיים נקודה אחד אחד אן פועל בתדרים של שתיים נקודה חמש ג'יגהרץ וגם חמש נקודה אפס ג'יגהרץ"
        self.assertEqual(wer.normalize(spoken), wer.normalize(ref))
        self.assertEqual(wer.normalize("הוועדה (CEP) חדשה"), ["הוועדה", "חדשה"])

    def test_literal_keeps_them_like_before(self):
        self.assertEqual(wer.normalize("של 2.5Ghz וגם n", literal=True), ["של", "25ghz", "וגם", "n"])
        self.assertEqual(wer.normalize_counting("של 2.5Ghz", literal=True)[1], 0)

    def test_spoken_numbers_and_units_are_dropped_but_ordinary_words_stay(self):
        self.assertEqual(wer.normalize("בתדרים של שתיים נקודה חמש ג'יגהרץ"), ["בתדרים", "של"])
        self.assertEqual(wer.normalize("על פי ההדלפה"), ["על", "פי", "ההדלפה"])

    def test_geresh_and_quote_variants_are_the_same(self):
        self.assertEqual(wer.normalize("ג'יגהרץ ג\u05f3יגהרץ ג\u2019יגהרץ", literal=True), ["גיגהרץ"] * 3)
        self.assertEqual(wer.normalize("צה\u05f4ל \u201cצהל\u201d"), ["צהל", "צהל"])

    def test_whitespace_collapses(self):
        self.assertEqual(wer.normalize("  שלום \n\t עולם  "), ["שלום", "עולם"])

    def test_digits_written_differently_are_not_an_error(self):
        ref = REFS[1]["ref"]
        heard = "סטנדרט של 802.11N פועל בתדרים של 2.4 GHz וגם 5 GHz"
        def errors(literal):
            return wer.edit_distance(wer.normalize(ref, literal), wer.normalize(heard, literal))
        self.assertEqual(errors(False), 0)
        self.assertGreater(errors(True), 0)


class EditDistance(unittest.TestCase):
    def test_counts_each_changed_missing_or_extra_word_once(self):
        self.assertEqual(wer.edit_distance(["a", "b", "c"], ["a", "x", "c"]), 1)
        self.assertEqual(wer.edit_distance(["a", "b", "c"], ["a", "c"]), 1)
        self.assertEqual(wer.edit_distance(["a", "c"], ["a", "b", "c"]), 1)
        self.assertEqual(wer.edit_distance(["a", "b"], ["b", "a"]), 2)

    def test_against_nothing_every_word_counts(self):
        self.assertEqual(wer.edit_distance(["a", "b", "c"], []), 3)
        self.assertEqual(wer.edit_distance([], ["a", "b"]), 2)


class ReportText(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.dir = Path(temp.name)

    def test_reads_a_report_named_for_the_clip_or_its_stem(self):
        (self.dir / "00.wav.json").write_text(json.dumps({"text": "שלום"}))
        (self.dir / "01.json").write_text(json.dumps([{"text": "שלום"}, {"text": "עולם"}]))
        self.assertEqual(wer.report_text(self.dir, "00.wav"), "שלום")
        self.assertEqual(wer.report_text(self.dir, "01.wav"), "שלום עולם")

    def test_reads_the_last_hebrew_line_the_command_printed(self):
        (self.dir / "02.txt").write_text("Loading model\nשורה ראשונה\nTranscription:\nשורה אחרונה\nDone in 3 s\n")
        self.assertEqual(wer.report_text(self.dir, "02.wav"), "שורה אחרונה")

    def test_a_missing_report_stops_the_check_and_names_the_clip(self):
        with self.assertRaises(SystemExit) as stopped:
            wer.report_text(self.dir, "03.wav")
        self.assertIn("03.wav", str(stopped.exception))


class Main(unittest.TestCase):
    def check(self, texts, *args):
        with tempfile.TemporaryDirectory() as temp:
            for ref, text in zip(REFS, texts):
                (Path(temp) / f"{ref['file']}.json").write_text(json.dumps({"text": text}))
            out = io.StringIO()
            argv, sys.argv = sys.argv, ["wer.py", temp, *args]
            try:
                with contextlib.redirect_stdout(out):
                    wer.main()
            finally:
                sys.argv = argv
            return out.getvalue()

    def test_the_reference_itself_scores_zero(self):
        self.assertIn("total: 0.0% of", self.check([r["ref"] for r in REFS]))

    def test_literal_flag_keeps_the_old_word_counts(self):
        texts = [r["ref"] for r in REFS]
        words = sum(len(wer.normalize(r["ref"], True)) for r in REFS)
        self.assertIn(f"total: 0.0% of {words} words", self.check(texts, "--literal"))

    def test_the_excluded_reference_words_are_reported(self):
        self.assertIn("7 reference words", self.check([r["ref"] for r in REFS]))

    def test_nonsense_fails_the_default_limit(self):
        with self.assertRaises(SystemExit) as stopped:
            self.check(["" for _ in REFS])
        self.assertEqual(str(stopped.exception), "above the 60% limit")

    def test_a_total_at_the_limit_passes(self):
        self.assertIn("total: 100.0% of", self.check(["" for _ in REFS], "100"))

    def test_the_total_counts_words_not_clips(self):
        texts = [r["ref"] for r in REFS]
        texts[0] = ""
        words = [len(wer.normalize(r["ref"])) for r in REFS]
        self.assertIn(f"total: {100 * words[0] / sum(words):.1f}% of {sum(words)} words", self.check(texts))


if __name__ == "__main__":
    unittest.main()
