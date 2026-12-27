# What the wrong Hebrew words are (2026-12-10)

The 36 FLEURS Hebrew clips, from saved output only (no new speech runs). Every wrong word in the fair score of `scripts/model-release/wer.py` was aligned with its reference and put in one group.

**Short answer:** about 4 in 10 of the home computer's "wrong" words (39 of 93) are not caption mistakes. The recording does not say what the reference says, or the score misreads a number. On the iPhone the biggest real group is wrong words (38), then cut-off sentence endings (25), which #1004 addresses. The rest is what the model mishears.

## Runs used

| column | output | fair words wrong |
|---|---|---|
| Home computer | `run21-home-computer-pause` | 17.9% (93 of 519) |
| Android, Ozen Hebrew | `run19-android-quiet-endings/after-frames` | 20.4% (106) |
| iPhone, **before** the sentence-ending fix (#1004) | `run21-iphone-quiet-endings/before-all-36` | 26.8% (139) |
| Control: plain whisper.cpp, Android's weights, whole clip | `run11-gap-analysis/.../beam-full` | 19.3% (100) |

All under `/srv/nas/Agents/night-shift/ozen/test-speech/app-wer/`. The iPhone result after #1004 did not exist yet. The alignment and grouping scripts are in `run23-hebrew-error-groups/` there.

## Groups

Wrong words. One word is about 0.2 points.

| group | Home | Android | iPhone | control |
|---|---|---|---|---|
| Recording says the sentence in another order | 16 | 16 | 16 | 16 |
| Recording skips text in brackets | 5 | 5 | 5 | 5 |
| "3:2" scored as "32" | 3 | 3 | 2 | 3 |
| Words probably not on the recording | 15 | 15 | 15 | 15 |
| **Subtotal: not caption mistakes** | **39** | **39** | **38** | **39** |
| Sentence ending cut off | 0 | 0 | 25 | 0 |
| Wrong word | 20 | 35 | 38 | 24 |
| Same meaning, other grammatical form (prefix, plural, gender) | 13 | 13 | 14 | 12 |
| Names, foreign and technical words | 10 | 9 | 9 | 11 |
| Same word, other spelling or spacing | 9 | 7 | 10 | 11 |
| Word left out inside a line | 2 | 3 | 5 | 3 |
| Words invented or repeated on their own | 0 | 0 | 0 | 0 |
| **Total** | **93** | **106** | **139** | **100** |

The split between the last groups is one reader's judgement; the first four rows are counted by rescoring.

Score if the reference matched the recording:

| | Home | Android | iPhone | control |
|---|---|---|---|---|
| fair, as scored today | 17.9% | 20.4% | 26.8% | 19.3% |
| order, brackets and "3:2" put right | 13.3% | 15.9% | 22.4% | 14.7% |
| and the probably-missing words taken out | 10.8% | 13.3% | 20.1% | 12.2% |

## Examples

### Another order (he-00, he-14, he-24)

| clip | reference | heard (all four) |
|---|---|---|
| he-00 | "רולנדו מנדוזה ירה ברובה ה-M16 \| שלו אל עבר התיירים" | "שלא אל עבר התיירים \| M16 \| רונלדו מנדוזה ירה ברופא" |
| he-14 | "20 אחוזים מהמים ... מהאמזונס" | "אחוזים מהמים ... מאמזונס 20" |
| he-24 | "באותו חודש ... במשהד (Mashhad), \| פגע בקיר והרג שבעה עשר" | "פגע בקיר והרג 17 משהד \| באותו חודש ... במשהד" |

This is the order a right-to-left reader gets when the sentence is shown on a left-to-right screen: the part after the English word or number is read first. In he-24 the English word is even read aloud ("משהד"). Different models agree, including whole-clip decoding. So the captions are very likely right and the reference wrong. Nobody has listened yet.

### Brackets not read (he-09, he-21)

"(מונית אופנוע)", "(המקומי)" and a citation "(Larson and LaFasto, 1989, p109)" are in the reference and in no transcript.

### Probably not on the recording (he-22, he-31)

- he-22: the reference has two sentences, with two years in them. All four stop after "הגובה המינימלי מתחת לגשר היא". The audible speech is about 4.5 s.
- he-31: all four start at "ביתרון" or "פתרון", without "דל פוטרו החזיק". The first second of the file is nearly silent, and another reader's recording of the same sentence is 11.0 s against 5.6 s here.

This is weaker evidence than the order rows.

### Sentence ending cut off (iPhone only: he-01, he-12, he-23, he-26, he-34)

he-34: "אם צפיתם בסרט אוצר לאומי, אתם עשויים לחשוב ... העצמאות" came out as "אם צפיתם בסרט תוצר לאומי, אתם". Android, with the same fix landed, gets the ten words.

### Real mistakes

| kind | reference | heard |
|---|---|---|
| wrong word | "השחייה בטוחה" | "הזכייה בטוחה" |
| wrong word | "עם תנאים אטמוספריים" | "על תאים אנטמוספיריים" |
| wrong word | "הלם כניסה חוזרת" | "אין אם כניסה חוזרת" (Android) |
| form | "צמחים" | "הצמחים" |
| form | "בתכניות הטיול" | "בתוכנית הטיול" |
| name | "ארנולד שוורצנגר" | "ארנולד שוונצנגר" |
| foreign word | "קרוזים" | "כרוזים" |
| left out | "היא הגדולה ביותר" | "היא" |

## Where the fair score is unfair to Hebrew

`wer.py` is not changed here.

- **"3:2"** loses its colon and becomes "32", so the correct "3 חלקי 2" costs 3 words.
- **Full and short spelling** counts as an error: "תאולוגיים" / "תיאולוגיים", "שלעתים" / "שלעיתים", "פירמידות" / "פרמידות".
- **Spacing** counts twice: "בבודה בודה" / "בבודאבודה", "טנדולקר" / "טאן דולקר".
- **Foreign names** have more than one Hebrew spelling: "דראוויד" / "דרוויד", "פטרסבורג" / "פיטרסבורג".
- **A moved phrase** is counted word by word: he-24 scores 11 of 12 wrong with nearly every word there.

## What to do, in order

These recommendations date from 10 December 2026. The
[iPhone Simulator follow-up on 11 December](iphone-wer-fleurs.md#quiet-sentence-endings-2026-12-11)
measured a drop in the fair word error rate from 26.8% to 19.7% after
the change in step 2.

1. **Check the eight clips, then fix the test set.** A person who reads Hebrew listens to every clip behind a change: he-00, he-14 and he-24 (order), he-09 and he-21 (brackets), he-11 ("3:2"), and he-22 and he-31 (missing words), about a minute in all. Only a change confirmed by listening is made. If the order and brackets are confirmed, change those references to what was said, and read "3:2" as spoken. Gain: about 4.5 points on every platform's score, 2.5 more if he-22 and he-31 are confirmed. **No change for people using Ozen.** Confidence: high for the order, medium for the brackets and missing words. The nightly guard's baseline must be rewritten with it. Without this, 4 in 10 of the errors point nowhere.
2. **iPhone: finish #1004.** A real gain, only on iPhone: 25 words are at stake, up to 5 points. Expect 3 to 5. Confidence: medium; the after run decides.
3. **The model.** Wrong words, forms and names are the largest real group on every platform (43 home, 57 Android, 61 iPhone). What is known:
   - The home computer's larger model with beam search gets 13 fewer words than Android (about 2.5 points), after the reference problems.
   - On Android, [earlier replays](android-wer-fleurs.md#where-the-apps-extra-words-go-q147-2026-12-09) put beam search at about 0.8 points and a full audio window at about 1.7. Both make the finished line slower.
   - A better Hebrew model is the only lever for the rest. Gain unknown.
   - A names list could help at most the 9 to 11 name words (about 2 points), and only for names a person typed in. Confidence: low; not measured.
4. **A second, reader's score** that forgives spelling and spacing: 1.4 to 2 points. It changes nothing on screen, so it comes last. Keep the fair score as it is. Do not forgive grammatical forms: some change the meaning.

## Limits

- 36 single sentences, read aloud, many very quiet. No overlapping talk, no conversation.
- One run per platform. The iPhone ran in the Simulator.
- Nobody listened to the audio for this page.
