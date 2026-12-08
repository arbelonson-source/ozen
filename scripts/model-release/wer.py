#!/usr/bin/env python3
"""Word error rate of WhisperKit's report files against clips/refs.jsonl.

  wer.py [--literal] <report-dir> [max-percent] [--refs refs.jsonl]

<report-dir> holds one <clip>.json per clip, as `whisperkit-cli transcribe
--report` writes them, or one <clip>.txt holding what the command printed. Prints each clip's words and the total, and exits
non-zero when the total is above max-percent (default 60): a model that
loads but talks nonsense must not reach a phone.

Two scores are always printed, side by side. "literal" compares the words as
written. "fair" first turns numbers into digits on both sides, so "2.5Ghz"
and "שתיים נקודה חמש גיגהרץ" are the same, and gives units one spelling
(%, GHz, km...). A wrong number is still a wrong word in both scores. Only
tokens with no Hebrew or digit form (Latin acronyms such as "CEP", spoken
letter names) are left out of the fair score, and how many reference tokens
that was is printed. The limit applies to the fair score, or to the literal
one with --literal.

A reference may name its "language" (default "he"). The number words, units
and Latin-token rules above are Hebrew's alone. Other languages are lowercased
and lose punctuation but keep their letters and vowel signs; their fair score
also unifies compatibility forms, digits of any script, the language's own
thousands mark and the decimal comma, Arabic vowel marks and alef forms, and Russian "yo".
Number words are not turned into digits there. Chinese ("zh") is scored by
character, so its "words" are characters.
"""
import json
import re
import sys
import unicodedata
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


HAN = re.compile(r"([\u3400-\u4dbf\u4e00-\u9fff\uf900-\ufaff])")
ARABIC_MARKS = re.compile(r"[\u0640\u064b-\u065f\u0670]")
ALEF_FORMS = str.maketrans({"\u0622": "\u0627", "\u0623": "\u0627", "\u0625": "\u0627"})
DOT_THOUSANDS_LANGUAGES = frozenset(("de", "es", "pt"))
SPACE_THOUSANDS_LANGUAGES = frozenset(("fr", "ru", "uk"))
DECIMAL_MARK = re.compile(r"(?<=\d)[.,\u066b](?=\d)")


def without_thousands_marks(text: str, language: str) -> str:
    """"1.000" is a thousand in German, Spanish and Portuguese, "1,000" in
    English; French, Russian and Ukrainian group with spaces, so both marks
    are decimal there. The Arabic thousands mark always groups."""
    mark = "." if language in DOT_THOUSANDS_LANGUAGES else "" if language in SPACE_THOUSANDS_LANGUAGES else ","
    marks = "[" + mark + "\u066c]"
    grouped = rf"(?<!\d)(?<!\d[.,])[1-9]\d{{0,2}}(?:{marks}\d{{3}})+(?!{marks}?\d)"
    return re.sub(grouped, lambda number: re.sub(marks, "", number.group()), text)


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


def other_words(text: str, literal: bool, language: str) -> list[str]:
    text = unicodedata.normalize("NFC" if literal else "NFKC", text).translate(QUOTES).lower()
    if not literal:
        text = "".join(str(unicodedata.decimal(c)) if c.isdecimal() else c for c in text)
        text = DECIMAL_MARK.sub(".", without_thousands_marks(text, language))
        if language == "ar":
            text = ARABIC_MARKS.sub("", text).translate(ALEF_FORMS)
        if language == "ru":
            text = text.replace("\u0451", "\u0435")
    text = without_punctuation(text)
    if language == "zh":
        text = HAN.sub(r" \1 ", text)
    return text.split()


def normalize(text: str, literal: bool = False, spoken_letters: bool = False, language: str = "he") -> list[str]:
    words, _ = normalize_counting(text, literal, spoken_letters, language)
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


def normalize_counting(text: str, literal: bool = False, spoken_letters: bool = False, language: str = "he") -> tuple[list[str], int]:
    """The words of text, and how many tokens (Latin acronyms) the fair score left out.
    spoken_letters (fair score, heard side, only when the reference holds a Latin acronym)
    also drops runs of two or more spoken Latin letter names, as in "סי אי פי" for CEP."""
    if language != "he":
        return other_words(text, literal, language), 0
    text = unicodedata.normalize("NFC", text).translate(QUOTES)
    text = NIKUD.sub("", text.replace("־", " "))
    if literal:
        text = BETWEEN_LETTERS.sub(" ", text.replace("-", " "))
        return PUNCT.sub("", text).lower().split(), 0
    for written, spoken in ABBREVIATIONS.items():
        text = text.replace(written, spoken)
    text = NUMBER_PUNCT.sub("", SIGN_HYPHEN.sub(" ", text)).lower()
    tokens = canonical_tokens(TOKEN.findall(text))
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


def canonical_tokens(words: list[str]) -> list[str]:
    out: list[str] = []
    i = 0
    while i < len(words):
        word = words[i]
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
            if parsed:
                out.extend(signed("-" + parsed[0]))
                i = parsed[1]
                continue
        if word not in NUMBER_WORDS and word[0] in PREFIXES and word[1:] in NUMBER_WORDS:
            out.append(word[0])
            words[i] = word = word[1:]
        parsed = spoken_number(words, i)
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
    args = [a for a in args if a != "--literal"]
    report_dir = Path(args[0])
    limit = float(args[1]) if len(args) > 1 else 60.0
    refs = [json.loads(l) for l in refs_path.read_text(encoding="utf-8").splitlines() if l.strip()]
    if not refs:
        raise SystemExit(f"no reference clips in {refs_path}")
    errors = {"fair": 0, "literal": 0}
    words = {"fair": 0, "literal": 0}
    excluded = 0
    for ref in refs:
        language = ref.get("language", "he")
        said = report_text(report_dir, ref["file"], language)
        print(f"{ref['file']}:")
        for mode in ("fair", "literal"):
            expected, dropped = normalize_counting(ref["ref"], mode == "literal", language=language)
            heard = normalize(said, mode == "literal", mode == "fair" and dropped > 0, language)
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
    print(f"{excluded} reference tokens (Latin acronyms, spoken letter names) left out of the fair count; "
          "numbers and units are normalised, never left out")
    scored = "literal" if literal else "fair"
    if percent[scored] > limit:
        raise SystemExit(f"above the {limit:.0f}% limit")


if __name__ == "__main__":
    main()
