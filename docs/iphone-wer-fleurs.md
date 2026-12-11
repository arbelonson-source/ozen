# iPhone caption pipeline on the FLEURS Hebrew clips

The same clips as [the Android page](android-wer-fleurs.md), fed through the iPhone app's own `CaptionPipeline` and `WhisperKitEngine` by `WerBaselineTests`. Run on 2026-12-10 in the iOS Simulator on a GitHub macOS runner (run 48482039843), model Ozen Turbo Hebrew (`ozen-turbo-hebrew-a3-8bit`, the iPhone's default for Hebrew), language he, no names list.

**32 of the 36 clips (he-00 to he-31).** The run stopped at its time budget and the last four have not been run. Every row below that says "same 32" scores exactly those clips.

## Result

| pipeline | clips | fair WER | literal WER | numbers-normalised WER | clips with no line | median delay, end of speech to finished line |
|---|---|---|---|---|---|---|
| iPhone app, Simulator | same 32 | 25.5% | 27.9% | 25.5% | 0 | 59.8 s (min 35.2, max 92.1) |
| Android app, emulator | same 32 | 22.9% | 25.1% | 22.9% | 0 | |
| plain whisper.cpp | same 32 | 20.4% | 22.9% | 20.4% | 0 | |
| Android app, emulator | all 36 | 22.5% | 24.5% | 22.5% | 0 | 26.3 s (min 20.7, max 54.7) |
| plain whisper.cpp | all 36 | 19.3% | 21.4% | 19.3% | 0 | |

The Android rows are the shipped settings (`run10-minimum-after-patch`, no minimum window), and plain whisper.cpp is beam search over the whole clip (`run11-gap-analysis`), both rescored here with the same `wer.py`. Both use the `q5_0` file of the Ozen model; the iPhone uses the 8-bit Core ML file, so part of any difference may be the file and not the app.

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

All five clips that came out as two lines are in this table. The section below shows what was found later: he-12, he-15, he-23 and he-26 mostly came right once a line was no longer ended under a soft voice. Why he-01 breaks off is still not known. Simulator passes are also far slower than a phone's, which changes what each pass hears, so a real phone may not lose the same words.

Raw output: `/srv/nas/Agents/night-shift/ozen/test-speech/app-wer/run18-iphone/`.

## Quiet sentence endings (2026-12-11)

A finished line ended 0.3 s after the last sound the loudness detector heard, and audio after that was never transcribed. In the app, the finished passes got audio up to 5.9 s of he-12, 3.7 s of he-26 and 2.3 s of he-34, while Silero hears speech until about 7.4 s, 4.9 s and 5.3 s. Those three times are not from the app: they come from the home computer's copy of Silero run on the same files, not from the app's Core ML copy. The engine now asks the voice model (Silero, already run on all the audio) where that voice stops before it ends a line, for at most 3 s past the loudness cut. A silence of 0.7 s or more between two stretches of voice still ends the line. It is measured in 32 ms blocks, so one from about 0.64 s can too. Where the room's noise is louder than the soft voice, the two cannot be told apart by loudness and the silence is counted in whole 256 ms chunks, so the line is more likely to go on through a pause.

Before is the code of the result above; clips 32 to 35 were run separately (run 48547614825). After is the same with the change (runs 48668477379 and 48668506344).

| model | clips | fair WER | literal WER | clips better / worse | clips with no line | median delay, end of speech to finished line |
|---|---|---|---|---|---|---|
| Ozen Turbo Hebrew, before | all 36 | 26.8% | 28.9% | | 0 | 59.0 s (min 35.2, max 92.1) |
| Ozen Turbo Hebrew, after | all 36 | 20.2% | 22.4% | 6 / 0 | 0 | 35.5 s (min 27.3, max 85.5) |

Fair words wrong in the clips that changed:

| clip | words | before | after |
|---|---|---|---|
| he-12 | 21 | 10 | 0 |
| he-15 | 11 | 6 | 1 |
| he-23 | 11 | 4 | 1 |
| he-26 | 11 | 3 | 0 |
| he-34 | 16 | 11 | 0 |
| he-35 | 16 | 2 | 0 |

he-01 still breaks off inside its last word (5 of 16 wrong both times); why has not been looked into.

The two delays should not be read as a speed-up. The runners for the after runs were faster (a live pass took a median 21 s against 28 s), and these are simulator seconds. A line can now wait up to about 0.26 s more while the voice model reads past it, which these runs are far too coarse to show. When a soft voice follows a sentence (a quiet TV), the line can be finished up to about 3 s later and may include some of that voice. Not tried on a real phone.

After the after runs, two cases that could still lose a real pause were fixed: the allowance for the blocks, and a pause after a soft ending, which was measured from the end of a 256 ms chunk and could be missed up to about 0.95 s. The clips were not run again: the home computer's Silero finds no silence of 0.6 s or more inside any of the 36, so neither change has a pause in them to act on.

Raw output: `/srv/nas/Agents/night-shift/ozen/test-speech/app-wer/run21-iphone-quiet-endings/`.

## Running it

The "iPhone words wrong" workflow runs by hand only and holds a macOS runner for most of an hour, so start it when no CI run is waiting:

    gh workflow run iphone-wer.yml -f variants=ozen-turbo-hebrew-a3-8bit -f first=0 -f count=36

`first` and `count` split the clips over several runs; this run finished 32 within the default budget of 38 minutes of testing. `variants` takes several models separated by commas (`base`, `small`). The run's `iphone-wer-results` artifact holds one JSON report per clip and the `wer.py` output, which scores the clips that have a report and names the ones left out. To combine runs, copy their reports into one folder and score it with `wer.py --present`.
