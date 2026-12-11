#!/usr/bin/env python3
"""Word error rate of WhisperKit's report files against clips/refs.jsonl.

  wer.py [--literal] [--present] <report-dir> [max-percent] [--refs refs.jsonl]

<report-dir> holds one <clip>.json per clip, as `whisperkit-cli transcribe
--report` writes them, or one <clip>.txt holding what the command printed. Prints each clip's words and the total, and exits
non-zero when the total is above max-percent (default 60): a model that
loads but talks nonsense must not reach a phone.

A clip without a report stops the run. With --present, for a run split over
several sittings, such clips are left out of the totals and named instead.

Three scores are always printed, side by side (the third is described below). "literal" compares the words as
written. "fair" first turns numbers into digits on both sides, so "2.5Ghz"
and "שתיים נקודה חמש גיגהרץ" are the same, and gives units one spelling
(%, GHz, km...). A wrong number is still a wrong word in both scores. Only
tokens with no Hebrew or digit form (Latin acronyms such as "CEP", spoken
letter names) are left out of the fair score, and how many reference tokens
that was is printed. The limit applies to the fair score, or to the literal
one with --literal.

The third score, "numbers", is the fair score plus one more rule: a number in
digits and the same number in words are one word. It covers Hebrew and English
only, numbers 0 to 999,999 (also decimals, "minus" and a number before "אלף" or
"thousand"), and percentages ("5%" = "חמישה אחוז" = "five percent"). Other
languages score the same as fair there. A wrong number is still a wrong word.

A reference may name its "language" (default "he"). The number words, units
and Latin-token rules above are Hebrew's alone. Other languages are lowercased
and lose punctuation but keep their letters and vowel signs; their fair score
also unifies compatibility forms, digits of any script, the language's own
thousands mark and the decimal comma, Arabic vowel marks and alef forms, and Russian "yo".
French, Russian and Ukrainian also read "1 234" (one whitespace character between
the groups: space, tab, no-break or narrow no-break space) as 1234, and Hindi reads "1,00,000" (lakh grouping) as 100000.
Number words are not turned into digits there (except English in the numbers
score). Chinese ("zh") is scored by character, Han characters of every Unicode
block one by one, so its "words" are characters.
"""
import json
import re
import sys
import unicodedata
from decimal import Decimal
from pathlib import Path

NIKUD = re.compile(r"[֑-ׇ]")
PUNCT = re.compile(r"[^\w\s]|_", re.UNICODE)
NUMBER_PUNCT = re.compile(r"(?<!\d)[.,]|[.,](?!\d)|(?![.,-])[^\w\s]|_", re.UNICODE)
TOKEN = re.compile(r"-?\d{1,3}(?:,\d{3})+(?:\.\d+)?|-?\d+(?:\.\d+)?|[^\W\d_]+")
BETWEEN_LETTERS = re.compile(r"(?<=[^\W\d_])[^\w\s'\"]+(?=[^\W\d_])")
SIGN_HYPHEN = re.compile(r"(?<=\w)-|-(?!\d)")


QUOTES = str.maketrans({c: "'" for c in "\u05f3\u2018\u2019\u201b\u02bc`\u00b4"} | {c: '"' for c in "\u05f4\u201c\u201d\u201f"})
ABBREVIATIONS = {'ש"ח': " שקל ", 'ק"מ': " קילומטר ", 'ק"ג': " קילוגרם ", 'ס"מ': " סנטימטר ",
                 "%": " אחוז ", "₪": " שקל ", "$": " דולר "}

UNITS = {}
for value, words in enumerate((
    "אפס", "אחד אחת", "שניים שתיים שתים שני שתי", "שלוש שלושה שלושת", "ארבע ארבעה ארבעת",
    "חמש חמישה חמשת", "שש שישה ששת", "שבע שבעה שבעת", "שמונה שמונת", "תשע תשעה תשעת",
)):
    UNITS.update({w: value for w in words.split()})
TENS = dict(zip("עשרים שלושים ארבעים חמישים שישים שבעים שמונים תשעים".split(), range(20, 100, 10)))
TEN = frozenset(("עשר", "עשרה"))
NUMBER_WORDS = frozenset(UNITS) | frozenset(TENS) | TEN | {"מאה", "מאתיים", "מאות", "אלף", "אלפיים", "אלפים"}
PREFIXES = "ובלמהכש"

UNIT_WORDS = {}
for canonical, words in {
    "ghz": "גיגהרץ ghz", "mhz": "מגהרץ mhz", "khz": "קילוהרץ khz", "hz": "הרץ hz",
    "km": "קילומטר קילומטרים km", "cm": "סנטימטר סנטימטרים cm", "kg": "קילוגרם קילוגרמים kg",
    "gb": "גיגהבייט gb", "mb": "מגהבייט mb", "kb": "קילובייט kb",
    "%": "אחוז אחוזים", "₪": "שקל שקלים", "$": "דולר דולרים",
}.items():
    UNIT_WORDS.update({w: canonical for w in words.split()})
LETTER_NAMES = frozenset(("אן", "סי"))
SPOKEN_LETTERS = LETTER_NAMES | frozenset(
    "איי בי די אי אף גי גיי אייץ קיי אל אם או פי קיו אר אס טי יו וי דאבליו אקס וואי זד זי".split())


HAN = re.compile("([\u3400-\u4dbf\u4e00-\u9fff\uf900-\ufaff\U00020000-\U0002fa1f\U00030000-\U000323af])")
ARABIC_MARKS = re.compile(r"[\u0640\u064b-\u065f\u0670]")
ALEF_FORMS = str.maketrans({"\u0622": "\u0627", "\u0623": "\u0627", "\u0625": "\u0627"})
DOT_THOUSANDS_LANGUAGES = frozenset(("de", "es", "pt"))
SPACE_THOUSANDS_LANGUAGES = frozenset(("fr", "ru", "uk"))
DECIMAL_MARK = re.compile(r"(?<=\d)[.,\u066b](?=\d)")
SPACE_GROUPED = re.compile(r"(?<!\d)(?<!\d[.,])[1-9]\d{0,2}(?:\s\d{3})+(?!\s?\d)")
LAKH_GROUPED = re.compile(r"(?<!\d)(?<!\d[.,])[1-9]\d?(?:,\d{2})+,\d{3}(?!,?\d)")


def without_thousands_marks(text: str, language: str) -> str:
    """"1.000" is a thousand in German, Spanish and Portuguese, "1,000" in
    English; French, Russian and Ukrainian group with spaces, so both marks
    are decimal there. The Arabic thousands mark always groups."""
    mark = "." if language in DOT_THOUSANDS_LANGUAGES else "" if language in SPACE_THOUSANDS_LANGUAGES else ","
    marks = "[" + mark + "\u066c]"
    grouped = rf"(?<!\d)(?<!\d[.,])[1-9]\d{{0,2}}(?:{marks}\d{{3}})+(?!{marks}?\d)"
    return re.sub(grouped, lambda number: re.sub(marks, "", number.group()), text)


def without_group_spaces(text: str) -> str:
    return SPACE_GROUPED.sub(lambda number: re.sub(r"\s", "", number.group()), text)


def without_lakh_marks(text: str) -> str:
    return LAKH_GROUPED.sub(lambda number: number.group().replace(",", ""), text)


def is_minus_sign(text: str, i: int) -> bool:
    """A hyphen or minus right before a digit and not joined to a word or
    number before it, so "-5" keeps it and "COVID-19" and "5-10" do not.
    Chinese is written without spaces, so a character before it joins nothing."""
    if text[i] not in "-\u2212" or not text[i + 1:i + 2].isdigit():
        return False
    return i == 0 or unicodedata.category(text[i - 1])[0] not in "LMN" or bool(HAN.match(text[i - 1]))


def without_punctuation(text: str) -> str:
    out = []
    for i, c in enumerate(text):
        category = unicodedata.category(c)
        if is_minus_sign(text, i):
            out.append("-")
        elif category == "Pd":
            out.append(" ")
        elif c in "'\"" or category == "Cf":
            continue
        elif category[0] in "PSC" and not c.isspace():
            between_digits = c in ".," and 0 < i < len(text) - 1 and text[i - 1].isdigit() and text[i + 1].isdigit()
            out.append(c if between_digits else " ")
        else:
            out.append(c)
    return "".join(out)


EN_UNITS = {w: v for v, w in enumerate((
    "zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen "
    "sixteen seventeen eighteen nineteen").split())}
EN_TENS = dict(zip("twenty thirty forty fifty sixty seventy eighty ninety".split(), range(20, 100, 10)))


def english_number(tokens: list[str], start: int):
    """Digits for the English number at tokens[start:] (0 to 999,999, or a decimal), and where it ends."""
    def at(pos):
        return tokens[pos] if pos < len(tokens) else ""

    def small(pos):
        word = at(pos)
        if word in EN_TENS:
            if 1 <= EN_UNITS.get(at(pos + 1), 0) <= 9:
                return EN_TENS[word] + EN_UNITS[at(pos + 1)], pos + 2
            return EN_TENS[word], pos + 1
        if word in EN_UNITS:
            return EN_UNITS[word], pos + 1
        return None

    def tail(pos, below):
        after_and = pos + 1 if at(pos) == "and" else pos
        found = below(after_and)
        return found if found and found[0] > 0 else None

    def below_thousand(pos):
        if at(pos) == "a" and at(pos + 1) == "hundred":
            found = (1, pos + 1)
        else:
            found = small(pos)
            if not found or not (1 <= found[0] <= 9 and at(found[1]) == "hundred"):
                return found
        total, pos = found[0] * 100, found[1] + 1
        rest = tail(pos, small)
        return (total + rest[0], rest[1]) if rest else (total, pos)

    head = (1, start + 1) if at(start) == "a" and at(start + 1) == "thousand" else below_thousand(start)
    if not head:
        return None
    total, pos = head
    if at(pos) == "thousand":
        total, pos = total * 1000, pos + 1
        rest = tail(pos, below_thousand)
        if rest:
            total, pos = total + rest[0], rest[1]
    result = str(total)
    if at(pos) == "point" and at(pos + 1) in EN_UNITS and EN_UNITS[at(pos + 1)] < 10:
        digits = ""
        pos += 1
        while at(pos) in EN_UNITS and EN_UNITS[at(pos)] < 10:
            digits += str(EN_UNITS[at(pos)])
            pos += 1
        result += "." + digits
    return result, pos


DIGITS = re.compile(r"\d+(?:\.\d+)?")


def scaled(digits: str, scale: int) -> str:
    return format((Decimal(digits) * scale).normalize(), "f")


def english_numbers(tokens: list[str]) -> list[str]:
    out: list[str] = []
    i = 0
    while i < len(tokens):
        sign = ""
        if tokens[i] in ("minus", "negative") and (english_number(tokens, i + 1) or DIGITS.fullmatch(tokens[i + 1] if i + 1 < len(tokens) else "")):
            sign, i = "-", i + 1
        parsed = english_number(tokens, i)
        if parsed:
            out.append(sign + parsed[0])
            i = parsed[1]
        elif DIGITS.fullmatch(tokens[i]) and tokens[i + 1:i + 2] in (["thousand"], ["hundred"]):
            scale = 1000 if tokens[i + 1] == "thousand" else 100
            total, i = scaled(tokens[i], scale), i + 2
            rest = english_number(tokens, i + 1 if tokens[i:i + 1] == ["and"] else i)
            if rest and "." not in total and "." not in rest[0] and 0 < int(rest[0]) < scale:
                total, i = str(int(total) + int(rest[0])), rest[1]
            out.append(sign + total)
        elif sign and DIGITS.fullmatch(tokens[i]):
            out.append(sign + tokens[i])
            i += 1
        else:
            out.append(tokens[i])
            i += 1
    return out


def other_words(text: str, literal: bool, language: str, numbers: bool = False) -> list[str]:
    text = unicodedata.normalize("NFC" if literal else "NFKC", text).translate(QUOTES).lower()
    if not literal:
        text = "".join(str(unicodedata.decimal(c)) if c.isdecimal() else c for c in text)
        if language in SPACE_THOUSANDS_LANGUAGES:
            text = without_group_spaces(text)
        if language == "hi":
            text = without_lakh_marks(text)
        text = DECIMAL_MARK.sub(".", without_thousands_marks(text, language))
        if language == "ar":
            text = ARABIC_MARKS.sub("", text).translate(ALEF_FORMS)
        if language == "ru":
            text = text.replace("\u0451", "\u0435")
    english = numbers and not literal and language == "en"
    if english:
        text = re.sub(r"\bper cent\b", "percent", text).replace("%", " percent ")
    text = without_punctuation(text)
    if language == "zh":
        text = HAN.sub(r" \1 ", text)
    return english_numbers(text.split()) if english else text.split()


def normalize(text: str, literal: bool = False, spoken_letters: bool = False, language: str = "he", numbers: bool = False) -> list[str]:
    words, _ = normalize_counting(text, literal, spoken_letters, language, numbers)
    return words


def drop_letter_runs(tokens: list[str]) -> list[str]:
    out: list[str] = []
    i = 0
    while i < len(tokens):
        j = i
        while j < len(tokens) and tokens[j] in SPOKEN_LETTERS:
            j += 1
        if j - i >= 2:
            i = j
        else:
            out.append(tokens[i])
            i += 1
    return out


def normalize_counting(text: str, literal: bool = False, spoken_letters: bool = False, language: str = "he", numbers: bool = False) -> tuple[list[str], int]:
    """The words of text, and how many tokens (Latin acronyms) the fair score left out.
    spoken_letters (fair score, heard side, only when the reference holds a Latin acronym)
    also drops runs of two or more spoken Latin letter names, as in "סי אי פי" for CEP."""
    if language != "he":
        return other_words(text, literal, language, numbers), 0
    text = unicodedata.normalize("NFC", text).translate(QUOTES)
    text = NIKUD.sub("", text.replace("־", " "))
    if literal:
        text = BETWEEN_LETTERS.sub(" ", text.replace("-", " "))
        return PUNCT.sub("", text).lower().split(), 0
    for written, spoken in ABBREVIATIONS.items():
        text = text.replace(written, spoken)
    text = NUMBER_PUNCT.sub("", SIGN_HYPHEN.sub(" ", text)).lower()
    tokens = canonical_tokens(TOKEN.findall(text), numbers and not literal)
    if spoken_letters:
        tokens = drop_letter_runs(tokens)
    kept = [t for t in tokens if t in UNIT_WORDS.values() or not (re.search("[a-z]", t) or t in LETTER_NAMES)]
    return kept, len(tokens) - len(kept)


def numeral(token: str) -> list[str]:
    token = token.replace(",", "")
    if "." in token:
        whole, fraction = token.split(".")
        fraction = fraction.rstrip("0")
        return [whole + "." + fraction if fraction else whole]
    return list(token) if len(token) > 1 and token[0] == "0" else [token]


def signed(token: str) -> list[str]:
    if token[0] != "-":
        return numeral(token)
    digits = numeral(token[1:])
    return ["-" + digits[0]] + digits[1:]


def thousands(words: list[str], start: int, parsed):
    """The spoken number at words[start:] when it runs on into thousands: 10 to 999 before
    "אלף" or "אלפים" ("עשרים אלף", "מאה אלף"), "עשרת אלפים", and what follows them."""
    def at(pos):
        return words[pos] if pos < len(words) else ""

    if parsed is None:
        if at(start) != "עשרת" or at(start + 1) not in ("אלפים", "אלף"):
            return None
        value, pos = 10, start + 1
    else:
        value, pos = int(parsed[0]) if "." not in parsed[0] else 0, parsed[1]
    if not 10 <= value <= 999 or at(pos) not in ("אלפים", "אלף"):
        return parsed
    return thousands_rest(words, pos + 1, value * 1000)


def thousands_rest(words: list[str], pos: int, total: int):
    rest = list(words)
    if rest[pos:pos + 1] and rest[pos][:1] == "ו" and rest[pos][1:] in NUMBER_WORDS:
        rest[pos] = rest[pos][1:]
    more = spoken_number(rest, pos)
    if more:
        whole, _, fraction = more[0].partition(".")
        if int(whole) < 1000:
            return str(total + int(whole)) + ("." + fraction if fraction else ""), more[1]
    return str(total), pos


def canonical_tokens(words: list[str], wide: bool = False) -> list[str]:
    out: list[str] = []
    i = 0
    while i < len(words):
        word = words[i]
        if wide and re.fullmatch(r"[1-9]\d{0,2}(?:\.\d+)?", word) and words[i + 1:i + 2] in (["אלף"], ["אלפים"]):
            value = scaled(word, 1000)
            i += 2
            if "." not in value:
                value, i = thousands_rest(words, i, int(value))
            out.extend(numeral(value))
            continue
        if word[0].isdigit() or word[0] == "-":
            out.extend(signed(word))
            i += 1
            continue
        if word == "מינוס":
            if i + 1 < len(words) and (words[i + 1][0].isdigit() or words[i + 1][0] == "-"):
                out.extend(signed("-" + words[i + 1].lstrip("-")))
                i += 2
                continue
            parsed = spoken_number(words, i + 1)
            if wide:
                parsed = thousands(words, i + 1, parsed)
            if parsed:
                out.extend(signed("-" + parsed[0]))
                i = parsed[1]
                continue
        if word not in NUMBER_WORDS and word[0] in PREFIXES and word[1:] in NUMBER_WORDS:
            out.append(word[0])
            words[i] = word = word[1:]
        parsed = spoken_number(words, i)
        if wide:
            parsed = thousands(words, i, parsed)
        if parsed:
            value, i = parsed
            out.extend(numeral(value))
            continue
        out.append(UNIT_WORDS.get(word, word))
        i += 1
    return out


def spoken_number(words: list[str], start: int):
    """Digits for the spoken number (0-9999, or a decimal) at words[start:], and where it ends."""
    def at(pos, first=False):
        word = words[pos] if pos < len(words) else ""
        if not first and word[:1] == "ו" and word[1:] in NUMBER_WORDS:
            return word[1:]
        return word

    pos, total = start, 0
    word = at(pos, True)
    if word == "אפס":
        total, pos = 0, pos + 1
    else:
        if word == "אלף":
            total, pos = 1000, pos + 1
        elif word == "אלפיים":
            total, pos = 2000, pos + 1
        elif UNITS.get(word, 0) >= 2 and at(pos + 1) in ("אלפים", "אלף"):
            total, pos = UNITS[word] * 1000, pos + 2
        word = at(pos, pos == start)
        if word == "מאה":
            total, pos = total + 100, pos + 1
        elif word == "מאתיים":
            total, pos = total + 200, pos + 1
        elif UNITS.get(word, 0) >= 2 and at(pos + 1) == "מאות":
            total, pos = total + UNITS[word] * 100, pos + 2
        word = at(pos, pos == start)
        if word in TENS:
            total, pos = total + TENS[word], pos + 1
            nxt = at(pos)
            if 1 <= UNITS.get(nxt, 0) <= 9:
                total, pos = total + UNITS[nxt], pos + 1
        elif word == "שנים" and at(pos + 1) in TEN:
            total, pos = total + 12, pos + 2
        elif 1 <= UNITS.get(word, 0) <= 9 and at(pos + 1) in TEN:
            total, pos = total + 10 + UNITS[word], pos + 2
        elif word in TEN:
            total, pos = total + 10, pos + 1
        elif 1 <= UNITS.get(word, 0) <= 9:
            total, pos = total + UNITS[word], pos + 1
        if pos == start:
            return None
    result = str(total)
    if at(pos) == "נקודה" and at(pos + 1) in UNITS:
        digits = ""
        pos += 1
        while at(pos) in UNITS:
            digits += str(UNITS[at(pos)])
            pos += 1
        result += "." + digits
    return result, pos


def edit_distance(a: list[str], b: list[str]) -> int:
    previous = list(range(len(b) + 1))
    for i, word in enumerate(a, 1):
        current = [i]
        for j, other in enumerate(b, 1):
            current.append(min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + (word != other)))
        previous = current
    return previous[-1]


HEBREW = re.compile(r"[\u05d0-\u05ea]")


def has_report(report_dir: Path, clip: str) -> bool:
    stem = Path(clip).stem
    return any((report_dir / name).exists() for name in (f"{clip}.json", f"{stem}.json", f"{stem}.txt"))


def report_text(report_dir: Path, clip: str, language: str = "he") -> str:
    """The clip's transcript: WhisperKit's JSON report if there is one, else
    the last Hebrew line the command line printed for it, or for another
    language everything it printed."""
    stem = Path(clip).stem
    for candidate in (report_dir / f"{clip}.json", report_dir / f"{stem}.json"):
        if candidate.exists():
            data = json.loads(candidate.read_text())
            if isinstance(data, list):
                return " ".join(d.get("text", "") for d in data)
            return data.get("text", "")
    printed = report_dir / f"{stem}.txt"
    if printed.exists():
        lines = [l.strip() for l in printed.read_text(encoding="utf-8", errors="replace").splitlines()]
        if language != "he":
            return " ".join(l for l in lines if l)
        lines = [l for l in lines if HEBREW.search(l)]
        return lines[-1] if lines else ""
    raise SystemExit(f"no report for {clip} in {report_dir}")


def main() -> None:
    args = sys.argv[1:]
    refs_path = Path(__file__).parent / "clips" / "refs.jsonl"
    if "--refs" in args:
        at = args.index("--refs")
        refs_path = Path(args[at + 1])
        del args[at:at + 2]
    literal = "--literal" in args
    present = "--present" in args
    args = [a for a in args if a not in ("--literal", "--present")]
    report_dir = Path(args[0])
    limit = float(args[1]) if len(args) > 1 else 60.0
    refs = [json.loads(l) for l in refs_path.read_text(encoding="utf-8").splitlines() if l.strip()]
    if not refs:
        raise SystemExit(f"no reference clips in {refs_path}")
    if present:
        left_out = [r["file"] for r in refs if not has_report(report_dir, r["file"])]
        if len(left_out) == len(refs):
            raise SystemExit(f"no clip of {refs_path} has a report in {report_dir}")
        if left_out:
            print(f"{len(left_out)} of {len(refs)} clips left out, no report: {', '.join(left_out)}")
        refs = [r for r in refs if r["file"] not in left_out]
    errors = {"fair": 0, "literal": 0, "numbers": 0}
    words = {"fair": 0, "literal": 0, "numbers": 0}
    excluded = 0
    for ref in refs:
        language = ref.get("language", "he")
        said = report_text(report_dir, ref["file"], language)
        print(f"{ref['file']}:")
        for mode in ("fair", "literal", "numbers"):
            expected, dropped = normalize_counting(ref["ref"], mode == "literal", language=language, numbers=mode == "numbers")
            heard = normalize(said, mode == "literal", mode != "literal" and dropped > 0, language, mode == "numbers")
            distance = edit_distance(expected, heard)
            errors[mode] += distance
            words[mode] += len(expected)
            if mode == "fair":
                excluded += dropped
            print(f"  {mode}: {distance}/{len(expected)} words wrong")
            if mode == ("literal" if literal else "fair"):
                print(f"    expected: {' '.join(expected)}")
                print(f"    heard:    {' '.join(heard)}")
    if words["literal" if literal else "fair"] == 0:
        raise SystemExit(f"the reference clips in {refs_path} hold no words to score")
    percent = {m: 100 * errors[m] / max(words[m], 1) for m in errors}
    print(f"total: {percent['fair']:.1f}% of {words['fair']} words wrong (fair)")
    print(f"total: {percent['literal']:.1f}% of {words['literal']} words wrong (literal)")
    print(f"total: {percent['numbers']:.1f}% of {words['numbers']} words wrong (numbers)")
    print(f"{excluded} reference tokens (Latin acronyms, spoken letter names) left out of the fair count; "
          "numbers and units are normalised, never left out")
    scored = "literal" if literal else "fair"
    if percent[scored] > limit:
        raise SystemExit(f"above the {limit:.0f}% limit")


if __name__ == "__main__":
    main()
