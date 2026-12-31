# Android speech engine on FLEURS clips in the other eleven languages

10 FLEURS test clips each in Amharic, Arabic, German, English, Spanish, French, Hindi, Portuguese, Russian, Ukrainian and Chinese (110 clips, 20.9 minutes, CC BY 4.0, listed with their checksums in `scripts/model-release/test-speech/other-clips.jsonl`). Run on 2026-12-08. The question is the one [the Hebrew report](android-wer-fleurs.md) raised: does the shortened encoder window, which broke the Ozen Hebrew model, also hurt the models used for other languages? It does.

**All 110 clips were run again after the patch, on 2026-12-11: [see below](#all-110-clips-again-2026-12-11).**

After [the second run](#second-run-after-the-patch) on 2026-12-09, **only Turbo and the ivrit.ai file kept a 15 s minimum for a finished line**. Ozen Hebrew, Small and Base used the line's own length plus 5 s. A fast, cool phone could use the full 30 s window instead (see `FinalPassWindow`). These settings applied to finished lines in live captions and in turning a recording into text. Live passes used the short window with every model.

The tables just below are from the first run, before the whisper.cpp patch. They overstate what the minimum gains. In them, "no minimum" is how the app behaved when they were run. Pooled over the nine readable languages, words wrong, plain / no minimum / 15 s: Turbo 4.9 / 54.7 / 22.1, Small 13.9 / 30.2 / 21.0, Base 23.2 / 39.7 / 33.3.

Three ways of reading the same clips:

- **plain**: whisper.cpp 1.9.5's `whisper-cli` on the whole clip, on a laptop (full 30 s window, its default beam search).
- no minimum (the default when this was run): the app's engine on builder-24gb's x86_64 emulator (2 cores), as `WerBaselineDeviceTest` runs it: real time, voice check, live passes, finished-line pass, result filter. None of these three models had a minimum window then, so the finished line read its own length plus 5 s.
- **15 s finished line**: the same, with `finishedLineMinimumWindowSeconds = 15` (what #925 gave the Ozen Hebrew model, and every model but Small read from 2026-12-08).

## Which model a person gets

At the first run, the three general models had the same ranking in all eleven languages (`PhoneModelCatalog` ranked Turbo 5, Small 3 and Base 2). Turbo was the catalog's default. The onboarding speed test picked the most accurate model that kept up. `PhoneModelEstimate` put Turbo at about 330 GFLOPS, Small at 53 and Base at 12, with a flagship chip near 250. Most tested phones landed on Small or Base. All three models were measured.

The [Android source](../android/core/src/main/kotlin/com/arbelonson/ozen/core/PhoneModelCatalog.kt) also considers which models can write the language, the phone's memory and [measured error rates](../android/core/src/main/kotlin/com/arbelonson/ozen/core/MeasuredAccuracy.kt) where available. For help choosing a model, see [The speech model](getting-started.md#the-speech-model).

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

**Amharic does not work on any of the three, and Hindi was poor on all but Turbo.** Hindi was measured again after the patch: [see below](#hindi-after-the-patch). Plain whisper.cpp itself gets 112% to 197% of Amharic words wrong: Base writes it mostly in Arabic or Latin letters, Small in Hebrew or Latin letters, Turbo repeats one syllable or word. Base writes Hindi in Latin and Arabic letters (107% plain); Small gets 59.6% plain, Turbo 32.5%. The window setting does not fix that. Both languages are left out of the "nine languages" rows.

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

Not done then: the 110-clip tables above have not been run again with the patch, and no real phone was timed.

The short clips were then run in the patched app with and without the 15 s minimum: [second run](#second-run-after-the-patch). Turbo did not match the native check, which had no voice check, retries or result filter.

## Second run, after the patch

Run on 2026-12-09 on builder-24gb's emulator with the patched engine, in the whole app pipeline, with and without the 15 s minimum. The minimum can only change a line shorter than 10 s, so the clips are all 34 clips of 10 s or shorter in the nine readable languages (707 words), the ones it affects most. Words wrong, fair / literal:

| model | at least 15 s | own length + 5 s | empty clips | median delay, end of speech to finished line: 15 s, without |
|---|---|---|---|---|
| Turbo | 7.9% / 8.8% | 9.8% / 10.2% | 0 both | 40.5 s, 34.2 s |
| Base | 31.1% / 31.5% | 30.8% / 31.3% | 0 both | 1.9 s, 1.8 s |

| language (clips) | words | Turbo 15 s | Turbo without | Base 15 s | Base without |
|---|---|---|---|---|---|
| Arabic (4) | 59 | 25.4% | 28.8% | 59.3% | 62.7% |
| German (3) | 57 | 8.8% | 10.5% | 31.6% | 28.1% |
| English (6) | 117 | 6.8% | 13.7% | 8.5% | 13.7% |
| Spanish (2) | 39 | 2.6% | 2.6% | 2.6% | 2.6% |
| French (5) | 105 | 9.5% | 11.4% | 43.8% | 43.8% |
| Portuguese (1) | 21 | 0.0% | 0.0% | 0.0% | 0.0% |
| Russian (3) | 49 | 12.2% | 12.2% | 24.5% | 24.5% |
| Ukrainian (4) | 67 | 9.0% | 9.0% | 46.3% | 44.8% |
| Chinese (6) | 193 | 2.6% | 2.6% | 34.7% | 31.1% |

The rule: drop a model's minimum if that costs no more than about 1 point of words wrong.

- **Base: dropped.** 0.3 points better without it. 15 clips differed, in both directions.
- **Turbo: kept.** 1.9 points worse without it (13 words). Seven clips differed and every one was worse without the minimum, one English clip by 6 words. Longer lines would dilute this: if the other 56 clips of the nine languages read the same both ways, which was not run, the cost over all 90 would be about 0.6 points.
- **The ivrit.ai file: kept.** On the 36 Hebrew clips it loses 2.3 points of words wrong without the minimum (22.4% to 24.7% fair, 24.5% to 26.8% literal) and waits about 7 s less ([the Hebrew report](android-wer-fleurs.md#after-the-stale-window-fix-the-ivritai-file-keeps-the-minimum)).
- Ozen Hebrew and Small were run on Hebrew: [the Hebrew report](android-wer-fleurs.md#after-the-stale-window-fix-ozen-hebrew-drops-the-minimum). Ozen Hebrew's minimum was dropped too.

The 110-clip tables above were not run again then. Raw output: `/srv/nas/Agents/night-shift/ozen/test-speech/app-wer/run10-minimum-after-patch/short/`; the clips are in `.../test-speech/other-short/`.

## Hindi after the patch

Run on 2026-12-09 on builder-48gb's emulator with the patched engine (`whisper-stale-window.patch`) and today's finished-line windows (Turbo 15 s minimum, Small and Base none), through the whole app pipeline as in [the second run](#second-run-after-the-patch): the 10 Hindi clips (127 s, 280 words), one run each. The first run's Hindi numbers were made before both fixes. Words wrong, fair / literal:

| model | plain whisper.cpp | first run, no minimum | first run, 15 s | after the patch, today's default | empty clips (first run no minimum / 15 s -> now) | clips at least 40% wrong |
|---|---|---|---|---|---|---|
| Turbo | 32.5% | 83.9% | 72.9% | 50.4% / 50.4% | 2 / 1 -> 1 | 5 of 10 |
| Small | 59.6% | 96.8% | 91.1% | 79.3% / 79.3% | 1 / 3 -> 3 | 10 of 10 |
| Base | 107.1% | 102.9% | 100.7% | 103.6% / 103.6% | 0 / 0 -> 0 | 10 of 10 |

- **Turbo** went from 72.9% to 50.4% (83.9% without the minimum). It writes Devanagari with many misspelt words, and it is still well behind plain whisper.cpp (32.5%). One clip (hi-05) came out empty with Turbo and with Small.
- **Small** went from 91.1% to 79.3% (96.8% to 79.3% with its default, no minimum). It writes Devanagari, spelling words by their sound; 3 of the 10 clips ended with no line (hi-05, hi-07, hi-09) and a fourth with two words (hi-06).
- **Base** is unchanged: 103.6%, every clip in Latin or Urdu letters. Confirmed unable to write Hindi.
- The patch helped the two larger models by 12 to 22 points but did not bring them near plain whisper.cpp. Not run: Hindi without the 15 s minimum for Turbo, or with it for Small.

The rule used to decide what the app says (`PhoneModelLanguage`): the doc's own bar for a failed clip is at least 40% of its words wrong (see above, "14 clips stayed at least 40% wrong"). A model that fails most of a language's clips by that bar, or writes the wrong letters, is marked as not writing the language: it is rated 0 and says so where it is chosen. Base and Small fail 10 of 10 Hindi clips; Turbo fails 5 of 10, which is not most, so it is left alone. Turbo is on the line (50.4% of words wrong, one run of 280 words), the best phone model for Hindi, and not good: plain whisper.cpp with the same Turbo file got 32.5% on the same clips. Arabic with Base (58% to 63% of words wrong in the app, above) was checked clip by clip afterwards and fails 8 of 10, so it gets the same note ([Arabic after the patch](#arabic-after-the-patch)).

Raw output: `/srv/nas/Agents/night-shift/ozen/test-speech/app-wer/run12-hindi-after-patch/` (`turbo`, `small-base`); the ten clips are in `.../test-speech/other-hi/`.

## Arabic after the patch

Run on 2026-12-09 on builder-24gb's emulator with the patched engine, in the whole app pipeline, over the 10 Arabic clips (107 s, 187 words), one run each, with today's defaults (Turbo reads at least 15 s for a finished line, Small and Base have no minimum). "Before" is the first run's cell for the same setting. Words wrong, fair / literal:

| model | plain whisper.cpp | before the patch | now | empty clips now | clips at least 40% wrong | letters written |
|---|---|---|---|---|---|---|
| Turbo | 15.0% / 19.8% | 26.2% / 29.9% | 17.1% / 23.0% | 0 | 2 of 10 | Arabic only |
| Small | 24.6% / 28.3% | 41.7% / 45.5% | 28.3% / 31.0% | 0 | 3 of 10 | Arabic only |
| Base | 47.6% / 49.2% | 58.3% / 62.0% | 51.9% / 55.1% | 0 | 8 of 10 | Arabic only |

Fair words wrong per clip, in order ar-00 to ar-09:

| model | per clip |
|---|---|
| Turbo | 55, 14, 14, 0, 6, 5, 41, 31, 9, 11% |
| Small | 64, 19, 36, 14, 18, 10, 41, 54, 22, 33% |
| Base | 91, 57, 50, 36, 41, 38, 63, 62, 48, 50% |

The bar is the one used for Hindi: a clip fails with at least 40% of its words wrong, and a model that fails most of a language's clips, or writes the wrong letters, cannot write that language yet. Base writes Arabic letters but fails 8 of 10 clips. Small and Turbo fail 3 and 2, so they are left as they were. Tiny, which only the iPhone offers, was not measured; it is smaller than Base and is treated like it there, as for Hindi.

What the app does with this: Base on both phones, and Tiny on the iPhone, say "This model can’t write Arabic well yet. For Arabic captions, use a larger model, your home computer or the cloud." Android rates Base 0 for Arabic. It is not shown as recommended and is not offered as an unasked backup download. The iPhone's models are different files from the ones measured on Android; this follows the Android numbers.

The automatic choice takes a model that writes the language when one fits the phone's memory and keeps up with the speech or is only a little behind, even over a lighter model that keeps up. When none is fast enough, it takes a writing model no heavier than Small if one fits the memory: that is Small for Arabic, which then lags behind the speech, and nor is Base offered when Small falls behind. On Android only Turbo writes Hindi (the iPhone's Medium and Large v3 count as writing it too, but the automatic choice never takes them), so a phone too slow for Turbo gets the usual lighter choice with the note: on Android at 4 GB of memory, Base at 10 GFLOPS, but Turbo at 200 GFLOPS, where it is a little behind. Where no Arabic-writing model fits the memory (on Android, 500 MB of reported memory is too little for Small), Base with the note is the fallback. A phone on the recommended Base that changes to Arabic moves to the Arabic recommendation, unless Base was picked by hand: both phones save a hand pick with the settings, and such a Base stays, also after a restart. A model picked by hand and still downloading when Arabic is chosen is kept too (for example Turbo on a phone whose recommendation was Base): it takes over when it is on the phone, even though Small is the Arabic pick, except that on Android a download is not remembered if the app is closed first. The move happens only once that model is on the phone: Base keeps captioning, with the note, while it downloads. Offline, Android fetches it when a connection that the download settings allow returns while the app is still running (mobile data alone does not count while downloads over it are off); the iPhone does not retry by itself and offers it on the model screen. An iPhone whose memory holds only Tiny and Base still gets one of them, with the note. Where only Turbo can write a language and the phone cannot keep up with it, a lighter model is chosen as before, with the note.

Raw output: `/srv/nas/Agents/night-shift/ozen/test-speech/app-wer/run16-arabic-after-patch/`.

## Scoring changes, 2026-12-09

`wer.py` got three changes after these runs, and one new score. All saved transcripts of the runs above (`run8-other-languages`, `run9-d35-small-hebrew`, `run10-minimum-after-patch`, 239 sets of clips counting each model, language and variant) were scored again with the old and the new script.

- Chinese counts Han characters of the supplementary Unicode blocks (Extension B and later, and the compatibility ideographs) one per word, as it already did the basic block and Extension A.
- French, Russian and Ukrainian read a number grouped with spaces ("1 234", also with a no-break or narrow no-break space) as one number, 1234.
- Hindi reads lakh grouping ("1,00,000") as 100000.

**No fair or literal number in this report or in [the Hebrew report](android-wer-fleurs.md) moved**, in any language, model or variant. The clips hold no Han character outside the basic block, no space-grouped number in French, Russian or Ukrainian and no lakh-grouped number in Hindi, so the three rules change nothing here; they are tested in `test_wer.py` instead. No table above needed an edit.

The new **numbers-normalised** score counts a digit number and the same number in words as one word (what it covers: [the Hebrew report](android-wer-fleurs.md#how-the-clips-are-scored)). Here it applies to English only; the other languages score the same as fair. Of all 239 sets only one differs from fair: English, Turbo, 15 s finished line, 6.9% numbers-normalised against 7.4% fair (one clip, "two behaviors" heard as "2 behaviors"). Over the nine languages together, Turbo with the 15 s finished line stays at 22.1%. Every other cell of the tables on this page is the same in numbers-normalised and fair, and so are all Hebrew sets (Small and Ozen Hebrew, with and without the minimum).

## All 110 clips again, 2026-12-11

Run on 2026-12-10 and 11 with the patched engine (`whisper-stale-window.patch`) at master `d22a8af56`, through the whole app pipeline as in the first run (`WerBaselineDeviceTest`, real time), with today's defaults: Turbo reads at least 15 s for a finished line, Small and Base have no minimum. **One run per model.** Turbo and Base ran on builder-24gb's emulator, Small on builder-48gb's, 3.7 hours of emulator time in all.

"Before the patch" is the first run's cell for the same setting: the 15 s column for Turbo, the "no minimum" column for Small and Base. "Plain whisper.cpp" is copied from the first run. Percent of words wrong.

**Turbo**

| language | words | plain whisper.cpp | before the patch, fair / literal | now, fair / literal | empty clips: before → now | clips at least 40% wrong now |
|---|---|---|---|---|---|---|
| Amharic (am) | 177 | 197.2 / 197.2 | 100.0 / 100.0 | 100.0 / 100.0 | 5 → 10 | 10 of 10 |
| Arabic (ar) | 187 | 15.0 / 19.8 | 26.2 / 29.9 | 17.1 / 23.0 | 0 → 0 | 2 of 10 |
| German (de) | 208 | 6.7 / 6.7 | 26.0 / 26.0 | 7.2 / 7.2 | 0 → 0 | 0 of 10 |
| English (en) | 216 | 3.2 / 3.2 | 7.4 / 7.4 | 6.0 / 6.0 | 0 → 0 | 0 of 10 |
| Spanish (es) | 240 | 2.9 / 2.9 | 16.7 / 16.7 | 5.8 / 5.8 | 0 → 0 | 0 of 10 |
| French (fr) | 226 | 4.4 / 4.4 | 32.3 / 32.3 | 6.6 / 6.6 | 0 → 0 | 0 of 10 |
| Hindi (hi) | 280 | 32.5 / 32.5 | 72.9 / 72.9 | 53.2 / 53.2 | 1 → 1 | 5 of 10 |
| Portuguese (pt) | 237 | 1.7 / 1.7 | 10.1 / 10.1 | 3.4 / 3.4 | 0 → 0 | 0 of 10 |
| Russian (ru) | 195 | 4.1 / 4.6 | 39.5 / 39.5 | 4.6 / 5.1 | 0 → 0 | 0 of 10 |
| Ukrainian (uk) | 204 | 4.4 / 4.4 | 29.4 / 29.4 | 6.9 / 6.9 | 0 → 0 | 0 of 10 |
| Chinese (zh) | 344 | 3.8 / 3.8 | 18.0 / 18.0 | 4.4 / 4.4 | 0 → 0 | 0 of 10 |
| nine languages together (without am, hi) | 2057 | 4.9 / 5.3 | 22.1 / 22.5 | 6.6 / 7.1 | all eleven: 6 → 11 | 2 of 90 |

**Small**

| language | words | plain whisper.cpp | before the patch, fair / literal | now, fair / literal | empty clips: before → now | clips at least 40% wrong now |
|---|---|---|---|---|---|---|
| Amharic (am) | 177 | 111.9 / 111.9 | 107.3 / 107.3 | 116.4 / 116.4 | 1 → 2 | 10 of 10 |
| Arabic (ar) | 187 | 24.6 / 28.3 | 41.7 / 45.5 | 28.3 / 31.0 | 0 → 0 | 3 of 10 |
| German (de) | 208 | 10.6 / 10.6 | 19.2 / 19.2 | 12.0 / 12.0 | 0 → 0 | 0 of 10 |
| English (en) | 216 | 5.1 / 5.1 | 19.4 / 19.4 | 8.8 / 8.8 | 0 → 0 | 0 of 10 |
| Spanish (es) | 240 | 5.4 / 5.4 | 8.3 / 8.3 | 5.4 / 5.4 | 0 → 0 | 0 of 10 |
| French (fr) | 226 | 13.7 / 13.7 | 41.6 / 41.6 | 16.8 / 16.8 | 0 → 0 | 1 of 10 |
| Hindi (hi) | 280 | 59.6 / 59.6 | 96.8 / 96.8 | 77.5 / 77.5 | 1 → 3 | 10 of 10 |
| Portuguese (pt) | 237 | 8.0 / 8.0 | 16.0 / 16.0 | 7.6 / 7.6 | 0 → 0 | 0 of 10 |
| Russian (ru) | 195 | 14.4 / 14.9 | 43.6 / 43.6 | 15.4 / 15.9 | 0 → 0 | 0 of 10 |
| Ukrainian (uk) | 204 | 13.7 / 13.7 | 45.1 / 45.1 | 23.0 / 23.0 | 0 → 0 | 1 of 10 |
| Chinese (zh) | 344 | 25.6 / 25.6 | 38.4 / 38.4 | 31.7 / 31.7 | 0 → 0 | 3 of 10 |
| nine languages together (without am, hi) | 2057 | 13.9 / 14.3 | 30.2 / 30.5 | 17.1 / 17.4 | all eleven: 2 → 5 | 8 of 90 |

**Base**

| language | words | plain whisper.cpp | before the patch, fair / literal | now, fair / literal | empty clips: before → now | clips at least 40% wrong now |
|---|---|---|---|---|---|---|
| Amharic (am) | 177 | 137.3 / 137.3 | 124.9 / 124.9 | 123.7 / 123.7 | 0 → 0 | 10 of 10 |
| Arabic (ar) | 187 | 47.6 / 49.2 | 58.3 / 62.0 | 51.9 / 55.1 | 0 → 0 | 8 of 10 |
| German (de) | 208 | 23.6 / 23.6 | 39.9 / 39.9 | 23.6 / 23.6 | 0 → 0 | 2 of 10 |
| English (en) | 216 | 6.9 / 6.9 | 12.5 / 12.5 | 12.5 / 12.5 | 0 → 0 | 0 of 10 |
| Spanish (es) | 240 | 9.2 / 9.2 | 18.3 / 18.3 | 8.8 / 8.8 | 0 → 0 | 0 of 10 |
| French (fr) | 226 | 20.8 / 20.8 | 59.7 / 59.7 | 32.3 / 32.3 | 0 → 0 | 4 of 10 |
| Hindi (hi) | 280 | 107.1 / 107.1 | 102.9 / 102.9 | 103.6 / 103.6 | 0 → 0 | 10 of 10 |
| Portuguese (pt) | 237 | 8.4 / 8.4 | 23.2 / 23.2 | 15.2 / 15.2 | 0 → 0 | 1 of 10 |
| Russian (ru) | 195 | 23.6 / 24.1 | 45.1 / 45.1 | 31.3 / 31.8 | 0 → 0 | 3 of 10 |
| Ukrainian (uk) | 204 | 35.8 / 35.8 | 57.4 / 57.4 | 45.1 / 45.1 | 0 → 0 | 6 of 10 |
| Chinese (zh) | 344 | 33.7 / 33.7 | 46.2 / 46.2 | 31.7 / 31.7 | 0 → 0 | 4 of 10 |
| nine languages together (without am, hi) | 2057 | 23.2 / 23.4 | 39.7 / 40.1 | 27.5 / 27.8 | all eleven: 0 → 0 | 28 of 90 |

- **Most of the gap to plain whisper.cpp is gone.** Over the nine languages Turbo went from 22.1% to 6.6% (plain 4.9%), Small from 30.2% to 17.1% (13.9%) and Base from 39.7% to 27.5% (23.2%).
- **Long lines mostly stop failing with Turbo.** Over the nine languages it gets 7.9% on the 34 clips of 10 s or shorter and 5.9% on the 56 longer ones (before: 9.5% and 28.7%). Two of the 90 clips are still at least 40% wrong, both Arabic: ar-00 (6.1 s, 6 of 11 words) and ar-06 (12.3 s, 11 of 27).
- Amharic still does not work: Turbo now ends every clip with no line, Small and Base write more wrong words than the sentences have.
- Arabic gets 17.1%, 28.3% and 51.9% with Turbo, Small and Base, the same, clip for clip, as in a run of 2026-12-09 (`.../app-wer/run16-arabic-after-patch/`). Hindi moved by a little between the two runs (Turbo 50.4% then, 53.2% now; Small 79.3%, 77.5%; Base 103.6% both): one run of 280 words is only good to a few points.
- Median time from the end of speech to the last finished line: Base 1.7 s, Small 9.8 s, Turbo 64.5 s (over the 99 clips that got one: no Amharic clip and one Hindi clip had none). Emulator seconds on two cores, with the caveats under [Delay](#delay); Small's laptop was also busy with other work.
- Chinese: of the Han characters heard, 22% with Small, 18% with Base and none with Turbo are outside the Simplified GB2312 set, and count as errors.

### What this means for which model a person gets

The order the app already uses, Turbo, then Small, then Base, holds in every language that can be read, within the 1-point margin that #997 counts as a tie. Turbo beats Small by more than 1 point everywhere but Spanish, where Small is 0.4 points ahead (5.4% against 5.8%), inside that margin. Small beats Base by more than 1 point everywhere but Chinese, where they tie (31.7% both). So a phone fast enough for Turbo should get it, and the others lose accuracy in proportion: over the nine languages 17 words in 100 are wrong with Small and 28 with Base, against 7 with Turbo. How much that matters depends on the language. English and Spanish stay under 13% with all three and Portuguese under 16%; Chinese with Small or Base, and French, Russian and Ukrainian with Base, are about 31% to 45%.

One thing the numbers raise and this report does not decide: by the bar used for Hindi (a model that gets at least 40% of the words wrong on most of a language's clips cannot write it yet), Base fails Ukrainian, with 6 of 10 clips (45.1% of words wrong). That is one clip over the line, from one run. The app has no note for it today.

Raw output: `/srv/nas/Agents/night-shift/ozen/test-speech/app-wer/run22-fleurs-110-after-patch/` (`turbo`, `small`, `base`).

### Ukrainian with Base, run again, 2026-12-11

Base ran once more on the 10 Ukrainian clips only, the same way (`WerBaselineDeviceTest`, app defaults), on builder-48gb's emulator at master `1f6dc786d`. **The bar was not met a second time**: 5 of 10 clips are at least 40% wrong, which is not most of them. So the app gets no note for Ukrainian, and no app code changed. Tiny was not measured.

| run | master | words wrong, fair / literal | clips at least 40% wrong | percent wrong, uk-00 to uk-09 |
|---|---|---|---|---|
| first | `d22a8af56` | 45.1 / 45.1 | 6 of 10 | 47, 47, 61, 71, 52, 17, 26, 38, 64, 38 |
| second | `1f6dc786d` | 39.7 / 39.7 | 5 of 10 | 47, 47, 52, 65, 33, 17, 26, 38, 64, 25 |

The two runs are not at the same commit: master took engine changes in between, and the runs do not separate what those did from what one run to the next does. Four clips came out differently (uk-02, uk-03, uk-04, uk-09), and one of them, uk-04, moved from over the line to under it. Base is still weak in Ukrainian by either run, next to 23.0% with Small and 6.9% with Turbo in the first.

Raw output: `/srv/nas/Agents/night-shift/ozen/test-speech/app-wer/run24-fleurs-uk-base-again/`.

## Delay

From the first run.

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
- The fair score for these languages only evens out writing: case, punctuation, digit scripts, decimal commas, thousands marks (also space-grouped in French, Russian and Ukrainian, and lakh-grouped in Hindi), Arabic vowel marks and alef forms, Russian "yo". It does not turn number words into digits; the separate numbers-normalised score does, for English and Hebrew only, numbers up to 999,999.
- Chinese: Base and Small often write Traditional characters, which count as errors against the Simplified references. Of the Han characters heard, those outside the Simplified GB2312 set were 22% for Base and 15% for Small (plain), 5% to 22% in the app, and 0% to 12% for Turbo. Their Chinese numbers overstate misread words, and a variant that writes more text can pick up more of these.
- Of the three general models, only Small was run on the Hebrew clips before the patch. It got 74.1% of words wrong without the minimum and 57.3% with it ([the Hebrew report](android-wer-fleurs.md#d35-the-15-s-finished-line-for-every-model-but-small)). Later Hebrew runs included [the ivrit.ai file](android-wer-fleurs.md#after-the-stale-window-fix-the-ivritai-file-keeps-the-minimum) and [Base](android-wer-fleurs.md#quiet-sentence-endings-2026-12-10). This study did not measure Turbo on Hebrew.
- Recording-to-text was not run over any clips; JVM tests cover the window it asks for.

## Decision

Decided 2026-12-09, after the second run: the finished line reads at least 15 s (`WhisperAudioContext.FINISHED_LINE_MINIMUM_SECONDS`) for Turbo and the ivrit.ai file. `PhoneModelCatalog` gives Ozen Hebrew, Small and Base none. This replaces D35 (2026-12-08), which had it for every model but Small.

What a person sees while a finished line is being read: the engine runs one pass at a time. The line's last live text stays on screen, still marked as being heard, and live text for anyone who keeps talking does not appear until that pass ends, so captions can look paused for those seconds. A longer window makes that pass longer.

Decided 2026-12-09, after the Hindi run: Small gets the Hindi note too (see above); Turbo does not.

Decided 2026-12-08 (D36): the phone models stay offered for Amharic, and Base for Hindi, with a plain note beside them; neither is shown as recommended there, and their accuracy is rated 0. The home computer writes languages other than Hebrew with `large-v3-turbo`, the same weights that failed Amharic here, so the Amharic note does not point to it. No home computer or cloud service was measured on Amharic.

Decided 2026-12-09: Base gets the same kind of note for Arabic ([Arabic after the patch](#arabic-after-the-patch)).

Still open:

1. Time a real phone.
2. Measure Turbo on longer clips cut into short lines before changing its minimum.

## Running it

    bash scripts/model-release/fetch-test-speech.sh --other

writes the 110 wav files, `refs.jsonl` (with a `language` per clip) and the licence notes in `manifest.json` to `/srv/nas/Agents/night-shift/ozen/test-speech/other`. On a configured builder, use a free test emulator. The runner uninstalls Ozen and its tests from the emulator, removing their data. This command uses a separate models folder so Turbo stays out of `~/ozen-models`.

    c=com.arbelonson.ozen.whisper.WerBaselineDeviceTest
    OZEN_MODELS_DIR=$PWD/android/app/build/wer-models \
    OZEN_WER_CLIPS=/srv/nas/Agents/night-shift/ozen/test-speech/other \
    WER_TESTS=$c#turboWithoutFinishedLineMinimum,$c#turbo STALL_MINUTES=40 \
    bash scripts/model-release/android-wer.sh 480

The other tests are `small`, `smallFinishedLineMinimum15`, `base` and `baseFinishedLineMinimum15`. A test with no window in its name runs the app's default: today `turbo` has the 15 s minimum, `small` and `base` have none. `...FinishedLineMinimum15` and `...WithoutFinishedLineMinimum` name the two values outright. Small and Base, both ways, took 2 h 15 min on builder-24gb; Turbo both ways took 4 h 30 min. Each finished clip is also written to `instrument.txt`, so the run is not taken for stalled and a run cut short keeps what it had.

Raw outputs of this run: `/srv/nas/Agents/night-shift/ozen/test-speech/app-wer/run8-other-languages/` (`small-base`, `turbo`, `plain`, and the two window sweeps `plain-audio-ctx` and `plain-audio-ctx-greedy`).
