# A minute of Hebrew read aloud, for the Android device tests

Ozen uses this recording to check live captions, screen reader announcements
and transcription of saved recordings. The
[lecture test](../../android/app/src/androidTest/kotlin/com/arbelonson/ozen/CaptionSessionDeviceTest.kt)
compares both the final captions and the conversation saved in History with
[the reference text](there.txt). Each must have a word error rate below 35%.

## Run the lecture test

The [Android device tests workflow](../../.github/workflows/android-device-tests.yml)
prepares the reading and models on scheduled runs. To run just the lecture
test from GitHub Actions, enter the following in **classes**.

```text
com.arbelonson.ozen.CaptionSessionDeviceTest#aRecordedLectureBecomesCaptionsOnTheScreenThroughTheWholeApp
```

Leaving **classes** blank runs a smaller set of tests without preparing the
recording. The `all` selection excludes the `whisper` and `tour` packages.

On Linux, follow the [Android build instructions](../../README.md#android-app).
Put `adb`, `emulator`, `flock`, `pgrep`, `ss` and `timeout` on your path.
Use a disposable x86_64 virtual device named `ozen-test` and leave it stopped.
**The runner uninstalls Ozen and its test app, clearing their data.**
Install Bash, `curl`, `sha256sum`, `cmp` and FFmpeg if needed.
Run these commands from the repository root.

```bash
bash scripts/device-tests/provision-assets.sh
bash scripts/device-tests/run-on-emulator.sh 'com.arbelonson.ozen.CaptionSessionDeviceTest#aRecordedLectureBecomesCaptionsOnTheScreenThroughTheWholeApp'
```

[Asset setup](../device-tests/provision-assets.sh) downloads the Base, Small
and Hebrew models into `~/ozen-models` and prepares `~/ozen-reading`.
The [installer](../device-tests/run-instrument.sh) copies the models into
the app’s `files/` directory and the reading into `files/device-test/`.
The lecture test skips if `clip.wav`, `clip.txt` or the Hebrew model
`files/ggml-ozen-a3-q5_0.bin` is missing. Check for skipped tests in
`android/app/build/instrument.txt` if the archive was unavailable or FFmpeg
was missing.

## Sources

- Omri Lernau reads Yosef Haim Brenner’s *In Winter* in Hebrew for LibriVox.
  The [Internet Archive recording](https://archive.org/details/in_winter_ol_librivox)
  is marked public domain. Asset setup checks the SHA-256 of
  `inwinter_01_brenner_64kb.mp3` and extracts seconds 38.6 to 102.6, the
  opening of *There* after the spoken title. The result is a mono 16 kHz,
  16-bit PCM WAV file.
- [Project Ben-Yehuda’s edition of *There*](https://benyehuda.org/read/49)
  is the text source credited by LibriVox. Brenner died in 1921 and the text
  is in the public domain. `there.txt` follows the reading and is copied
  unchanged to `clip.txt`.
