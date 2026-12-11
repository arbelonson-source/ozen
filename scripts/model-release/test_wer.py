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


class OtherLanguages(unittest.TestCase):
    def score(self, language, ref, heard):
        with tempfile.TemporaryDirectory() as temp:
            refs = Path(temp) / "refs.jsonl"
            refs.write_text(json.dumps({"file": "x-00.wav", "language": language, "ref": ref}, ensure_ascii=False) + "\n", encoding="utf-8")
            (Path(temp) / "x-00.txt").write_text(heard + "\n", encoding="utf-8")
            out = io.StringIO()
            argv, sys.argv = sys.argv, ["wer.py", temp, "1000", "--refs", str(refs)]
            try:
                with contextlib.redirect_stdout(out):
                    wer.main()
            finally:
                sys.argv = argv
        return {mode: line for mode in ("fair", "literal", "numbers") for line in out.getvalue().splitlines() if line.startswith(f"  {mode}: ")}

    def assertNumbers(self, language, ref, heard, fair, numbers):
        got = self.score(language, ref, heard)
        self.assertEqual(got["fair"], f"  fair: {fair} words wrong")
        self.assertEqual(got["literal"], f"  literal: {fair} words wrong")
        self.assertEqual(got["numbers"], f"  numbers: {numbers} words wrong")

    def assertScore(self, language, ref, heard, fair, literal=None):
        got = self.score(language, ref, heard)
        self.assertEqual(got["fair"], f"  fair: {fair} words wrong")
        self.assertEqual(got["literal"], f"  literal: {literal or fair} words wrong")

    def test_latin_script_words_are_scored_not_left_out(self):
        self.assertScore("en", "He did not set a figure.", "he did not set the figure", "1/6")
        self.assertScore("fr", "Il n'a pas chiffr\u00e9 ces r\u00e9ductions.", "il n\u2019a pas chiffr\u00e9 ces r\u00e9duction", "1/6")

    def test_chinese_is_scored_by_character(self):
        self.assertScore("zh", "浪漫主义具有很强的文化。", "浪漫主意具有很强的文化", "1/11")
        self.assertScore("zh", "他在2008年看到iPhone。", "他在 2008 年看到 iPhone", "0/7")

    def test_hindi_vowel_signs_stay_inside_their_word(self):
        self.assertScore("hi", "रूमानियत में बड़ा तत्व था,", "रूमानियत में बड़ी तत्व था", "1/5")

    def test_ethiopic_punctuation_is_not_a_word(self):
        self.assertScore("am", "ትልቅ አካል ነበረው።", "ትልቅ አካል ነበረው", "0/3")

    def test_arabic_vowel_marks_count_only_in_the_literal_score(self):
        self.assertScore("ar", "لم يحدد رقمًا", "لم يحدد رقما", "0/3", "1/3")

    def test_decimal_comma_and_thousands_marks_are_one_number_in_the_fair_score(self):
        self.assertScore("de", "um 2,5 Prozent von 1.000", "um 2.5 Prozent von 1000", "0/5", "2/5")

    def test_a_minus_sign_is_part_of_the_number(self):
        self.assertScore("en", "it is -5 outside", "it is 5 outside", "1/4")
        self.assertScore("en", "it is -5 outside", "it is \u22125 outside", "0/4")
        self.assertScore("zh", "气温是-5度", "气温是5度", "1/5")
        self.assertScore("en", "COVID-19 from 5-10", "COVID 19 from 5 10", "0/5")

    def test_a_dot_before_three_digits_is_thousands_only_where_dots_group_thousands(self):
        self.assertScore("en", "pi is 1.234", "pi is 1234", "1/3")
        self.assertScore("en", "about 1,234.5 people", "about 1234.5 people", "0/3", "1/3")
        self.assertScore("de", "etwa 1.234,5 Leute", "etwa 1234,5 Leute", "0/3", "1/3")
        for language in ("es", "pt"):
            self.assertScore(language, "son 1.000", "son 1000", "0/2", "1/2")
        self.assertScore("de", "nur 1,234 Liter", "nur 1234 Liter", "1/3")
        self.assertScore("fr", "environ 1,234 litre", "environ 1234 litre", "1/3")
        self.assertScore("en", "pi is 0.125", "pi is 0125", "1/3")

    def test_hyphenated_words_split_like_spaced_ones(self):
        self.assertScore("pt", "bem-vindo ao Brasil", "bem vindo ao Brasil", "0/4")

    def test_han_characters_of_the_supplementary_blocks_are_one_word_each(self):
        self.assertScore("zh", "\U00020000\U00020001好", "\U00020000好", "1/3")
        self.assertScore("zh", "\U0002a700\U0002b740好", "\U0002a700好", "1/3")
        self.assertScore("zh", "\U00030000\U00031350好", "\U00030000好", "1/3")
        self.assertScore("zh", "\u3400\u3401好", "\u3400好", "1/3")
        self.assertScore("zh", "\U0002f800\U0002f801好", "\U0002f800好", "1/3")
        self.assertScore("zh", "他在\U00020000年", "他在 \U00020000 年", "0/4")

    def test_space_grouped_thousands_are_one_number_in_french_russian_and_ukrainian(self):
        self.assertScore("fr", "il y a 1 234 personnes", "il y a 1234 personnes", "0/5", "2/6")
        self.assertScore("fr", "il y a 1\u00a0234 personnes", "il y a 1234 personnes", "0/5", "2/6")
        self.assertScore("fr", "il y a 1\u202f234 personnes", "il y a 1234 personnes", "0/5", "2/6")
        self.assertScore("fr", "il y a 12\u202f345\u00a0678 personnes", "il y a 12345678 personnes", "0/5", "3/7")
        self.assertScore("ru", "\u0432 \u0433\u043e\u0440\u043e\u0434\u0435 1 234 567 \u0436\u0438\u0442\u0435\u043b\u0435\u0439", "\u0432 \u0433\u043e\u0440\u043e\u0434\u0435 1234567 \u0436\u0438\u0442\u0435\u043b\u0435\u0439", "0/4", "3/6")
        self.assertScore("uk", "\u0443 \u043c\u0456\u0441\u0442\u0456 12\u00a0000 \u043b\u044e\u0434\u0435\u0439", "\u0443 \u043c\u0456\u0441\u0442\u0456 12000 \u043b\u044e\u0434\u0435\u0439", "0/4", "2/5")
        self.assertScore("fr", "il y a 1 234,5 litres", "il y a 1234,5 litres", "0/5", "2/6")
        self.assertScore("fr", "il y a 1234 personnes", "il y a 1 234 personnes", "0/5", "2/5")

    def test_any_single_whitespace_character_groups_thousands(self):
        self.assertScore("fr", "il y a 1\t234 personnes", "il y a 1234 personnes", "0/5", "2/6")
        self.assertScore("ru", "\u0432 1\u2009234 \u0433\u043e\u0434\u0443", "\u0432 1234 \u0433\u043e\u0434\u0443", "0/3", "2/4")
        self.assertScore("fr", "il y a 1  234 personnes", "il y a 1234 personnes", "2/6")

    def test_space_groups_stay_two_numbers_where_they_are_not_thousands(self):
        self.assertScore("fr", "\u00e0 10 30 heures", "\u00e0 1030 heures", "2/4")
        self.assertScore("fr", "page 1234 567", "page 1234567", "2/3")
        self.assertScore("fr", "il y a 1 23 chiens", "il y a 123 chiens", "2/6")
        for language in ("en", "de", "es", "pt", "hi"):
            self.assertScore(language, "it is 1 234 now", "it is 1234 now", "2/5")

    def test_lakh_grouping_is_one_number_in_hindi(self):
        self.assertScore("hi", "\u0915\u0940\u092e\u0924 1,00,000 \u0930\u0941\u092a\u092f\u0947", "\u0915\u0940\u092e\u0924 100000 \u0930\u0941\u092a\u092f\u0947", "0/3", "1/3")
        self.assertScore("hi", "\u0915\u0940\u092e\u0924 12,34,567 \u0930\u0941\u092a\u092f\u0947", "\u0915\u0940\u092e\u0924 1234567 \u0930\u0941\u092a\u092f\u0947", "0/3", "1/3")
        self.assertScore("hi", "\u0915\u0940\u092e\u0924 1,00,00,000 \u0930\u0941\u092a\u092f\u0947", "\u0915\u0940\u092e\u0924 10000000 \u0930\u0941\u092a\u092f\u0947", "0/3", "1/3")
        self.assertScore("hi", "\u0915\u0940\u092e\u0924 \u0967,\u0966\u0966,\u0966\u0966\u0966 \u0930\u0941\u092a\u092f\u0947", "\u0915\u0940\u092e\u0924 100000 \u0930\u0941\u092a\u092f\u0947", "0/3", "1/3")
        self.assertScore("hi", "\u0915\u0940\u092e\u0924 1,00,000.5 \u0930\u0941\u092a\u092f\u0947", "\u0915\u0940\u092e\u0924 100000.5 \u0930\u0941\u092a\u092f\u0947", "0/3", "1/3")
        self.assertScore("hi", "\u0915\u0940\u092e\u0924 12,345 \u0930\u0941\u092a\u092f\u0947", "\u0915\u0940\u092e\u0924 12345 \u0930\u0941\u092a\u092f\u0947", "0/3", "1/3")
        self.assertScore("hi", "\u0915\u0940\u092e\u0924 1,234,567 \u0930\u0941\u092a\u092f\u0947", "\u0915\u0940\u092e\u0924 1234567 \u0930\u0941\u092a\u092f\u0947", "0/3", "1/3")

    def test_lakh_grouping_is_left_alone_in_other_languages(self):
        for language in ("en", "de", "fr"):
            self.assertScore(language, "it is 1,00,000 now", "it is 100000 now", "1/4")

    def test_numbers_in_digits_or_words_are_one_word_in_the_numbers_score_only(self):
        self.assertNumbers("en", "he has 5 apples", "he has five apples", "1/4", "0/4")
        self.assertNumbers("en", "he has twenty-one apples", "he has 21 apples", "2/5", "0/4")
        self.assertNumbers("en", "he has 5 apples", "he has six apples", "1/4", "1/4")
        self.assertNumbers("en", "20% of them", "twenty percent of them", "2/3", "0/4")
        self.assertNumbers("en", "20 percent of them", "20% of them", "1/4", "0/4")

    def test_numbers_score_for_languages_without_number_rules_is_the_fair_score(self):
        self.assertNumbers("fr", "il a 5 chats", "il a cinq chats", "1/4", "1/4")
        self.assertNumbers("zh", "他有5只猫", "他有五只猫", "1/5", "1/5")
        self.assertNumbers("de", "er hat 5 Katzen", "er hat fünf Katzen", "1/4", "1/4")


class Numbers(unittest.TestCase):
    def same(self, a, b, language="en"):
        self.assertEqual(wer.normalize(a, language=language, numbers=True), wer.normalize(b, language=language, numbers=True), (a, b))

    def differ(self, a, b, language="en"):
        self.assertNotEqual(wer.normalize(a, language=language, numbers=True), wer.normalize(b, language=language, numbers=True), (a, b))

    def test_english_number_words_are_digits(self):
        for words, digits in (("zero", "0"), ("five", "5"), ("nineteen", "19"), ("twenty", "20"), ("twenty-one", "21"), ("twenty one", "21"),
                              ("ninety nine", "99"), ("one hundred", "100"), ("a hundred", "100"), ("one hundred and five", "105"),
                              ("one hundred twenty three", "123"), ("nine hundred and ninety-nine", "999"), ("one thousand", "1000"),
                              ("a thousand", "1000"), ("two thousand five hundred", "2,500"), ("twelve thousand", "12000"),
                              ("three hundred thousand", "300000"), ("one hundred and twenty thousand and five", "120005"),
                              ("nine hundred ninety nine thousand nine hundred ninety nine", "999,999"), ("minus five", "-5"),
                              ("two point five", "2.5"), ("zero point zero five", "0.05"), ("5 thousand", "5000"), ("five thousand", "5 thousand")):
            self.same(words, digits)

    def test_english_percent_is_one_spelling(self):
        for spelled in ("5%", "5 %", "5 percent", "five percent", "five per cent", "Five Percent"):
            self.same(spelled, "5%")
        self.same("2.5%", "two point five percent")
        self.differ("5%", "5")
        self.differ("5%", "6%")

    def test_a_wrong_english_number_is_still_wrong(self):
        self.differ("five", "6")
        self.differ("twenty one", "twelve")
        self.differ("one hundred and five", "one hundred fifty")
        self.differ("two thousand five hundred", "2,501")

    def test_english_numbers_stay_apart_where_they_are_separate(self):
        self.assertEqual(wer.normalize("five five five", language="en", numbers=True), ["5", "5", "5"])
        self.assertEqual(wer.normalize("twenty twenty", language="en", numbers=True), ["20", "20"])
        self.assertEqual(wer.normalize("ten five", language="en", numbers=True), ["10", "5"])
        self.assertEqual(wer.normalize("salt and pepper", language="en", numbers=True), ["salt", "and", "pepper"])
        self.assertEqual(wer.normalize("one hundred and then", language="en", numbers=True), ["100", "and", "then"])
        self.assertEqual(wer.normalize("a house", language="en", numbers=True), ["a", "house"])
        self.assertEqual(wer.normalize("hundred", language="en", numbers=True), ["hundred"])

    def test_the_fair_and_literal_english_words_are_not_touched(self):
        self.assertEqual(wer.normalize("five percent 5%", language="en"), ["five", "percent", "5"])
        self.assertEqual(wer.normalize("twenty-one", language="en", literal=True), ["twenty", "one"])

    def test_hebrew_digits_and_number_words_are_one_word(self):
        for digits, words in (("5", "חמש"), ("5", "חמישה"), ("5%", "חמישה אחוז"), ("5%", "חמש אחוזים"), ("3", "שלוש"), ("3", "שלושה"),
                              ("12", "שתים עשרה"), ("12", "שנים עשר"), ("20 אחוז", "עשרים אחוז"), ("0", "אפס"), ("2.5", "שתיים נקודה חמש")):
            self.same(digits, words, "he")

    def test_hebrew_thousands_up_to_999_999(self):
        for digits, words in (("1000", "אלף"), ("2000", "אלפיים"), ("5000", "חמשת אלפים"), ("10,000", "עשרת אלפים"), ("10,000", "עשרה אלף"),
                              ("11,000", "אחד עשר אלף"), ("20,000", "עשרים אלף"), ("25,000", "עשרים וחמישה אלף"),
                              ("100,000", "מאה אלף"), ("150,000", "מאה וחמישים אלף"), ("200,000", "מאתיים אלף"), ("300,000", "שלוש מאות אלף"),
                              ("12,500", "שנים עשר אלף וחמש מאות"), ("100,001", "מאה אלף ואחד"), ("5000", "5 אלף"), ("5000", "5 אלפים"),
                              ("999,999", "תשע מאות תשעים ותשעה אלף תשע מאות תשעים ותשע")):
            self.same(digits, words, "he")

    def test_a_digit_head_before_thousands_takes_its_remainder(self):
        self.same("12,500", "12 אלף וחמש מאות", "he")
        self.same("5,500", "5 אלף וחמש מאות", "he")
        self.same("12,500", "12 אלף חמש מאות", "he")
        self.assertEqual(wer.normalize("12 אלף וחמש מאות", language="he", numbers=True), ["12500"])
        self.same("5500", "5 thousand five hundred")
        self.same("5500", "5 thousand and five hundred")
        self.same("5005", "5 thousand five")
        self.same("550", "5 hundred fifty")

    def test_a_decimal_before_a_scale_word_is_a_number_not_a_crash(self):
        self.same("2.5 thousand", "2500")
        self.same("2.5 thousand", "two thousand five hundred")
        self.same("1.5 hundred", "150")
        self.same("1.55 hundred", "155")
        self.same("0.5 thousand", "500")
        self.assertEqual(wer.normalize("1.234 hundred", language="en", numbers=True), ["123.4"])
        self.assertEqual(wer.normalize("-2.5 thousand", language="en", numbers=True), ["-2.5", "thousand"])
        self.assertEqual(wer.normalize("minus 2.5 thousand", language="en", numbers=True), ["-2500"])
        self.same("2.5 אלף", "2500", "he")
        self.same("2.5 אלפים", "2500", "he")
        self.assertEqual(wer.normalize("1.2345 אלף", language="he", numbers=True), ["1234.5"])

    def test_a_hebrew_decimal_remainder_after_thousands_is_kept(self):
        self.assertEqual(wer.normalize("עשרים אלף וחמש מאות נקודה חמש", language="he", numbers=True), ["20500.5"])
        self.same("20,500.5", "עשרים אלף וחמש מאות נקודה חמש", "he")
        self.differ("20,500.5", "עשרים אלף וחמש מאות", "he")

    def test_hebrew_minus_reads_thousands_too(self):
        self.same("-20000", "מינוס עשרים אלף", "he")
        self.same("-100000", "מינוס מאה אלף", "he")
        self.same("-12500", "מינוס שנים עשר אלף וחמש מאות", "he")
        self.same("-5", "מינוס חמש", "he")
        self.assertEqual(wer.normalize("מינוס עשרים אלף"), ["-20", "1000"])

    def test_english_minus_applies_to_digits_too(self):
        self.same("minus 5", "-5")
        self.same("minus 5", "minus five")
        self.same("negative 2.5", "-2.5")
        self.assertEqual(wer.normalize("minus", language="en", numbers=True), ["minus"])
        self.assertEqual(wer.normalize("minus cats", language="en", numbers=True), ["minus", "cats"])

    def test_a_wrong_hebrew_number_is_still_wrong(self):
        self.differ("5", "שש", "he")
        self.differ("100,000", "מאה אלף ואחד", "he")
        self.differ("100,000", "מאתיים אלף", "he")
        self.differ("5%", "חמישה", "he")
        self.differ("5%", "שישה אחוז", "he")

    def test_the_hebrew_vav_prefix_is_kept_apart_from_the_number(self):
        self.same("ו-3", "ושלוש", "he")
        self.same("5 ו-3", "חמש ושלוש", "he")
        self.same("ב-5", "בחמש", "he")
        self.same("ו5%", "וחמישה אחוז", "he")
        self.differ("ו-3", "שלוש", "he")

    def test_hebrew_fair_and_literal_keep_their_numbers_as_they_were(self):
        self.assertEqual(wer.normalize("מאה אלף"), ["100", "1000"])
        self.assertEqual(wer.normalize("עשרת אלפים"), ["עשרת", "אלפים"])
        self.assertEqual(wer.normalize("חמש"), ["5"])
        self.assertEqual(wer.normalize("5 אלף"), ["5", "1000"])
        self.assertEqual(wer.normalize("5 אלף", literal=True), ["5", "אלף"])

    def test_hebrew_numbers_score_equals_fair_where_no_number_is_beyond_9999(self):
        for text in ("סטנדרט של 802.11 n פועל בתדרים של 2.5Ghz וגם 5.0Ghz", "הפגישה בשעה חמש ב-3% מהמקרים", "הוועדה (CEP) חדשה"):
            self.assertEqual(wer.normalize_counting(text, numbers=True), wer.normalize_counting(text))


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

    def test_output_cut_in_the_middle_of_a_letter_is_still_read(self):
        (self.dir / "04.txt").write_bytes("እን እን ".encode("utf-8") + "እ".encode("utf-8")[:2])
        self.assertEqual(wer.report_text(self.dir, "04.wav", "am").split()[:2], ["እን", "እን"])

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

    def test_present_scores_only_the_clips_that_ran_against_their_own_references(self):
        ran = REFS[-1:]
        with tempfile.TemporaryDirectory() as temp:
            (Path(temp) / f"{ran[0]['file']}.json").write_text(json.dumps({"text": ran[0]["ref"]}))
            out = io.StringIO()
            argv, sys.argv = sys.argv, ["wer.py", temp, "--present"]
            try:
                with contextlib.redirect_stdout(out):
                    wer.main()
            finally:
                sys.argv = argv
        words = len(wer.normalize(ran[0]["ref"]))
        self.assertIn(f"total: 0.0% of {words} words wrong (fair)", out.getvalue())
        self.assertIn(f"{len(REFS) - 1} of {len(REFS)} clips left out, no report: {REFS[0]['file']}", out.getvalue())

    def test_without_present_a_missing_report_still_fails(self):
        with self.assertRaisesRegex(SystemExit, "no report for"):
            self.check([REFS[0]["ref"]])

    def test_present_with_no_report_at_all_fails(self):
        with self.assertRaisesRegex(SystemExit, "no clip"):
            self.check([], "--present")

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
            self.assertRegex(out, r"total: [\d.]+% of \d+ words wrong \(numbers\)")
            self.assertIn("  numbers: ", out)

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
