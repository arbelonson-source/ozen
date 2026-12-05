#!/usr/bin/env python3
"""Word error rate of WhisperKit's report files against clips/refs.jsonl.

  wer.py [--literal] <report-dir> [max-percent]

<report-dir> holds one <clip>.json per clip, as `whisperkit-cli transcribe
--report` writes them, or one <clip>.txt holding what the command printed. Prints each clip's words and the total, and exits
non-zero when the total is above max-percent (default 60): a model that
loads but talks nonsense must not reach a phone.

Spoken Hebrew writes numbers, units and acronyms as words ("2.5Ghz" is heard
as "two point five gigahertz"), so by default every token that holds a digit
or a Latin letter, and every Hebrew number, unit or letter-name word
(SPOKEN), is dropped from both the reference and what was heard, and the
number of reference words dropped this way is reported. A wrong number is
therefore not scored at all. --literal keeps
them and gives the old, stricter numbers.
"""
import json
import re
import sys
import unicodedata
from pathlib import Path

NIKUD = re.compile(r"[֑-ׇ]")
PUNCT = re.compile(r"[^\w\s]|_", re.UNICODE)


QUOTES = str.maketrans({c: "'" for c in "\u05f3\u2018\u2019\u201b\u02bc`\u00b4"} | {c: '"' for c in "\u05f4\u201c\u201d\u201f"})
UNSPOKEN = re.compile(r"[0-9a-z]")
SPOKEN = frozenset((
    "אפס אחד אחת שניים שתיים שנים שתים שני שתי שלוש שלושה ארבע ארבעה חמש חמישה שש שישה שבע שבעה שמונה תשע תשעה "
    "עשר עשרה עשרים שלושים ארבעים חמישים שישים שבעים שמונים תשעים מאה מאות מאתיים אלף אלפים מיליון "
    "נקודה אחוז הרץ קילוהרץ מגהרץ גיגהרץ ביט בייט מגה גיגה קילו אן סי"
).split())


def normalize(text: str, literal: bool = False) -> list[str]:
    words, _ = normalize_counting(text, literal)
    return words


def normalize_counting(text: str, literal: bool = False) -> tuple[list[str], int]:
    """The words of text, and how many digit or Latin tokens were dropped."""
    text = unicodedata.normalize("NFC", text).translate(QUOTES)
    text = NIKUD.sub("", text.replace("־", " "))
    text = text.replace("-", " ")
    words = PUNCT.sub("", text).lower().split()
    if literal:
        return words, 0
    kept = [w for w in words if not UNSPOKEN.search(w) and w.lstrip("ו") not in SPOKEN and w not in SPOKEN]
    return kept, len(words) - len(kept)


def edit_distance(a: list[str], b: list[str]) -> int:
    previous = list(range(len(b) + 1))
    for i, word in enumerate(a, 1):
        current = [i]
        for j, other in enumerate(b, 1):
            current.append(min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + (word != other)))
        previous = current
    return previous[-1]


HEBREW = re.compile(r"[\u05d0-\u05ea]")


def report_text(report_dir: Path, clip: str) -> str:
    """The clip's transcript: WhisperKit's JSON report if there is one, else
    the last Hebrew line the command line printed for it."""
    stem = Path(clip).stem
    for candidate in (report_dir / f"{clip}.json", report_dir / f"{stem}.json"):
        if candidate.exists():
            data = json.loads(candidate.read_text())
            if isinstance(data, list):
                return " ".join(d.get("text", "") for d in data)
            return data.get("text", "")
    printed = report_dir / f"{stem}.txt"
    if printed.exists():
        lines = [l.strip() for l in printed.read_text().splitlines() if HEBREW.search(l)]
        return lines[-1] if lines else ""
    raise SystemExit(f"no report for {clip} in {report_dir}")


def main() -> None:
    args = sys.argv[1:]
    literal = "--literal" in args
    args = [a for a in args if a != "--literal"]
    report_dir = Path(args[0])
    limit = float(args[1]) if len(args) > 1 else 60.0
    refs = [json.loads(l) for l in (Path(__file__).parent / "clips" / "refs.jsonl").read_text().splitlines() if l.strip()]
    errors = words = excluded = 0
    for ref in refs:
        expected, dropped = normalize_counting(ref["ref"], literal)
        heard = normalize(report_text(report_dir, ref["file"]), literal)
        excluded += dropped
        distance = edit_distance(expected, heard)
        errors += distance
        words += len(expected)
        print(f"{ref['file']}: {distance}/{len(expected)} words wrong")
        print(f"  expected: {' '.join(expected)}")
        print(f"  heard:    {' '.join(heard)}")
    percent = 100 * errors / max(words, 1)
    print(f"total: {percent:.1f}% of {words} words wrong")
    if not literal:
        print(f"{excluded} reference words (numbers, units, acronyms) left out of the count; --literal keeps them")
    if percent > limit:
        raise SystemExit(f"above the {limit:.0f}% limit")


if __name__ == "__main__":
    main()
