# Android speech engine on FLEURS clips in the other eleven languages

10 FLEURS test clips each in Amharic, Arabic, German, English, Spanish, French, Hindi, Portuguese, Russian, Ukrainian and Chinese (110 clips, 20.9 minutes, CC BY 4.0, listed with their checksums in `scripts/model-release/test-speech/other-clips.jsonl`). Run on 2026-12-08. The question is the one [the Hebrew report](android-wer-fleurs.md) raised: does the shortened encoder window, which broke the Ozen Hebrew model, also hurt the models used for other languages? It does.

**Since 2026-12-08 Android reads a finished line with at least 15 s of encoder window for Base, Turbo, the ivrit.ai file and Ozen Hebrew**, in live captions and in turning a recording into text. **Small is held back** and keeps no minimum until a real phone has been timed (see Decision). Live passes are unchanged. In the tables below, "no minimum" is how the app behaved when this was run, and how Small still behaves. Pooled over the nine readable languages, words wrong, plain / no minimum / 15 s: Turbo 4.9 / 54.7 / 22.1, Small 13.9 / 30.2 / 21.0, Base 23.2 / 39.7 / 33.3.

Three ways of reading the same clips:

- **plain**: whisper.cpp 1.9.5's `whisper-cli` on the whole clip, on a laptop (full 30 s window, its default beam search).
- no minimum (the default when this was run): the app's engine on builder-24gb's x86_64 emulator (2 cores), as `WerBaselineDeviceTest` runs it: real time, voice check, live passes, finished-line pass, result filter. None of these three models had a minimum window then, so the finished line read its own length plus 5 s.
- **15 s finished line**: the same, with `finishedLineMinimumWindowSeconds = 15` (what #925 gave the Ozen Hebrew model, and every model but Small reads now).

## Which model a person gets

The three general models are offered in all eleven languages, with one rating for all of them (`PhoneModelCatalog`: Turbo 5, Small 3, Base 2). Turbo is the catalog's default. The onboarding speed test then picks the most accurate model that keeps up: by `PhoneModelEstimate`, Turbo needs about 330 GFLOPS, Small about 53, Base about 12. Its own comment puts a flagship chip near 250, so most tested phones land on Small or Base, and Turbo is for the fastest phones, phones whose speed was never measured and have the memory for it, and people who choose it. All three were measured.

## Result

Percent of words wrong, "fair / literal". Chinese is counted by character. Over 100% means the model wrote more wrong words than the sentence has.

### Turbo (`ggml-large-v3-turbo-q5_0`)

| language | words | plain fair / literal | no minimum fair / literal | 15 s finished line fair / literal | empty clips: plain, no minimum, 15 s |
|---|---|---|---|---|---|
| Amharic (am) | 177 | 197.2 / 197.2 | 100.0 / 100.0 | 100.0 / 100.0 | 0, 6, 5 |
| Arabic (ar) | 187 | 15.0 / 19.8 | 35.3 / 38.5 | 26.2 / 29.9 | 0, 1, 0 |
| German (de) | 208 | 6.7 / 6.7 | 39.9 / 39.9 | 26.0 / 26.0 | 0, 1, 0 |
| English (en) | 216 | 3.2 / 3.2 | 41.2 / 41.2 | 7.4 / 7.4 | 0, 1, 0 |
| Spanish (es) | 240 | 2.9 / 2.9 | 54.6 / 54.6 | 16.7 / 16.7 | 0, 1, 0 |
| French (fr) | 226 | 4.4 / 4.4 | 97.3 / 97.3 | 32.3 / 32.3 | 0, 1, 0 |
| Hindi (hi) | 280 | 32.5 / 32.5 | 83.9 / 83.9 | 72.9 / 72.9 | 0, 2, 1 |
| Portuguese (pt) | 237 | 1.7 / 1.7 | 24.1 / 24.1 | 10.1 / 10.1 | 0, 0, 0 |
| Russian (ru) | 195 | 4.1 / 4.6 | 58.5 / 58.5 | 39.5 / 39.5 | 0, 2, 0 |
| Ukrainian (uk) | 204 | 4.4 / 4.4 | 57.4 / 57.4 | 29.4 / 29.4 | 0, 1, 0 |
| Chinese (zh) | 344 | 3.8 / 3.8 | 72.4 / 72.4 | 18.0 / 18.0 | 0, 3, 0 |
| nine languages together (without am, hi) | 2057 | 4.9 / 5.3 | 54.7 / 55.0 | 22.1 / 22.5 | all eleven: 0, 19, 6 |

### Small (`ggml-small-q5_1`)

| language | words | plain fair / literal | no minimum fair / literal | 15 s finished line fair / literal | empty clips: plain, no minimum, 15 s |
|---|---|---|---|---|---|
| Amharic (am) | 177 | 111.9 / 111.9 | 107.3 / 107.3 | 105.6 / 105.6 | 0, 1, 2 |
| Arabic (ar) | 187 | 24.6 / 28.3 | 41.7 / 45.5 | 35.3 / 39.0 | 0, 0, 0 |
| German (de) | 208 | 10.6 / 10.6 | 19.2 / 19.2 | 13.9 / 13.9 | 0, 0, 0 |
| English (en) | 216 | 5.1 / 5.1 | 19.4 / 19.4 | 8.8 / 8.8 | 0, 0, 0 |
| Spanish (es) | 240 | 5.4 / 5.4 | 8.3 / 8.3 | 7.9 / 7.9 | 0, 0, 0 |
| French (fr) | 226 | 13.7 / 13.7 | 41.6 / 41.6 | 21.2 / 21.2 | 0, 0, 0 |
| Hindi (hi) | 280 | 59.6 / 59.6 | 96.8 / 96.8 | 91.1 / 91.1 | 0, 1, 3 |
| Portuguese (pt) | 237 | 8.0 / 8.0 | 16.0 / 16.0 | 8.9 / 8.9 | 0, 0, 0 |
| Russian (ru) | 195 | 14.4 / 14.9 | 43.6 / 43.6 | 26.7 / 26.7 | 0, 0, 0 |
| Ukrainian (uk) | 204 | 13.7 / 13.7 | 45.1 / 45.1 | 28.9 / 28.9 | 0, 0, 0 |
| Chinese (zh) | 344 | 25.6 / 25.6 | 38.4 / 38.4 | 34.3 / 34.3 | 0, 0, 0 |
| nine languages together (without am, hi) | 2057 | 13.9 / 14.3 | 30.2 / 30.5 | 21.0 / 21.3 | all eleven: 0, 2, 5 |

### Base (`ggml-base-q5_1`)

| language | words | plain fair / literal | no minimum fair / literal | 15 s finished line fair / literal | empty clips: plain, no minimum, 15 s |
|---|---|---|---|---|---|
| Amharic (am) | 177 | 137.3 / 137.3 | 124.9 / 124.9 | 129.9 / 129.9 | 0, 0, 0 |
| Arabic (ar) | 187 | 47.6 / 49.2 | 58.3 / 62.0 | 58.3 / 60.4 | 0, 0, 0 |
| German (de) | 208 | 23.6 / 23.6 | 39.9 / 39.9 | 30.8 / 30.8 | 0, 0, 0 |
| English (en) | 216 | 6.9 / 6.9 | 12.5 / 12.5 | 9.3 / 9.3 | 0, 0, 0 |
| Spanish (es) | 240 | 9.2 / 9.2 | 18.3 / 18.3 | 17.9 / 17.9 | 0, 0, 0 |
| French (fr) | 226 | 20.8 / 20.8 | 59.7 / 59.7 | 35.8 / 35.8 | 0, 0, 0 |
| Hindi (hi) | 280 | 107.1 / 107.1 | 102.9 / 102.9 | 100.7 / 100.7 | 0, 0, 0 |
| Portuguese (pt) | 237 | 8.4 / 8.4 | 23.2 / 23.2 | 18.1 / 18.1 | 0, 0, 0 |
| Russian (ru) | 195 | 23.6 / 24.1 | 45.1 / 45.1 | 42.1 / 42.1 | 0, 0, 0 |
| Ukrainian (uk) | 204 | 35.8 / 35.8 | 57.4 / 57.4 | 58.8 / 58.8 | 0, 0, 0 |
| Chinese (zh) | 344 | 33.7 / 33.7 | 46.2 / 46.2 | 35.8 / 35.8 | 0, 0, 0 |
| nine languages together (without am, hi) | 2057 | 23.2 / 23.4 | 39.7 / 40.1 | 33.3 / 33.5 | all eleven: 0, 0, 0 |

## What this says

**The shortened window hurts these languages too.** With a 15 s finished line, the nine languages the models can read at all go from 54.7% to 22.1% of words wrong with Turbo, from 30.2% to 21.0% with Small and from 39.7% to 33.3% with Base.

**Without a minimum the app was far worse than plain whisper.cpp:**

- Turbo: every language where Turbo works at all. French 97.3% against 4.4%, Chinese 72.4% against 3.8%, Russian 58.5% against 4.1%, Spanish 54.6% against 2.9%, Ukrainian 57.4% against 4.4%, Hindi 83.9% against 32.5%, English 41.2% against 3.2%, German 39.9% against 6.7%, Portuguese 24.1% against 1.7%, Arabic 35.3% against 15.0%. 19 of 110 clips ended with no line at all. Without a minimum, Turbo did worse in the app than Small (54.7% against 30.2% over the nine languages) although plain it is far better (4.9% against 13.9%).
- Small: French (41.6% against 13.7%), Russian (43.6% against 14.4%), Ukrainian (45.1% against 13.7%) and Hindi (96.8% against 59.6%); smaller gaps in Arabic, English, Chinese, German and Portuguese. Spanish is close (8.3% against 5.4%).
- Base: French (59.7% against 20.8%), Russian (45.1% against 23.6%) and Ukrainian (57.4% against 35.8%); smaller gaps in German, Portuguese, Chinese, Arabic, Spanish and English.

A typical failure (Small, French, no minimum): the sentence about Romanticism and cultural determinism ends as "Le romantic présenté un important de déten de la vidéo."

**Amharic does not work on any of the three, and Hindi is poor on all but Turbo.** Plain whisper.cpp itself gets 112% to 197% of Amharic words wrong: Base writes it mostly in Arabic or Latin letters, Small in Hebrew or Latin letters, Turbo repeats one syllable or word. Base writes Hindi in Latin and Arabic letters (107% plain); Small gets 59.6% plain, Turbo 32.5%. The window setting does not fix that. Both languages are left out of the "nine languages" rows.

**The 15 s finished line does not close the gap for Turbo.** It leaves 22.1% against 4.9% plain. By clip length, over the nine languages:

| clips | number | Turbo plain | Turbo no minimum | Turbo 15 s |
|---|---|---|---|---|
| 10 s or shorter | 34 | 6.2% | 56.3% | 9.5% |
| longer than 10 s | 56 | 4.1% | 53.9% | 28.7% |

A 15 s minimum changes nothing for a line longer than 10 s, which already reads its length plus 5 s. So the setting reaches short lines well and long lines only where the app cut the clip into shorter ones. 14 clips stayed at least 40% wrong with the 15 s finished line while plain whisper.cpp got at most 15% wrong; all are longer than 10 s. `whisper-cli` given the app's window sizes for the whole clip (`-ac`) reads those 14 correctly, both with beam search (5.3% wrong, 3.8% at 30 s) and greedy (4.1%, 4.1% at 30 s). So the window length alone does not explain what is left; the cause was found afterwards (see below). Neither a longer minimum nor the full window was run inside the app.

## Why long lines still failed

Found and fixed on 2026-12-08, after the run above. **The cause was in whisper.cpp 1.9.5, not in the app's decoding settings: a pass with a shorter encoder window than an earlier one read leftovers of that earlier pass.** Both attention steps (the encoder's own and the decoder's look at the audio) read their buffers rounded up to a multiple of 256 rows but write only the window's rows, so the rows in between kept the longer window's values. The app changes the window with every pass, so after any longer pass the next shorter one could decode into a loop or lose words. `whisper-cli` with the same window sizes read the 14 clips correctly only because it ran each clip in a new process.

What the 14 clips looked like in the 110-clip run, with the 15 s minimum: six broken up word by word with commas and misspellings, some ending in a repeat (de-05, de-08, de-09, es-09, ru-01, uk-06); six stopping early, down to a single character (fr-03, fr-07, ru-04, ru-05, uk-07, zh-05); one writing a different, repeating sentence (es-08); and one with the right words in Traditional characters (zh-04). None was empty or wholly in another language, and no names prompt was in use.

The fix is `android/app/src/main/cpp/whisper-stale-window.patch`: those buffers are cleared before each encoder run (about 40 MB for Turbo), which leaves them as a newly loaded model has them. `WhisperCppWindowDeviceTest` checks that a short line decodes the same before and after a longer one; it failed without the patch.

The 14 clips, Turbo, the app on builder-48gb's emulator, one run each (these 14 alone, so the passes before each clip differ from the 110-clip run, where each of them was at least 40% wrong):

| | words wrong (fair) | clips with no text before the finished line | median delay, end of speech to finished line |
|---|---|---|---|
| before the patch | 17.9% | 7 of 14 | 55.7 s |
| with the patch | 3.8% | 3 of 14 | 55.6 s |

`whisper-cli` decoding greedily with the app's window sizes got 4.1% of these words wrong. With the patch, the first words of 7 clips appeared while the clip was still playing, against 1 before: live passes had been looping and their text was thrown away.

The other differences from plain whisper.cpp were ruled out by repeating the finished-line pass natively on the laptop, one pass per clip on a model that had just done a full-window pass. Without the patch, words wrong were 193% as the app decodes, 200% without the volume boost (`SpeechGain`), 193% allowing several segments, 176% with timestamps and 4.1% with the full 30 s window. With the patch, the app's settings gave 4.4%. The runs had no names prompt, the finished line has no token limit, and every clip stayed one line, so neither the prompt, a token limit nor a cut at a pause was involved.

**The 15 s minimum was mostly working around this**, because it keeps most finished lines at one window size. A native check of single finished-line passes, short and 15 s windows taken in turn (no voice check, retries or result filter, so not the app's numbers):

| model and clips | own length + 5 s, before | at least 15 s, before | own length + 5 s, patched | at least 15 s, patched |
|---|---|---|---|---|
| Ozen Hebrew, 36 Hebrew clips | 237.8% | 20.4% | 20.8% | 20.8% |
| Small, 36 Hebrew clips | 84.2% | 57.2% | 57.6% | 55.9% |
| Turbo, 23 clips of 10 s or shorter (de, es, fr, ru, uk, zh) | not run | not run | 6.3% | 14.3% (one French clip repeats itself) |

Not done: the 110-clip tables above have not been run again with the patch, the minimum has not been run without it in the patched app on short clips, and no real phone was timed.

**Recommendation:** run the short clips in the patched app with and without the 15 s minimum. If they match, as the native check suggests, drop the minimum: finished lines would come sooner, and Small gets its Hebrew gain without the wait it was held back for.

## Delay

Median time from the end of speech to the last finished line, over the 110 clips:

| model | no minimum | 15 s finished line |
|---|---|---|
| Base | 2.0 s | 2.1 s |
| Small | 7.7 s | 8.6 s |
| Turbo | 62.4 s | 66.6 s |

These are emulator seconds on two cores. Read them as an ordering and a rough ratio, not as what a person would wait. A real phone's timing has not been measured.

## Limits

- 10 clips, about 200 words, per language, one run each. A difference of a few points in one language means nothing; the large gaps do.
- The emulator never gets fast enough for `FinalPassWindow` to give a finished line the full 30 s window. A phone that does (a full pass within 1.5 s over all its attempts) reads some finished lines in full already, so for it the "no minimum" column is too pessimistic, mostly on short lines. Live (unfinished) text keeps the short window on every phone. How often a real phone takes the full window was not measured.
- Plain whisper.cpp uses beam search; the app decodes greedily.
- The fair score for these languages only evens out writing: case, punctuation, digit scripts, decimal commas, Arabic vowel marks and alef forms, Russian "yo". It does not turn number words into digits.
- Chinese: Base and Small often write Traditional characters, which count as errors against the Simplified references. Of the Han characters heard, those outside the Simplified GB2312 set were 22% for Base and 15% for Small (plain), 5% to 22% in the app, and 0% to 12% for Turbo. Their Chinese numbers overstate misread words, and a variant that writes more text can pick up more of these.
- Hebrew was run in the app afterwards with Small only: 74.1% of words wrong without the minimum, 57.3% with it ([the Hebrew report](android-wer-fleurs.md#d35-the-15-s-finished-line-for-every-model)). Base, Turbo and the ivrit.ai file were not run on Hebrew.
- Recording-to-text was not run over any clips; JVM tests cover the window it asks for.

## Decision

Decided 2026-12-08 (D35): the finished line reads at least 15 s (`WhisperAudioContext.FINISHED_LINE_MINIMUM_SECONDS`) for Base, Turbo, the ivrit.ai file and Ozen Hebrew. Small keeps no minimum (`PhoneModelCatalog`) until a real phone has been timed.

What a person sees while a finished line is being read: the engine runs one pass at a time. The line's last live text stays on screen, still marked as being heard, and live text for anyone who keeps talking does not appear until that pass ends, so captions can look paused for those seconds. A longer window makes that pass longer.

Why Small is held back: it is the model slower phones get, and on the emulator its finished-line wait on the Hebrew clips doubled, 5.3 s to 10.2 s. What it would gain once a phone shows the wait is acceptable: Hebrew 74.1% to 57.3% of words wrong, and over the nine languages here 30.2% to 21.0%.

Decided 2026-12-08 (D36): the phone models stay offered for Amharic, and Base for Hindi, with a plain note beside them; neither is shown as recommended there, and their accuracy is rated 0. The home computer writes languages other than Hebrew with `large-v3-turbo`, the same weights that failed Amharic here, so the Amharic note does not point to it. No home computer or cloud service was measured on Amharic.

Still open:

1. Time a real phone, then decide about Small.
2. Run these clips again with the whisper.cpp patch above, and decide whether the 15 s minimum is still needed.

## Running it

    bash scripts/model-release/fetch-test-speech.sh --other

writes the 110 wav files, `refs.jsonl` (with a `language` per clip) and the licence notes in `manifest.json` to `/srv/nas/Agents/night-shift/ozen/test-speech/other`. Then, on a builder laptop, with a models folder of its own so Turbo is not left in `~/ozen-models`:

    c=com.arbelonson.ozen.whisper.WerBaselineDeviceTest
    OZEN_MODELS_DIR=$PWD/android/app/build/wer-models \
    OZEN_WER_CLIPS=/srv/nas/Agents/night-shift/ozen/test-speech/other \
    WER_TESTS=$c#turboWithoutFinishedLineMinimum,$c#turbo STALL_MINUTES=40 \
    bash scripts/model-release/android-wer.sh 480

The other tests are `small`, `smallFinishedLineMinimum15`, `base` and `baseFinishedLineMinimum15`. Since D35 `turbo` and `base` run the 15 s minimum and `small` runs without one; for the "no minimum" columns run `turboWithoutFinishedLineMinimum`, `small` (or `smallWithoutFinishedLineMinimum`) and `baseWithoutFinishedLineMinimum`. Small and Base, both ways, took 2 h 15 min on builder-24gb; Turbo both ways took 4 h 30 min. Each finished clip is also written to `instrument.txt`, so the run is not taken for stalled and a run cut short keeps what it had.

Raw outputs of this run: `/srv/nas/Agents/night-shift/ozen/test-speech/app-wer/run8-other-languages/` (`small-base`, `turbo`, `plain`, and the two window sweeps `plain-audio-ctx` and `plain-audio-ctx-greedy`).
