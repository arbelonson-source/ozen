# Android speech engine: word error rate baseline

One number per model, so a change to a model, the result filter or the engine can be judged by it. Run on 2026-12-05 at commit 639c29b19 (master plus the test and script that make the numbers), on builder-24gb's x86_64 emulator (2 cores, software rendering).

Each clip of `scripts/model-release/clips` (5 Hebrew news sentences, 62 reference words, `refs.jsonl`) is fed to the whole on-device engine in real time, 100 ms at a time, followed by a second of silence: voice check, live passes, the finished-line pass and the result filter, as for live captions. The words of the finished lines are scored by `wer.py` (no vowel marks, no punctuation).

| model | language | WER | clips | words |
|---|---|---|---|---|
| ggml-base-q5_1.bin (Base) | he | 96.8% | 5 | 62 |
| ggml-small-q5_1.bin (Small) | he | 72.6% | 5 | 62 |
| ggml-ozen-a3-q5_0.bin (Ozen Hebrew) | he | 54.8% | 5 | 62 |

Read these as a yardstick, not as how well captions work: five clips is a small sample (one clip is 10 to 17 words), numbers and English letters in the references ("802.11 n", "2.5Ghz", "CEP") are spoken words the model writes differently, and the emulator's timing differs from a phone's. The first run scored 66.1% for Ozen Hebrew because the script wrote each transcript as a text file and `wer.py` reads the last Hebrew line of a text file: clip 04's transcript ended in a second line ("ה"), so the whole clip counted as that one letter (17 of 17 words wrong, now 10 of 17). The script now writes JSON reports, so the whole transcript is scored; Ozen Hebrew was re-run alone (54.8%), Base and Small are from the first run and may be too high for the same reason (their transcripts are not kept in the log).

Plain whisper.cpp v1.9.5 (the version the app builds, same patches, language he, default beam search, no voice check) on the same clips: Base 96.8%, Small 85.5%, Ozen Hebrew 32.3%. So Base and Small are just weak on these clips, and the gap for Ozen Hebrew (54.8% in the app) comes from how the engine cuts a clip into lines on the slow emulator (clip 00 and 01 end a line mid-sentence at a pause, clip 04 gets a made-up second line "איך להגיד?" from the silence after it), not from lost audio.

## Running it

The [36-clip Hebrew study](android-wer-fleurs.md#the-nightly-guard) supplies the nightly baseline. To run just the three models above on the original five clips with the engine in your checkout, use a configured builder with the test emulator free. The runner uninstalls Ozen and its tests from that emulator, removing their data. Leave `OZEN_WER_CLIPS` unset.

    c=com.arbelonson.ozen.whisper.WerBaselineDeviceTest
    /home/shrek/ozen-tools/env env WER_TESTS="$c#base,$c#small,$c#ozen" \
        bash scripts/model-release/android-wer.sh

If the remote builder helper `remote.sh` is on your path, you can also run this from the repository root.

    c=com.arbelonson.ozen.whisper.WerBaselineDeviceTest
    remote.sh -H builder-24gb -g android/app/build/wer-table.txt -- \
        /home/shrek/ozen-tools/env env WER_TESTS="$c#base,$c#small,$c#ozen" \
        bash scripts/model-release/android-wer.sh

The script downloads the three models into `~/ozen-models` and checks their checksums. It runs `WerBaselineDeviceTest` through `scripts/device-tests/run-on-emulator.sh`, which stops if another job's emulator is running. A failed run is never scored. The script collects transcripts from the `OzenWer` log and the test's progress reports, scores them with `wer.py` and prints the table. The test also writes `files/wer-hypotheses.jsonl` in the app. The original run took 710 s, 263 s of it building.
