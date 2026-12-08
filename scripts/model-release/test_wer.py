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
    def errors(self, ref, heard, literal=False):
        return wer.edit_distance(wer.normalize(ref, literal), wer.normalize(heard, literal))

    def test_numbers_and_units_are_normalised_not_dropped(self):
        ref = "סטנדרט של 802.11 n פועל בתדרים של 2.5Ghz וגם 5.0Ghz."
        self.assertEqual(wer.normalize(ref), ["סטנדרט", "של", "802.11", "פועל", "בתדרים", "של", "2.5", "ghz", "וגם", "5", "ghz"])
        self.assertEqual(wer.normalize_counting(ref)[1], 1)
        spoken = "סטנדרט של שמונה מאות ושתיים נקודה אחד אחד אן פועל בתדרים של שתיים נקודה חמש ג'יגהרץ וגם חמש נקודה אפס ג'יגהרץ"
        self.assertEqual(wer.normalize(spoken), wer.normalize(ref))
        self.assertEqual(wer.normalize("הוועדה (CEP) חדשה"), ["הוועדה", "חדשה"])
        self.assertEqual(wer.normalize_counting("הוועדה (CEP) חדשה")[1], 1)

    def test_a_wrong_number_is_an_error(self):
        self.assertEqual(self.errors("הפגישה בשעה 5", "הפגישה בשעה 6"), 1)
        self.assertEqual(self.errors("הפגישה בשעה חמש", "הפגישה בשעה שש"), 1)
        self.assertEqual(self.errors("הפגישה בשעה 5", "הפגישה בשעה שש"), 1)
        self.assertEqual(self.errors("בתדר 2.5Ghz", "בתדר 2.4 גיגהרץ"), 1)
        self.assertEqual(self.errors("עלה 120 שקלים", "עלה 130 שקלים"), 1)
        self.assertEqual(self.errors("עלה 120 שקלים", "עלה מאה ועשרים שקלים"), 0)

    def test_digits_and_spoken_numbers_match(self):
        self.assertEqual(self.errors("5", "חמש"), 0)
        self.assertEqual(self.errors("2.5", "שתיים נקודה חמש"), 0)
        self.assertEqual(self.errors("0", "אפס"), 0)
        self.assertEqual(self.errors("14", "ארבעה עשר"), 0)
        self.assertEqual(self.errors("2,450", "אלפיים ארבע מאות וחמישים"), 0)
        self.assertEqual(self.errors("9999", "תשעה אלפים תשע מאות תשעים ותשע"), 0)
        self.assertEqual(self.errors("חמש נקודה אפס", "5"), 0)
        self.assertEqual(self.errors("ב-3", "בשלוש"), 0)
        self.assertEqual(self.errors("5 1", "חמש אחד"), 0)

    def test_gendered_forms_are_the_same_number(self):
        for feminine, masculine, digit in (("שלוש", "שלושה", "3"), ("ארבע", "ארבעה", "4"), ("חמש", "חמישה", "5"),
                                           ("שתיים", "שניים", "2"), ("אחת", "אחד", "1"), ("שמונה", "שמונה", "8"),
                                           ("עשר", "עשרה", "10"), ("שבע", "שבעה", "7")):
            self.assertEqual(wer.normalize(feminine), [digit])
            self.assertEqual(wer.normalize(masculine), [digit])
        self.assertEqual(wer.normalize("שלוש עשרה"), wer.normalize("שלושה עשר"))

    def test_units_and_percent_have_one_spelling(self):
        self.assertEqual(wer.normalize("3% 5ק\"מ 20 ש\"ח"), wer.normalize("שלושה אחוז חמישה קילומטר עשרים שקלים"))
        self.assertEqual(wer.normalize("2.4GHz"), wer.normalize("שתיים נקודה ארבע גיגהרץ"))

    def test_phone_digits_one_by_one(self):
        self.assertEqual(wer.normalize("050"), wer.normalize("אפס חמש אפס"))
        self.assertNotEqual(wer.normalize("050"), wer.normalize("אפס חמש אחד"))

    def test_literal_keeps_them_like_before(self):
        self.assertEqual(wer.normalize("של 2.5Ghz וגם n", literal=True), ["של", "25ghz", "וגם", "n"])
        self.assertEqual(wer.normalize_counting("של 2.5Ghz", literal=True)[1], 0)

    def test_ordinary_words_stay(self):
        self.assertEqual(wer.normalize("על פי ההדלפה"), ["על", "פי", "ההדלפה"])

    def test_geresh_and_quote_variants_are_the_same(self):
        self.assertEqual(wer.normalize("ג'יגהרץ ג\u05f3יגהרץ ג\u2019יגהרץ", literal=True), ["גיגהרץ"] * 3)
        self.assertEqual(wer.normalize("צה\u05f4ל \u201cצהל\u201d"), ["צהל", "צהל"])

    def test_whitespace_collapses(self):
        self.assertEqual(wer.normalize("  שלום \n\t עולם  "), ["שלום", "עולם"])

    def test_digits_written_differently_are_not_an_error(self):
        ref = REFS[1]["ref"]
        heard = "סטנדרט של 802.11N פועל בתדרים של 2.50 GHz וגם 5 GHz"
        self.assertEqual(self.errors(ref, heard), 0)
        self.assertGreater(self.errors(ref, heard, True), 0)
        self.assertGreater(self.errors(ref, heard.replace("2.50", "2.4")), 0)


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

    def test_the_excluded_reference_tokens_are_reported(self):
        self.assertIn("2 reference tokens", self.check([r["ref"] for r in REFS]))

    def test_both_scores_are_always_printed(self):
        for flags in ((), ("--literal",)):
            out = self.check([r["ref"] for r in REFS], *flags)
            self.assertRegex(out, r"total: [\d.]+% of \d+ words wrong \(fair\)")
            self.assertRegex(out, r"total: [\d.]+% of \d+ words wrong \(literal\)")
            self.assertIn("  fair: ", out)
            self.assertIn("  literal: ", out)

    def test_a_wrong_number_raises_the_fair_score(self):
        texts = [r["ref"] for r in REFS]
        texts[1] = texts[1].replace("2.5", "2.4")
        out = self.check(texts)
        self.assertNotIn("total: 0.0% of", out.split("(fair)")[0].splitlines()[-1])
        self.assertIn("  fair: 1/", out)

    def test_the_limit_follows_the_chosen_score(self):
        texts = [r["ref"] for r in REFS]
        texts[1] = "סטנדרט של 802.11N פועל בתדרים של 2.5 GHz וגם 5 GHz"
        self.assertIn("(fair)", self.check(texts, "0"))
        with self.assertRaises(SystemExit):
            self.check(texts, "0", "--literal")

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

    def test_refs_option_scores_another_clip_set(self):
        with tempfile.TemporaryDirectory() as temp:
            refs = Path(temp) / "refs.jsonl"
            refs.write_text(json.dumps({"file": "he-00.wav", "ref": "שלום עולם"}, ensure_ascii=False) + "\n", encoding="utf-8")
            (Path(temp) / "he-00.txt").write_text("שלום עולם\n", encoding="utf-8")
            out = io.StringIO()
            argv, sys.argv = sys.argv, ["wer.py", temp, "--refs", str(refs)]
            try:
                with contextlib.redirect_stdout(out):
                    wer.main()
            finally:
                sys.argv = argv
        self.assertIn("fair: 0/2 words wrong", out.getvalue())
        self.assertIn("total: 0.0% of 2 words", out.getvalue())


class Review(unittest.TestCase):
    def test_plural_percent_matches_the_sign_but_a_wrong_number_still_counts(self):
        self.assertEqual(wer.edit_distance(wer.normalize("20 אחוזים"), wer.normalize("20%")), 0)
        self.assertEqual(wer.edit_distance(wer.normalize("20 אחוזים"), wer.normalize("30%")), 1)

    def test_shnaim_asar_is_twelve_but_years_stay_a_word(self):
        twelve = wer.normalize("12")
        self.assertEqual(wer.normalize("שנים עשר"), twelve)
        self.assertEqual(wer.normalize("שניים עשר"), twelve)
        self.assertEqual(wer.normalize("כמה שנים"), ["כמה", "שנים"])

    def run_main(self, ref_lines):
        with tempfile.TemporaryDirectory() as temp:
            refs = Path(temp) / "refs.jsonl"
            refs.write_text(ref_lines, encoding="utf-8")
            (Path(temp) / "he-00.txt").write_text("שלום\n", encoding="utf-8")
            argv, sys.argv = sys.argv, ["wer.py", temp, "--refs", str(refs)]
            try:
                with contextlib.redirect_stdout(io.StringIO()):
                    wer.main()
            finally:
                sys.argv = argv

    def test_an_empty_reference_set_is_refused(self):
        with self.assertRaises(SystemExit) as stopped:
            self.run_main("\n")
        self.assertIn("no reference clips", str(stopped.exception))

    def test_a_reference_set_without_words_is_refused(self):
        with self.assertRaises(SystemExit) as stopped:
            self.run_main(json.dumps({"file": "he-00.wav", "ref": "..."}) + "\n")
        self.assertIn("no words", str(stopped.exception))

class CodeAnt(unittest.TestCase):
    def test_literal_punctuation_between_letters_separates_words(self):
        self.assertEqual(wer.normalize("שלום,עולם", literal=True), ["שלום", "עולם"])
        self.assertEqual(wer.normalize("ג'ירף", literal=True), ["גירף"])

    def test_spoken_letter_names_of_an_acronym_are_dropped_when_asked(self):
        self.assertEqual(wer.normalize("ה סי אי פי עובד", spoken_letters=True), ["ה", "עובד"])
        self.assertEqual(wer.normalize("או אם", spoken_letters=False), ["או", "אם"])
        self.assertEqual(wer.normalize("זה או זה", spoken_letters=True), ["זה", "או", "זה"])

    def test_main_fair_score_ignores_spoken_letters_of_a_latin_acronym(self):
        with tempfile.TemporaryDirectory() as temp:
            refs = Path(temp) / "refs.jsonl"
            refs.write_text(json.dumps({"file": "he-00.wav", "ref": "ה CEP עובד"}) + "\n", encoding="utf-8")
            (Path(temp) / "he-00.txt").write_text("ה סי אי פי עובד\n", encoding="utf-8")
            argv, sys.argv = sys.argv, ["wer.py", temp, "--refs", str(refs)]
            out = io.StringIO()
            try:
                with contextlib.redirect_stdout(out):
                    wer.main()
            finally:
                sys.argv = argv
        self.assertIn("total: 0.0% of 2 words wrong (fair)", out.getvalue())

    def test_the_minus_sign_is_kept(self):
        self.assertNotEqual(wer.normalize("-5"), wer.normalize("5"))
        self.assertEqual(wer.normalize("מינוס חמש"), wer.normalize("-5"))
        self.assertEqual(wer.normalize("מינוס 5"), ["-5"])
        self.assertEqual(wer.normalize("5-3"), ["5", "3"])
        self.assertEqual(wer.normalize("מינוס"), ["מינוס"])


if __name__ == "__main__":
    unittest.main()
