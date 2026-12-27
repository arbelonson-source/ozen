# iPhone caption pipeline on the FLEURS Hebrew clips

On 2026-12-10, [WerBaselineTests](../Tests/OzenPlatformTests/WerBaselineTests.swift) fed the same clips as [the Android study](android-wer-fleurs.md) through the iPhone app’s `CaptionPipeline` and `WhisperKitEngine`. The test ran in the iOS Simulator on a GitHub macOS runner (run 48482039843). It used Ozen Turbo Hebrew (`ozen-turbo-hebrew-a3-8bit`), the default for Hebrew at the time, with language `he` and no names list.

**The first run covered 32 of 36 clips (he-00 to he-31)** before it reached its time limit. Every row marked “same 32” scores exactly those clips. The [follow-up on quiet sentence endings](#quiet-sentence-endings-2026-12-11) includes the remaining four.

## Result

| pipeline | clips | fair WER | literal WER | numbers-normalised WER | clips with no line | median delay, end of speech to finished line |
|---|---|---|---|---|---|---|
| iPhone app, Simulator | same 32 | 25.5% | 27.9% | 25.5% | 0 | 59.8 s (min 35.2, max 92.1) |
| Android app, emulator | same 32 | 22.9% | 25.1% | 22.9% | 0 | |
| plain whisper.cpp | same 32 | 20.4% | 22.9% | 20.4% | 0 | |
| Android app, emulator | all 36 | 22.5% | 24.5% | 22.5% | 0 | 26.3 s (min 20.7, max 54.7) |
| plain whisper.cpp | all 36 | 19.3% | 21.4% | 19.3% | 0 | |

The Android rows use the settings from `run10-minimum-after-patch` (no minimum window). Plain whisper.cpp used beam search over the whole clip (`run11-gap-analysis`). Both were rescored with the same `wer.py`. Both used the `q5_0` file of the Ozen model. The iPhone used the 8-bit Core ML file, which may account for part of the difference.

The delays are simulator seconds, not phone seconds. The Simulator has no Neural Engine and one pass of the model took about 20 to 40 s there. They cannot be compared with Android's emulator seconds either. Base and Small were not run.

## How the clips were fed

Each clip is handed to the pipeline in real time, 100 ms at a time, by a stand-in microphone that goes on sending silence afterwards. The delay runs from the first silent chunk after the clip to the last finished text from the engine. Speaker labels run as in the app; sound alerts are off.

## Worst clips against plain whisper.cpp

Words wrong, fair count.

| clip | words | iPhone | Android | plain | what the iPhone showed |
|---|---|---|---|---|---|
| he-12 | 21 | 10 | 7 | 0 | two lines; the last seven words are missing |
| he-15 | 11 | 6 | 1 | 1 | two lines; the second is mostly wrong words |
| he-23 | 11 | 4 | 1 | 1 | two lines; the last two words are missing |
| he-26 | 11 | 3 | 2 | 0 | two lines; the last three words are missing |
| he-01 | 16 | 5 | 6 | 4 | two lines; the second breaks off inside a word |

All five clips that came out as two lines are in this table. The section below shows what was found later: all five mostly came right once a line was no longer ended under a soft voice. Simulator passes are also far slower than a phone's, which changes what each pass hears, so a real phone may not lose the same words.

[A later check](iphone-carry-over.md) found no evidence of carry-over between passes on these clips. The ends of four clips never reached the model. On he-15 the model returned no words for a stretch in the middle and struggled to decode the last line.

Raw output: `/srv/nas/Agents/night-shift/ozen/test-speech/app-wer/run18-iphone/`.

## Quiet sentence endings (2026-12-11)

A finished line ended 0.3 s after the last sound the loudness detector heard, and audio after that was never transcribed. In the app, the finished passes got audio up to 5.9 s of he-12, 3.7 s of he-26 and 2.3 s of he-34, while Silero hears speech until about 7.4 s, 4.9 s and 5.3 s. Those three times are not from the app: they come from the home computer's copy of Silero run on the same files, not from the app's Core ML copy. The engine now asks the voice model (Silero, already run on all the audio) where that voice stops before it ends a line, for at most 3 s past the loudness cut. A silence of 0.7 s or more between two stretches of voice still ends the line. It is measured in 32 ms blocks, so one from about 0.64 s can too. Where the room's noise is louder than the soft voice, the two cannot be told apart by loudness and the silence is counted in whole 256 ms chunks, so the line is more likely to go on through a pause.

A pass over the audio can take so long in the Simulator that 28 s or more is waiting when it returns. A line that ends at a pause is still checked for a soft voice then; only a line cut because the talking never paused is not.

Before is the code of the result above; clips 32 to 35 were run separately (run 48547614825). After is the same with the change (`d9bfd09b7`, runs 48778550836 and 48778584224).

| model | clips | fair WER | literal WER | clips better / worse | clips with no line | median delay, end of speech to finished line |
|---|---|---|---|---|---|---|
| Ozen Turbo Hebrew, before | all 36 | 26.8% | 28.9% | | 0 | 59.0 s (min 35.2, max 92.1) |
| Ozen Turbo Hebrew, after | all 36 | 19.7% | 21.8% | 7 / 0 | 0 | 34.3 s (min 17.5, max 90.0) |

Fair words wrong in the clips that changed:

| clip | words | before | after |
|---|---|---|---|
| he-01 | 16 | 5 | 2 |
| he-12 | 21 | 10 | 0 |
| he-15 | 11 | 6 | 1 |
| he-23 | 11 | 4 | 1 |
| he-26 | 11 | 3 | 0 |
| he-34 | 16 | 11 | 0 |
| he-35 | 16 | 2 | 0 |

The two delays should not be read as a speed-up. The runner for the after runs was faster (a live pass took a median 21 s against 28 s), and these are simulator seconds. A line can now wait up to about 0.26 s more while the voice model reads past it, which these runs are far too coarse to show. When a soft voice follows a sentence (a quiet TV), the line can be finished up to about 3 s later and may include some of that voice. Not tried on a real phone.

Raw output: `/srv/nas/Agents/night-shift/ozen/test-speech/app-wer/run21-iphone-quiet-endings/`.

## The voice model's memory over a quiet stretch (2026-12-11)

The same change and the same two tests as [on Android](android-wer-fleurs.md#the-voice-models-memory-over-a-quiet-stretch-2026-12-11), on all 36 clips, iOS Simulator, GitHub Mac, master `4518fde62` (runs 48749133544 and 48773345809).

| voice memory | master | cleared at the first silent chunk | cleared after three (now) |
|---|---|---|---|
| new for each clip, fair wrong (519) | 26.8% (139) | 27.2% (141) | 26.8% (139) |
| carried between clips, fair wrong (519) | 32.4% (168), 3 clips with no line | not run | 26.8% (139) |
| carried, clips better / worse than master | | | 4 / 0 |
| carried, median wait, end of clip to finished line | 27.7 s (33 clips with a line) | | 35.0 s |

The waits are simulator seconds from different runners and do not compare: with the memory new for each clip they were 30.6 s on master, 34.2 s and 33.3 s with the two rules.

## Running it

The [iPhone words wrong workflow](../.github/workflows/iphone-wer.yml) runs manually and can occupy a macOS runner for up to an hour. Start it when no CI run is waiting.

    gh workflow run iphone-wer.yml -f variants=ozen-turbo-hebrew-a3-8bit -f first=0 -f count=36

Use `first` and `count` to split the clips across runs. The first run finished 32 within the default 38-minute testing budget. `variants` accepts comma-separated model names such as `base,small`.

The `iphone-wer-results` artifact holds per-clip JSON reports and the score for each model. To combine runs, copy reports for the same model and settings into one folder. From the repository root, replace `reports` with that folder and use the [Hebrew FLEURS references](../scripts/model-release/test-speech/he-clips.jsonl). The scorer lists any clips left out.

    python3 scripts/model-release/wer.py --present reports 100 --refs scripts/model-release/test-speech/he-clips.jsonl
