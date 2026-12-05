# Android speech engine: word error rate baseline

One number per model, so a change to a model, the result filter or the engine can be judged by it. Run on 2026-12-05 at commit 639c29b19 (master plus the test and script that make the numbers), on builder-24gb's x86_64 emulator (2 cores, software rendering).

Each clip of `scripts/model-release/clips` (5 Hebrew news sentences, 62 reference words, `refs.jsonl`) is fed to the whole on-device engine in real time, 100 ms at a time, followed by a second of silence: voice check, live passes, the finished-line pass and the result filter, as for live captions. The words of the finished lines are scored by `wer.py` (no vowel marks, no punctuation).

| model | language | WER | clips | words |
|---|---|---|---|---|
| ggml-base-q5_1.bin (Base) | he | 96.8% | 5 | 62 |
| ggml-small-q5_1.bin (Small) | he | 72.6% | 5 | 62 |
| ggml-ozen-a3-q5_0.bin (Ozen Hebrew) | he | 66.1% | 5 | 62 |

Read these as a yardstick, not as how well captions work: five clips is a small sample (one clip is 10 to 17 words), numbers and English letters in the references ("802.11 n", "2.5Ghz", "CEP") are spoken words the model writes differently, and the emulator's timing differs from a phone's. Ozen Hebrew returned only "ה" for clip 04 (17 words, 6 s); that single clip is 17 of its 41 errors and is worth looking at first.

## Running it

On a machine with the emulator (a builder laptop), from a checkout:

    /home/shrek/ozen-tools/env bash scripts/model-release/android-wer.sh

From elsewhere: `remote.sh -H builder-24gb -g android/app/build/wer-table.txt -- /home/shrek/ozen-tools/env bash scripts/model-release/android-wer.sh`. It downloads the three models into `~/ozen-models` (checksummed), runs `WerBaselineDeviceTest` through `ozen-device-test`, reads the transcripts out of the log (`OzenWer` lines; the test also writes `files/wer-hypotheses.jsonl` in the app), scores with `wer.py` and prints the table. A whole run took 710 s, 263 s of it building.
