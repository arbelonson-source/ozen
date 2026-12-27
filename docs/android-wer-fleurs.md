# Android speech engine on 36 FLEURS Hebrew clips

The 36 one-sentence clips of `scripts/model-release/fetch-test-speech.sh` (522 reference words, 518 in the fair count) fed through the whole on-device engine, against plain whisper.cpp on the same clips. Run on 2026-12-05 on builder-24gb's x86_64 emulator (2 cores, software rendering), model `ggml-ozen-a3-q5_0` (Ozen Hebrew), language he, each clip played in real time 100 ms at a time with a second of silence after it, as `WerBaselineDeviceTest` does.

The home-computer server on the same 36 clips (2026-12-09, 22.2% fair): [home-computer-wer.md](home-computer-wer.md).

## How the clips are scored

`scripts/model-release/wer.py` prints three scores side by side. **Literal** compares the words as written. **Fair** also turns Hebrew number words into digits and gives units one spelling, so "2.5Ghz" and "שתיים נקודה חמש גיגהרץ" are one word (Hebrew number words from 0 to 9999, and decimals). **Numbers-normalised** (added 2026-12-09) is the fair score plus one rule: a number in digits and the same number in words are one word. It covers Hebrew and English, numbers 0 to 999,999, decimals, a spoken minus (before words or digits), a digit before "אלף" or "thousand" ("5 אלף"), and simple percentages ("5%", "חמישה אחוז", "five percent"). Hebrew gender forms ("חמש", "חמישה", "שתיים", "שניים", "עשרת") are one number and the "ו" prefix stays a separate word ("ושלוש" = "ו" + "3"). It does not cover millions, ordinals, years said in pairs ("nineteen eighty four"), fractions, currency words, or any language but Hebrew and English: for those the numbers score is the fair score. A wrong number is a wrong word in all three scores.

For Hebrew the fair score already read number words up to 9999, so the numbers score differs for number words from 10,000 up, and where a digit stands before "אלף" or "אלפים" ("5 אלף", "12 אלף וחמש מאות"), which fair keeps as two words ("5", "1000"). None of the saved Hebrew transcripts holds either: every Hebrew number on this page is the same in fair and numbers-normalised, but that is a result of these clips, not a rule. The 2026-12-09 rescoring of the other-language runs is in [the other-languages report](android-wer-fleurs-languages.md#scoring-changes-2026-12-09).

## Result

The [nightly baseline](#the-nightly-guard) for Ozen Hebrew is **20.4% fair / 22.4% literal** on these 36 clips. It comes from the emulator run on [quiet sentence endings](#quiet-sentence-endings-2026-12-10) on 2026-12-10. The [2026-12-09 run](#after-the-stale-window-fix-ozen-hebrew-drops-the-minimum) scored 22.8% fair / 24.7% literal. After the patch, the engine used the line's own length plus 5 s for Ozen Hebrew, Small and Base, with a 15 s minimum for Turbo and the ivrit.ai file.

The table below and the sections up to D32 describe the app before 2026-12-08. D32 and D35 describe the 15 s minimum before the whisper.cpp patch.

| pipeline | fair WER | literal WER |
|---|---|---|
| plain whisper.cpp (beam search, whole clip) | 19.5% | 21.5% |
| app, as shipped (pause 0.7 s) | 81.3% | 81.8% |
| app, pause 0.5 s | 77.8% | 78.5% |
| app, pause 1.0 s | 70.5% | 71.1% |
| app, pause 0.7 s, result filter's cutoffs off | 118.9% | 119.5% |
| app, pause 0.7 s, result filter's cutoffs and voice check off | 107.1% | 107.5% |
| app, pause 0.7 s, encoder window forced to the full 30 s | 21.8% | 23.8% |

Plain whisper.cpp for the other two models (literal): Base 75.1%, Small 53.6%. The app was run with Ozen Hebrew only at that time; Small came later (D35).

The app is far worse than plain whisper.cpp, and the cause is not the pause. It is the length of audio the encoder is shown. Every pass of the app's engine shortens whisper's encoder window to the audio it holds plus a margin (`WhisperAudioContext.frames`: samples/320 + 50 frames for a live pass, + 250 for the finished-line pass) instead of 30 s. The Ozen model decodes about 40% of these clips into garbage with that shortened window:

- 14 of 36 clips (15 at 0.5 s) end with no line at all. The result filter throws the decode away, which is what it is for: with the filter's three cutoffs (no-speech, confidence, repetition) turned off the same clips come back as runs like one syllable repeated, one word repeated, or a single letter, and the WER passes 100% (a decode that long counts every extra word as an error). With the voice check off as well it is not better, so the voice check is not the cause.
- Forcing the full window in every pass (a temporary local change, not committed) brings the same pipeline to 21.8% fair / 23.8% literal, level with plain whisper.cpp (19.5 / 21.5), with no empty clip left.
- 13 clips are empty at all three pause values (he-04, 05, 07, 12, 16, 17, 21, 23, 28, 29, 30, 34, 35) and he-08 and he-09 at two of them; every one of them reads with 0 to 5 errors (he-23 and he-34 3 and 5, cut at a comma) when the window is full. Four more clips (he-02, 14, 20, 26) come back as wrong text, not empty, and are right with the full window too.

The final pass uses the full window only when the live passes suggest a full pass costs at most 1.5 s over all its attempts (`FinalPassWindow.BUDGET_SECONDS`, three attempts). The emulator never gets there. A fast phone might for the final pass, but the Ozen model is a 574 MB large-v3-turbo-class file, so most phones will not either; this needs a run on a real phone before anyone trusts either number. The full-window run took about 3 minutes per clip on the emulator against under one minute for the shipped settings, so the cost on a phone is the open question.

Added 2026-12-08: much of this was a whisper.cpp fault, now patched. A pass with a shorter window read leftovers of an earlier, longer one; see [why long lines still failed](android-wer-fleurs-languages.md#why-long-lines-still-failed). The numbers below were measured without the patch.

## pauseSeconds

Under the shipped pipeline the comparison is confounded: with 14 clips empty at every pause value and garbage on others, the WER mostly measures how a bad decode happens to fall.

| pause | fair WER | clips with no line | clips cut into two lines | note |
|---|---|---|---|---|
| 0.5 s | 77.8% | 15 | 1 (he-01: 25 of 16 words wrong, against 6 at 0.7 s; both lines are garbage) | he-14 decodes into 37 invented words against 10 empty |
| 0.7 s | 81.3% | 14 | 0 | he-09 loops into 72 words against 19 empty at 1.0 s |
| 1.0 s | 70.5% | 14 | 0 | the 10-point gain over 0.7 s is he-09's loop and he-08's partial text, not the pause |

The one clean reading is the run with the full window (pause 0.7 s only; 0.5 s and 1.0 s were not run with it, each takes about 107 minutes on the emulator):

- 3 of 36 clips were cut into two lines at 0.7 s, each at a comma: he-23 ("... 30% of Machu Picchu" / "was restored and the restoration continues until today"), he-32 (after "... entering the cave"), he-34 (after "... you might think"). Each cut costs a little: he-23 3 errors against 2 for plain, he-32 5 against 3, he-34 5 against 0 (the second line starts without the first one, and the start of "treasure map" comes out as a different word). Total cost of the three cuts: 8 words of 518, 1.5 points of the 2.3 between the full-window run (21.8%) and plain whisper.cpp (19.5%).
- The other 33 clips each stayed one line.

The 36 clips are single sentences, so they cannot show what a long pause setting costs: the reason for 0.7 s is in the source comment on `pauseSeconds` (at 1.0 s two speakers' turns run into one line, 8.9% to 10.0% of words wrong on 764 broadcast turns; at 0.5 s lectures got worse, 13.3% to 14.2%).

## Worst clips (full-window run, errors against plain whisper.cpp)

| clip | words | app | plain | what happened |
|---|---|---|---|---|
| he-00 | 10 | 10 | 10 | both put the second half of the sentence first (name of the speaker and verb moved behind "to the tourists M16"); the model's own error |
| he-22 | 17 | 13 | 13 | both stop after "the minimum height under the bridge" and drop the second sentence (dropped words) |
| he-24 | 12 | 11 | 11 | both start in the middle ("hit the wall and killed 17") and write a quoted place name; the same for plain |
| he-03, 31, 33 | 25, 19, 14 | 9, 5, 5 | 9, 5, 4 | about the same errors as plain whisper.cpp (misspelled place names and foreign words, numbers) |
| he-34, 32, 23 | 16, 18, 11 | 5, 5, 3 | 0, 3, 2 | cut into two lines at a comma (see above); the second line starts without the first one's words |

Under the shipped settings the worst clips are the 14 empty ones (every word dropped) plus he-09 at 0.7 s (72 errors: a decode that loops on one word) and he-14 at 0.5 s (37 errors, the same).

## Recommendation

1. Do not change `pauseSeconds`. This set shows no gain from 0.5 s or 1.0 s that the full-window run could confirm, and 0.7 s cut three of 36 sentences at a comma for a total cost of 1.4 points. The earlier lecture and broadcast numbers in the source still decide it.
2. The decision that matters is the audio window of the Ozen model: on these clips 14 of 36 lines vanish and the WER is 81% instead of 22% because the encoder is shortened. The options to measure on a real phone: use the full window for the finished-line pass whenever a full pass costs under a few seconds (not under 0.5 s per attempt), or only for the Ozen model; and compare the first-line delay. Base and Small were not run on this set or with the full window, so the same question is open for them.
3. Run the 0.5 s and 1.0 s comparison again with the full window once item 2 is settled, on the 107-minute emulator run or on a phone; only then is the pause value measurable on this set.

## D32: full window for the finished line, or a 15 s minimum

Two ways to stop the shortened window from wrecking the Ozen model, first built behind engine constructor arguments and measured with the defaults unchanged: `finishedLineFullWindow` (option A: the finished-line pass always reads the full 30 s, live passes keep the short window) and `minimumWindowSeconds` (option B: every pass reads at least that long, 15 s here). Same 36 clips, builder-24gb emulator, 2026-12-05, pause 0.7 s, one run each (`ozenFinishedLineFullWindow`, `ozenMinimumWindow15`, 118 minutes together).

| run | fair WER | literal WER | clips with no line | median delay, end of speech to finished line |
|---|---|---|---|---|
| app, as shipped | 81.3% | 81.8% | 14 | not measured then |
| A: finished line full window | 21.6% | 23.8% | 0 | 84 s (min 81, max 107) |
| B: every pass at least 15 s | 22.2% | 24.1% | 0 | 73 s (min 70, max 86) |
| C: finished line at least 15 s, live passes short | 22.8% | 24.7% | 0 | 41 s (min 39, max 63) |
| app, every pass full window (earlier run) | 21.8% | 23.8% | 0 | not measured |
| plain whisper.cpp | 19.5% | 21.5% | 0 | |

Both options fix the garbage: the WER falls from 81% to 22%, level with the full-window run and within 2.1 to 2.7 points of plain whisper.cpp, and no clip is empty.

What the delay numbers do and do not say: they come from the emulator, which runs the model roughly 40 times slower than a phone would (one 30 s pass is tens of seconds there), so 73 to 84 s is not what a person would wait. The number is measured from the moment the harness handed the engine the first silent chunk after the clip to the moment the finished line came back, so it includes the pause wait, any live pass still running, up to three finished-line attempts, and the emulator's scheduling: the audio intake runs beside the passes, but its two cores are shared by the model's threads, the intake and the harness's own 100 ms feed. The only safe reading is the ordering: A finishes later than B on the emulator because its finished-line pass (with up to three attempts) always costs a full window, while B's passes cost half of one. The delay on a real phone needs the owner's timing check before either goes in. Live-pass cadence could not be read either: no live (unfinished) text was shown by either run on the emulator, since every pass took longer than the clip. The whole run took 98 s per clip against under 60 s for the shipped settings.

Only the Ozen model was run, since the question is the Ozen model. Both flags work for every model (the setting is in the engine, not the model), but Base and Small were not measured.

Option C (`finishedLineMinimumWindowSeconds`, 15 s, run `ozenFinishedLineMinimum15`, same emulator, one run of about 60 minutes): the finished-line pass alone reads at least 15 s and live passes keep the short window. It is 1.2 points behind A (22.8% against 21.6%) and 0.6 behind B, with no empty clip, and the finished line came out in about half the time of B and A on the emulator (order only: C < B < A). Unlike B it leaves every live pass as it is.

### C is the default for the Ozen Hebrew model

Decided 2026-12-08: option C is on whenever Android runs `ggml-ozen-a3-q5_0`, in live captions and in turning a recording into text (`FileLinePass`). Live passes are unchanged. At first Base, Small, Turbo and the ivrit.ai file kept the short window, since none of them had been measured; D35 below changed that. Base, Small and Turbo were measured later in the other eleven languages: [android-wer-fleurs-languages.md](android-wer-fleurs-languages.md).

Confirming run of the app's default path (`WerBaselineDeviceTest#ozen`, which sets no window argument), 2026-12-08, same clips and emulator, about 39 minutes: 22.8% fair / 24.7% literal, 36 of 36 clips with a line, median 42 s from end of speech to finished line (min 39, max 81). Raw output: `/srv/nas/Agents/night-shift/ozen/test-speech/app-wer/run7-d32-default/`. Recording-to-text was not run over these clips; it is covered by JVM tests of the window it asks for.

A finished line may come a little later on a slow phone. The owner's timing check on a real Android phone follows, as a confirmation.

### D35: the 15 s finished line for every model but Small

Replaced on 2026-12-09, see the section after this one.

Decided 2026-12-08: Android reads a finished line with at least 15 s of encoder window for Base, Turbo, the ivrit.ai file and Ozen Hebrew, in live captions and in turning a recording into text. Small is held back and keeps no minimum until a real phone has been timed. The 15 s is the default (`WhisperAudioContext.FINISHED_LINE_MINIMUM_SECONDS`) and `PhoneModelCatalog` sets Small to none. Live passes are unchanged.

What a person sees while a finished line is being read: the engine runs one pass at a time. The line's last live text stays on screen, still marked as being heard, and live text for anyone who keeps talking does not appear until that pass ends, so captions can look paused for those seconds. The reason is [the eleven-language run](android-wer-fleurs-languages.md): over nine languages, words wrong went from 54.7% to 22.1% with Turbo, 30.2% to 21.0% with Small and 39.7% to 33.3% with Base.

Hebrew check with Small, 36 clips, builder-48gb emulator, 2026-12-08, one run holding both `small` (which then ran with the 15 s minimum) and `smallWithoutFinishedLineMinimum`:

| Small (`ggml-small-q5_1`) | fair WER | literal WER | clips with no line | median delay, end of speech to finished line |
|---|---|---|---|---|
| no minimum (what Small does) | 74.1% | 74.7% | 0 | 5.3 s (min 1.8, max 13.2) |
| finished line at least 15 s (held back) | 57.3% | 58.6% | 0 | 10.2 s (min 4.0, max 20.3) |

Plain whisper.cpp with Small gets 53.6% literal. With the minimum Hebrew would improve a lot, but the wait about doubled on this set of mostly short sentences, and Small is the model slower phones get, so it is not on; these are emulator seconds on two cores, not what a person would wait. Base, Turbo and the ivrit.ai file were not run on these clips. Raw output: `/srv/nas/Agents/night-shift/ozen/test-speech/app-wer/run9-d35-small-hebrew/`.

### After the stale-window fix: Ozen Hebrew drops the minimum

D32 and D35 were measured while whisper.cpp let a shorter pass read leftovers of a longer one ([why long lines still failed](android-wer-fleurs-languages.md#why-long-lines-still-failed)). With that patched, the same 36 clips were run again on 2026-12-09, builder-48gb emulator, one run holding all four variants, 75 minutes:

| model | finished line | fair WER | literal WER | clips with no line | median delay, end of speech to finished line |
|---|---|---|---|---|---|
| Ozen Hebrew | at least 15 s (before) | 22.2% | 24.1% | 0 | 34.6 s (min 32.3, max 68.3) |
| Ozen Hebrew | own length + 5 s (now) | 22.8% | 24.7% | 0 | 26.3 s (min 20.7, max 54.7) |
| Small | at least 15 s | 57.7% | 59.2% | 0 | 9.4 s (min 5.6, max 45.7) |
| Small | own length + 5 s (before and now) | 56.2% | 57.5% | 0 | 5.9 s (min 3.0, max 8.5) |

The rule set for this run: drop a model's minimum if that costs no more than about 1 point of words wrong. For Ozen Hebrew it costs 0.6 points (3 words of 518), so it was dropped. Small does better without it. These are emulator seconds on two cores, not what a person would wait; no real phone was timed. Base and Turbo were not run on these clips. Raw output: `/srv/nas/Agents/night-shift/ozen/test-speech/app-wer/run10-minimum-after-patch/hebrew/`.

### After the stale-window fix: the ivrit.ai file keeps the minimum

The same 36 clips with `ggml-ivrit-large-v3-turbo.bin` (the full, uncompressed file), 2026-12-09, builder-24gb emulator, one run holding both variants (`ivritFinishedLineMinimum15`, `ivritWithoutFinishedLineMinimum`), 55 minutes:

| model | finished line | fair WER | literal WER | clips with no line | median delay, end of speech to finished line |
|---|---|---|---|---|---|
| ivrit.ai file | at least 15 s (now) | 22.4% | 24.5% | 0 | 31.3 s (min 27.7, max 87.7) |
| ivrit.ai file | own length + 5 s | 24.7% | 26.8% | 0 | 24.2 s (min 17.6, max 47.4) |

Without the minimum 12 more words are wrong, both fair and literal (about 116 to 128 of 519, and 128 to 140 of 523): 2.3 points, over the 1 point the rule allows, so the ivrit.ai file keeps the 15 s minimum. It would save about 7 s of the wait on these emulator seconds, but that is not worth the words. Not measured on a phone. Raw output: `/srv/nas/Agents/night-shift/ozen/test-speech/app-wer/run13-ivrit-minimum/`.

### Where the app's extra words go (Q147, 2026-12-09)

After the stale-window fix the app (Ozen Hebrew, own length + 5 s, run10 `no-min`) gets 117 of 519 words wrong in this analysis's scoring (22.5%; the table above counts 118 of 518), plain whisper.cpp 100 (19.3%). The 17 words, per clip, against the same weights:

| class | words | what it is |
|---|---|---|
| (c) the finished-line pass reads a shorter window | 9 | the encoder sees audio + 5 s (13 s for an 8 s line), plain whisper.cpp sees 30 s; same decoding, 100 against 109 words wrong. he-12 alone loses 5 (see "הלם" read as "אין אם") |
| (e) greedy decoding instead of beam search | 4 | the engine decodes one greedy pass per attempt (`WhisperCpp.pass`), plain whisper.cpp runs beam search 5; 100 against 104 with the full window, 109 against 113 with the short one |
| (a) the line's audio ends 0.3 s after the last speech the energy detector heard | 4 | words with a soft end are clipped ("ופוריות" read as "ופוריד" in he-01); 113 words with the whole clip against 117 |
| (a) a line cut at a comma | 3 | he-23, he-32, he-34 are two lines at a 0.7 s pause; the second line starts without the first, which costs 0, 1 and 2 words |
| (b) lines dropped by the result filter | 0 lines | 36 clips, 36 lines on screen (39 finished lines, three clips cut in two); no clip is empty. The log has no per-segment filter record, so a rejected segment inside a line that stayed on screen is not counted here; the replay below, which has no filter, gets the same 117 words wrong as the app, so a loss of words there would have to be cancelled by the other rows |
| (d) normalisation and punctuation only | 0 | checked per clip: the app's words wrong minus plain's, scored fair and literal, differ in one clip only (he-27: 0 fair, -1 literal); the totals differ by the same 2 points for both |
| (e) other, run to run | -3 | the app's per-clip words wrong (run10 `no-min`) against the `trunc-greedy-ac` replay in `run11-gap-analysis/whisper-cpp-variants/`, on the 33 clips that stayed one line: ten differ, four worse and six better for the app; the three two-line clips are the row above |

How it was measured: the clips are in `/srv/nas/Agents/night-shift/ozen/test-speech/he`, the app's finished lines are the run10 `no-min` ones, the plain transcripts are `whisper-cli` (beam 5, full window) on builder-48gb and reproduce the saved 19.3% exactly. Each row is another `whisper-cli` run on the same 36 clips: greedy (`-bs 1 -bo 1`), `-ac` set to the audio's frames + 250 (the app's margin) or 1500, and the audio cut at the point where the app's own `AudioIntake` finds the last speech, plus 0.3 s. The last of these, greedy with the short window and the cut audio, gets 117 words wrong, the same as the app, so the pieces above add up. Raw output: `/srv/nas/Agents/night-shift/ozen/test-speech/app-wer/run11-gap-analysis/`.

| whisper-cli on the 36 clips | words wrong (of 519) | fair WER |
|---|---|---|
| beam 5, 30 s window (plain) | 100 | 19.3% |
| greedy, 30 s window | 104 | 20.0% |
| beam 5, audio + 5 s | 109 | 21.0% |
| greedy, audio + 5 s, whole clip | 113 | 21.8% |
| greedy, audio + 5 s, audio cut 0.3 s after the last speech (the app) | 117 | 22.5% |
| the same, 0.5 s / 0.6 s after | 117 / 114 | 22.5% / 22.0% |
| the same, audio + 10 s / + 20 s | 118 / 112 | 22.7% / 21.6% |
| the same, 30 s window | 112 | 21.6% |

What this says: no clip loses its line to the result filter, and normalisation moves one clip by one word in the literal score only. About half of the gap is the encoder window (9 of 17), and that cannot be won back without making the finished line slower: the windows between audio + 5 s and 30 s do not behave smoothly (+10 s is no better, +20 s about as good as 30 s), and a longer window is exactly what makes the next line's first words wait (D32: finished line at the full window took twice as long on the emulator for 1.2 points). A phone whose recent live passes estimate a full pass within the 1.5 s budget over all its attempts, and that is neither in battery saver nor running hot, already gets it (`FinalPassWindow`); one with no live pass timed yet (the first line after start-up, or a line too short for a live pass) gets the short window even if it is fast. Beam search would take 4 words but costs decoder time on every attempt and needs a change in `whisper_jni.cpp`'s `pass`. Lengthening the pad after the last speech (0.3 s to 0.6 s) is free in time but took only 3 words (114 against 117) and 0.5 s took none; with 36 clips that is inside the spread between my replay and the app's own run (the -3 row), so it was not changed. The comma cuts cost 3 words in three clips. No app change came out of this.

### iPhone

The iPhone does not shorten the encoder window for any model, Ozen Hebrew included. WhisperKit's Core ML encoder takes a fixed 30 s input and the engine pads the audio to it (`WhisperKitEngine.swift` notes that every pass re-decodes a whole padded 30 s window); the decoding options carry no window-shortening setting. So the shortened-window garbage is Android-only, and the iPhone already behaves like the full-window run. Not measured on a phone here. The iPhone app's own pipeline was measured in the iOS Simulator on 2026-12-10: [iphone-wer-fleurs.md](iphone-wer-fleurs.md).

## Line-end pad and the pause that ends a line (run14)

Question: can a longer pad after the last speech (`trailingPadSeconds`, now 0.3 s) or a longer pause that ends a line (`pauseSeconds`, now 0.7 s) cut the words wrong, without making the first words or the finished line come later? Same 36 clips, Ozen Hebrew, real app pipeline (`WerBaselineDeviceTest`), builder-48gb emulator, 2026-12-09, one run per setting, the baseline twice. The pad is now a constructor argument of `OnDeviceWhisperEngine` (default 0.3, nothing changes for people; a pad longer than the pause is cut down to the pause, so it cannot reach into the next line's speech); the new tests are `ozenPad05`, `ozenPad07` and `ozenPause13`, beside `ozenPause10`.

| setting | fair words wrong | literal words wrong | clips with no line | finished lines | median wait, end of clip to finished line | median time to first words | median time to first live words |
|---|---|---|---|---|---|---|---|
| pad 0.3, pause 0.7 (now), run 1 | 117 | 128 | 0 | 39 | 37.1 s | 38.4 s | 8.9 s |
| pad 0.3, pause 0.7 (now), run 2 | 117 | 128 | 0 | 39 | 44.2 s | 40.4 s | 9.7 s |
| pad 0.5 | 119 | 129 | 0 | 39 | 33.3 s | 38.3 s | 7.8 s |
| pad 0.7 | 119 | 127 | 0 | 39 | 34.7 s | 38.6 s | 8.6 s |
| pause 1.0 | 117 | 128 | 0 | 38 | 39.9 s | 35.7 s | 10.5 s |
| pause 1.3 | 115 | 126 | 0 | 37 | 28.7 s | 32.3 s | 8.7 s |

Total words: 519 fair, 523 literal, one more than the runs above: the copy of the references those runs were scored against had two words of he-03 run together, and it was put back in line with `scripts/model-release/test-speech/he-clips.jsonl` on 2026-12-09, before this run. "First words" is the first text of any kind for a clip, counted from the start of the stream; "first live words" is the first not-yet-finished text, which only 9 to 12 of the 36 clips show at all, because on the emulator a pass takes so long that most clips go straight to the finished line. The finished-line wait is counted from the moment the last piece of the clip's WAV is fed in, which is the end of the clip and not the end of the speech: silence at the end of a clip is left out of the wait, and the speech end was not measured. These are emulator seconds on two cores; no real phone was timed.

Spread: the two baseline runs gave the same words wrong on every clip (117 and 128 both times), but the waits moved by 7 s (median finished-line wait 37.1 s against 44.2 s) and the first live words by 0.8 s. So the waits are shown to vary from run to run, and the word counts are not. Each other setting was run once. The totals differ from the baseline by at most 2 words, while single clips moved by up to 7 between settings (he-23 with pad 0.7: 1 word wrong became 8, others went down by 1 to 3). Whether 2 words would hold up on another run or another set of clips was not measured.

What it shows:
- The pad does nothing useful. 0.5 s and 0.7 s are 2 words worse on fair (he-01 gets better, 6 to 4 or 5, but he-03 and he-09 get worse, and he-23 at 0.7 s). The 3 words the plain whisper.cpp replay recovered with a 0.6 s pad are not there in the app.
- A longer pause saves nothing in words: 1.0 s is identical to now, 1.3 s is 2 words better (only he-32, 5 to 3), one clip in one run. The comma cuts (he-23, he-32, he-34) do merge with a longer pause: he-23 at 1.0 s, he-23 and he-32 at 1.3 s (finished lines 39, 38, 37), only he-34 stays cut. Merging them did not give words back: he-23 and he-34 stayed the same and he-32 went from 5 to 3 words wrong only at 1.3 s.
- The waits and first-words times at 1.3 s look shorter (28.7 s, 32.3 s) but the 7 s spread between the two baselines is as big as that gap, and a longer pause also means a person talking in turns gets several speakers in one line ([pauseSeconds](#pauseseconds): 1.0 s ran a broadcast conversation into 139 lines with 10.0% of the words wrong against 8.9% at 0.7 s).

Decision: no default changes. Neither pad lowered words wrong, and the only gain, 2 words at pause 1.3 s, is one clip in a single run, too small to pay for the risk of several speakers in one line, so pad stays 0.3 s and the pause 0.7 s. One run of pause 1.0 was lost first, when the app was uninstalled from the emulator by another job after 9 clips; it was run again and that run is the one in the table.

iPhone, from the code only: the on-device Whisper engine (`Sources/OzenPlatform/WhisperKitEngine.swift`) uses the same values, `pauseSeconds = 0.7` and `trailingPadSeconds = 0.3`, and so does the cloud engine (`Sources/OzenKit/CloudSpeechEngine.swift`). The system recognizer path (`RecognitionRequestPolicy`) ends an utterance after 1.2 s of silence, a different mechanism. Not measured on an iPhone.

Raw output, the driver script and the scoring table: `/srv/nas/Agents/night-shift/ozen/test-speech/app-wer/run14-pad-and-pause/` (one folder per run; `wer/tokens.jsonl` has every token with its time since the start of the stream and since the end of the clip, in the field named `msAfterSpeechEnd`). The first attempt at pause 1.0 is in the folder ending `-crashed-app-uninstalled`.

## CPU use

What these window settings cost in CPU, 0.4.0 against master: [android-battery-cpu.md](android-battery-cpu.md).

## Per-clip errors (fair count)

| clip | words | plain | app 0.7 s | app 0.5 s | app 1.0 s | app 0.7 s, full window |
|---|---|---|---|---|---|---|
| he-00 | 10 | 10 | 10 | 10 | 10 | 10 |
| he-01 | 16 | 4 | 6 | 25 | 6 | 5 |
| he-02 | 12 | 0 | 16 | 14 | 16 | 0 |
| he-03 | 25 | 9 | 11 | 11 | 11 | 9 |
| he-04 | 16 | 4 | 16 | 16 | 16 | 4 |
| he-05 | 19 | 1 | 19 | 19 | 19 | 2 |
| he-06 | 13 | 0 | 0 | 0 | 0 | 0 |
| he-07 | 7 | 2 | 7 | 7 | 7 | 2 |
| he-08 | 17 | 0 | 17 | 17 | 14 | 0 |
| he-09 | 19 | 7 | 72 | 19 | 19 | 7 |
| he-10 | 12 | 1 | 1 | 1 | 1 | 1 |
| he-11 | 20 | 3 | 3 | 3 | 3 | 3 |
| he-12 | 21 | 0 | 21 | 21 | 21 | 1 |
| he-13 | 11 | 4 | 5 | 5 | 5 | 1 |
| he-14 | 10 | 3 | 10 | 37 | 10 | 3 |
| he-15 | 11 | 1 | 1 | 1 | 1 | 1 |
| he-16 | 15 | 0 | 15 | 15 | 15 | 0 |
| he-17 | 12 | 1 | 12 | 12 | 12 | 1 |
| he-18 | 18 | 0 | 0 | 0 | 0 | 0 |
| he-19 | 14 | 3 | 4 | 4 | 4 | 4 |
| he-20 | 14 | 3 | 12 | 13 | 12 | 3 |
| he-21 | 15 | 2 | 15 | 15 | 15 | 2 |
| he-22 | 17 | 13 | 13 | 13 | 13 | 13 |
| he-23 | 11 | 2 | 11 | 11 | 11 | 3 |
| he-24 | 12 | 11 | 11 | 11 | 11 | 11 |
| he-25 | 8 | 0 | 2 | 1 | 2 | 1 |
| he-26 | 11 | 0 | 11 | 11 | 11 | 1 |
| he-27 | 14 | 4 | 4 | 4 | 4 | 4 |
| he-28 | 9 | 0 | 9 | 9 | 9 | 0 |
| he-29 | 14 | 0 | 14 | 14 | 14 | 0 |
| he-30 | 12 | 1 | 12 | 12 | 12 | 1 |
| he-31 | 19 | 5 | 7 | 7 | 7 | 5 |
| he-32 | 18 | 3 | 12 | 3 | 12 | 5 |
| he-33 | 14 | 4 | 10 | 10 | 10 | 5 |
| he-34 | 16 | 0 | 16 | 16 | 16 | 5 |
| he-35 | 16 | 0 | 16 | 16 | 16 | 0 |

Raw hypotheses, token logs and per-clip reports of every run: `/srv/nas/Agents/night-shift/ozen/test-speech/app-wer/` (run2: the three pause values, run3: the two cutoffs-off variants, tagged `nofilter` there, run4-fullwindow).

## Quiet sentence endings (2026-12-10)

A finished line ended 0.3 s after the last sound the loudness detector heard, and audio after that was never transcribed. These clips are very quiet, and words after a comma fall under that detector. In he-34 the finished passes got 0-2.67 s and 2.67-4.51 s of a clip where the voice model hears speech until about 5.12 s. The engine now asks the voice model (Silero, already run on every 256 ms of audio) where that voice stops before it ends a line, for at most 3 s past the loudness cut. The line-end pad (run14 above) is added after the voice end Silero finds, still cut down to the pause; the runs below used its default of 0.3 s.

The voice is followed in the model's own 32 ms readings and the line stops at the first silence as long as the pause, so a real pause is not jumped even when a slow pass holds both sentences. Before is master `a18a93c69`, after is `416f98bef`, both on builder-48gb's emulator, one run each. The wait is from the end of the clip to its last finished line; the seconds are the emulator's, not a phone's.

| model | fair wrong (519) | literal wrong (523) | clips better / worse | median wait |
|---|---|---|---|---|
| Ozen Hebrew, before | 22.5% | 24.5% | | 36.8 s |
| Ozen Hebrew, after | 20.4% | 22.4% | 5 / 0 | 36.8 s |
| Base, before | 78.2% | 79.0% | | 2.5 s |
| Base, after | 77.5% | 79.3% | 4 / 4 | 2.6 s |

Ozen Hebrew, fair words wrong in the clips that changed: he-34 4 to 0, he-12 7 to 5, he-26 2 to 0, he-01 6 to 4, he-32 5 to 4. Base's worse clips are he-10 (11 to 12 of 12), he-23 (11 to 13 of 11), he-26 (6 to 7 of 11) and he-32 (11 to 13 of 18), where Base gets most words wrong either way. Raw output: `/srv/nas/Agents/night-shift/ozen/test-speech/app-wer/run19-android-quiet-endings/`.

## The voice model's memory over a quiet stretch (2026-12-11)

Silero keeps a memory from one 256 ms chunk to the next. Chunks below the silence floor are not scored (to save battery), so after a quiet stretch it still held what it heard before. Now it is cleared once three silent chunks (0.77 s) have passed in a row, the way a new stream starts.

`WerBaselineDeviceTest` starts the voice model afresh for every clip, so it cannot show this. A second, temporary test did: each clip got the memory the clip before it left behind, as in a captioning session that stays on through a quiet room. Same 36 clips, Ozen Hebrew, builder emulators, one run each, master `4518fde62`.

| voice memory | master | cleared at the first silent chunk | cleared after three (now) |
|---|---|---|---|
| new for each clip, fair wrong (519) | 20.4% (106) | 20.6% (107) | 20.4% (106) |
| carried between clips, fair wrong (519) | 32.0% (166), 4 clips with no line | 20.6% (107) | 20.4% (106) |
| carried, clips better / worse than master | | 8 / 0 | 8 / 0 |
| carried, median wait, end of clip to finished line | 31.4 s (32 clips with a line) | 31.9 s | 31.4 s |

Clearing at the very first silent chunk also cleared it inside a sentence: he-23 got one word worse here, and on the iPhone he-15 lost two more words with its second line ([iPhone](iphone-wer-fleurs.md#the-voice-models-memory-over-a-quiet-stretch-2026-12-11)). Waiting for three chunks gives the same words on all 36 clips as master when the memory is new for each clip.

What this does not show: no real room or phone was recorded. A room above the floor (-66 dBFS) is scored as before and nothing changes there. Base, Small and other languages were not run. Waits are emulator seconds. Raw output: `/srv/nas/Agents/night-shift/ozen/test-speech/app-wer/run25-silero-reset-on-silence/`.

## The nightly guard

The [Nightly guards workflow](../.github/workflows/android-wer-nightly.yml) is scheduled for 04:17 UTC, two hours after the Android device tests. It has its own GitHub-hosted runner and emulator. You can also run it from the Actions tab. It builds the selected revision from source, puts the Ozen Hebrew model and the 36 clips on the emulator, and runs `WerBaselineDeviceTest#ozen` with the on-device engine's default settings. It scores the result with `wer.py` and compares it with [the baseline](../scripts/model-release/wer-baseline.json) through `scripts/model-release/wer_guard.py`. The step fails when

- the fair words-wrong score rose by 2.0 points or more over the baseline (11 more wrong words of 519), or
- a clip has no result (the run never got to it, or a test crashed), or
- more clips came back with no text than the baseline had (0 now; an empty clip still counts as all its words wrong, and the guard names it), or
- the clips are not exactly the ones the baseline holds: the clip list `scripts/model-release/test-speech/he-clips.jsonl` must have the same file names, the same audio checksum for each (the SHA-256 of the FLEURS recording), and the run must have scored the same normalised reference words for each (a SHA-256 of them is in the baseline) and the same number of them. A reference that changed but kept its word count fails too.

The guard sees the scored output of `wer.py`, not the audio: the audio is checked through the checksums in the clip list, which `fetch-test-speech.sh` verifies when it makes the clips.

It prints every clip that got worse, with the words expected and heard, and the job summary shows the same. The whole per-clip output (`hypotheses.jsonl`, the token logs, one report per clip, `wer-table.txt`, the instrument and log files) is the run's `android-wer-results` artifact, kept on every run, failed or not.

The clips are never committed. `scripts/device-tests/provision-wer-clips.sh` makes them from the FLEURS archive with `fetch-test-speech.sh`, which checks the SHA-256 of every source recording, and keeps them in `~/ozen-wer-clips` (cached on the runner like the models; the model files are the device tests' cache, made by `provision-assets.sh`). On a builder laptop: `bash scripts/device-tests/provision-wer-clips.sh` (needs ffmpeg), or point `OZEN_WER_CLIPS` at an existing copy such as `/srv/nas/Agents/night-shift/ozen/test-speech/he`.

Baseline (`scripts/model-release/wer-baseline.json`, 2026-12-10, `416f98bef`, builder-48gb emulator): Ozen Hebrew 20.4% fair (519 words) / 22.4% literal, 36 of 36 clips with a line. The baseline before it was 22.5% / 24.5% (2026-12-09, master `4c3bc79be`). The quiet-endings "before" run above, on master `a18a93c69`, measured the same 22.5% / 24.5%: the commits between the two change cloud captions, the model notes and the ivrit.ai file's minimum, not how the phone engine runs the Ozen Hebrew model. So the difference is the quiet sentence endings above.

### Changing the baseline on purpose

Only for a change whose effect on the words-wrong score was measured and reviewed: a new Hebrew model file, a change to the engine's windows, filter or pauses, or to the scoring in `wer.py` (which also changes the clip counts the guard checks). A drop of 2.0 points or more is never "updated away" to make a run green: find the change that did it, or measure and review it as a deliberate trade, and say so in the pull request.

1. Run “Nightly guards” on the change's branch and extract the `wer` directory from `android-wer-results` into `android/app/build/`. Alternatively, with `remote.sh` on your path and the 36 clips already on the builder, check that its test emulator is free and run this from the repository root. The runner uninstalls Ozen and its tests from the emulator, removing their data.

       remote.sh -H builder-48gb -g android/app/build/wer -- \
           /home/shrek/ozen-tools/env env OZEN_WER_CLIPS=/srv/nas/Agents/night-shift/ozen/test-speech/he \
           WER_TESTS=com.arbelonson.ozen.whisper.WerBaselineDeviceTest#ozen \
           STALL_MINUTES=100 bash scripts/model-release/android-wer.sh 120

2. Check out the revision that produced the results so that `HEAD` identifies the tested code. Write the new baseline from that run's output.

       python3 -I scripts/model-release/wer_guard.py write android/app/build/wer/ggml-ozen-a3-q5_0-pause0.7-app-he/wer.txt android/app/build/wer/hypotheses.jsonl scripts/model-release/wer-baseline.json --commit $(git rev-parse HEAD)

   It refuses unless the run scored exactly the clips of `scripts/model-release/test-speech/he-clips.jsonl`, each with a result. The file holds the model, the clip set, the fair and literal percentages, the date, the commit, every clip's wrong words, and a SHA-256 of its normalised reference words and of its audio (from the clip list), so a changed reference or clip fails the guard even when its word count did not change, and a later failure can name the clips.
3. Put both numbers, the run and what changed in the pull request, and add a row to this page. The baseline is reviewed like code: the diff of `wer-baseline.json` is the claim "this is the new normal".

The guard's own tests are `scripts/model-release/test_wer_guard.py` (run in `ci.yml` with the other model-release tests): +2.0 points fails, +1.9 passes, and a missing, extra or changed clip fails loudly.

## Running it

To compare three pause lengths, use a builder with the 36 clips and a free test emulator. The runner removes Ozen's data on the emulator. With the remote builder helper `remote.sh` on your path, run this from the repository root.

    c=com.arbelonson.ozen.whisper.WerBaselineDeviceTest
    remote.sh -H builder-24gb -g android/app/build/wer-table.txt -- \
        /home/shrek/ozen-tools/env env OZEN_WER_CLIPS=/srv/nas/Agents/night-shift/ozen/test-speech/he \
        WER_TESTS="$c#ozen,$c#ozenPause05,$c#ozenPause10" \
        STALL_MINUTES=150 bash scripts/model-release/android-wer.sh 200

`run-instrument.sh` pushes `OZEN_WER_CLIPS` (the wav files and its `refs.jsonl`) to the app's `files/wer-clips`, which the test reads in place of the bundled five clips. `ozenWithoutCutoffs` and `ozenWithoutCutoffsOrVoiceCheck` turn off the filter's no-speech, confidence and repetition cutoffs, while its lists of phrases the model invents on silence (credits, thank-yous) still apply. The three pause values took about 90 minutes. Each finished clip writes a result to `instrument.txt`. `STALL_MINUTES` sets the longest wait without output (20 minutes by default).

`ozen` sets no window argument, so it runs the app's default for the model (no minimum since 2026-12-09); `ozenFinishedLineMinimum15` and `ozenWithoutFinishedLineMinimum` name the two values outright.

The pause is now a constructor argument of `OnDeviceWhisperEngine` (default 0.7 s, unchanged), so the test can set it. The full-window run used a local change to `WhisperAudioContext.frames` (always return `FULL_FRAMES`) that is not part of this change.
