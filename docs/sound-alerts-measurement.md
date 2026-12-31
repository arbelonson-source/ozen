# Measuring the smoke alarm beat detector

These are December 2026 development measurements. Each result applies to the code and clips described in that section. The iPhone three-beep detector and both phones’ four-beep carbon monoxide detectors came after [v0.4.129](https://github.com/arbelonson-source/ozen/releases/tag/v0.4.129). Replaying audio files cannot establish whether an alert will reach you in a room. Keep your smoke alarms and official emergency alerts active. For setup, see [Sound alerts at night](troubleshooting.md#sound-alerts-at-night).

The three-beep detector (`SmokeAlarmPattern`, Kotlin in `android/core` and Swift in `Sources/OzenKit`) is checked against real, freely licensed recordings mixed with real backgrounds. No audio is stored in git: a script downloads a fixed, checksummed list, and the same mixed clips are streamed through both phones' code.

## What is measured

- Alarms: 59 recordings titled or tagged as a smoke alarm, smoke detector or fire alarm (13 from FSD50K, 45 from Freesound, 1 from SoundBible). 16 of them are marked "three-beep" by a rough check in `mix-alarm-set.py` (at least two rounds of exactly three beeps of 0.3 to 0.8 s in the 2 to 4.5 kHz band). The rest are continuous tones, sirens, bells, single chirps, panel beeps and other patterns. Each alarm is looped to 24 to 30 s, so a recording shorter than about 8 s has a join in the middle of its beat.
- Backgrounds: 14 recordings (5 speech, 5 music, 4 kitchen noise: dishes, frying, a running tap, a fan, a crowd). The set has no television recordings, so speech and music stand in for it.
- Each alarm is tested alone, mixed with every background at equal loudness (same RMS over the whole clip), and mixed with the alarm 6 dB below the background.
- Non-alarm sounds (295 clips, 3 s or longer): kitchen timers (62: egg timers, oven and toaster timers, air fryer and watch alarms), microwaves (101: beeps at the end, button beeps and running sounds), other beepers (42: alarm clocks, buzzers, phone beeps), appliances, phones and doorbells, sirens and horns, vehicle sounds, speech and music. Each is tested alone and mixed at equal loudness with one background.
- A clip counts as alerted when `SmokeAlarmPattern.add` answers true at any point while the clip is streamed in 1600-sample chunks (0.1 s) of 16 kHz mono audio. A new detector is made for each clip.
- The set has no recording of a carbon monoxide alarm (four beeps); since 2026-12-19 the nightly guard adds synthetic ones (see "Nightly guard"). FSD50K has none and a Freesound search for carbon monoxide, CO alarm and CO detector finds none either. BigSoundBank has a CC0 one (https://bigsoundbank.com/carbon-monoxide-detector-s0925.html, 4 s) and three CC0 house smoke detectors, but its robots rules forbid scripts to download the audio, so they are not in the list. The carbon monoxide detector is therefore measured on synthetic alarms, see "Carbon monoxide alarm detector" below.

## Sources and licences

- FSD50K (Zenodo record 4060432) redistributes Freesound clips with one licence each. Only CC0 and CC-BY 3.0 clips are used (no NC, ND or sampling licences).
- Freesound, for the extra alarms, timers and microwaves: the public search page gave the candidates (CC0 and Attribution filters only) and the clip is the site's public high-quality preview (an MP3, not the uploader's original file). Each clip's page was checked for its licence version where it is CC-BY. The preview URL is in the list, and a changed preview fails the checksum.
- SoundBible, for one alarm: a school fire drill by Cullen Card, CC-BY 3.0 as stated on https://soundbible.com/2022-School-Fire-Alarm.html. It is a building horn, not a home smoke detector.
- The list is `scripts/sound-alerts/alarm-set.tsv` (file, split, label, licence, uploader, title, SHA-256, size, url). Rows with split `freesound` or `soundbible` have a url; `build-alarm-list.py` keeps them when it rewrites the FSD50K rows. `fetch-alarm-set.sh` also writes `manifest.tsv` next to the clips with the licence and attribution line of every clip. Credit goes to each clip's uploader; the Freesound page of clip `N` is `https://freesound.org/s/N/`, and `manifest.tsv` has the page of the SoundBible clip.

The download is about 400 MB: it reads only the wanted FSD50K clips out of the Zenodo archives with range requests, fetches the Freesound previews one by one, and checks every SHA-256. On the builder laptops the clips live in `/srv/nas/Agents/night-shift/ozen/alarm-set/`.

## How to re-run

For a beat-only replay, use a builder through `remote.sh`. Run from the repository root with NumPy, ffmpeg, the Android build tools and Swift installed. Set `WORK` to an empty folder on local disk. The mixer writes 16-bit PCM files for 2,301 recorded tests and 333 synthetic tests. The [nightly guard](#nightly-guard) also checks classifier results.

```bash
tools=scripts/sound-alerts
"$tools/fetch-alarm-set.sh" "${WORK:?Set WORK to an empty folder}/alarms"
python3 -I "$tools/mix-alarm-set.py" "$WORK/alarms/clips" "$tools/alarm-set.tsv" "$WORK/mixed"
"$tools/replay-alarm-set.sh" android "$WORK/mixed" "$WORK/android-beat.tsv"
"$tools/replay-alarm-set.sh" iphone "$WORK/mixed" "$WORK/iphone-beat.tsv"
python3 -I "$tools/report-alarm-set.py" "$WORK/mixed/index.tsv" \
  "android=$WORK/android-beat.tsv" "iphone=$WORK/iphone-beat.tsv"
```

- The Android replay runs the Gradle task `:core:replaySmokeAlarm` (`SmokeAlarmReplay.kt` in the test sources). The separate [Swift package](../scripts/sound-alerts/replay-swift) runs the iPhone beat detector on Linux. The builder’s Python environment is `/home/shrek/ozen-tools/venv`.
- `build-alarm-list.py` rebuilds `alarm-set.tsv` from the Zenodo metadata (deterministic: clips are picked by a hash of the file name). Rerun it only to change the selection.

## Nightly guard

The [Nightly guards workflow](../.github/workflows/android-wer-nightly.yml) runs on a nightly schedule or manually from the Actions tab. The “Smoke alarm alert, recorded clips” job runs all 2,634 tests through the Android alert policy and the iPhone beat detectors. On Android it combines YAMNet scores at the default threshold with the beat detectors. It compares each result with [the baseline](../scripts/sound-alerts/alarm-baseline.tsv). The job fails if any of these occur.

- A new false alert occurs.
- An alarm detected in the baseline is missed.
- A result is missing, a test changes kind or the set of tests changes.

A test that got better is listed and does not fail. The guard does not cover the higher-sensitivity floor of 0.4 or the Q3d recordings.

Since 2026-12-19 the mixed set also holds 333 synthetic carbon monoxide tests, built by `make-monoxide-set.py` inside `mix-alarm-set.py` (kinds `monoxide-alone`, `monoxide+bg0`, `monoxide+bg-6`, `monoxide-control`): the 30 alarms alone, each mixed with 5 of the 14 backgrounds at equal loudness and at 6 dB below (150 and 150, the backgrounds rotate from alarm to alarm so each is used about 11 times; all 14 for every alarm would add 540 tests, about 45 minutes on the Mac), and the three look-alike controls. The set is 2634 tests. Both replays now write `co_alerted` (a Critical `carbon_monoxide_alarm` alert as the app raises it: Android through `SoundEventPolicy` and `CarbonMonoxideAlarmPattern`, iPhone through `SoundAnalysisDetector` and `SoundEventPolicy`; the Linux iPhone replay is the beat detector alone), and every baseline has one more column per phone, `android-co`, `iphone-co`, `iphone-app-co`. In those columns the real alarms are the `monoxide-alone` and `monoxide+bg` tests, and a carbon monoxide alert on anything else (a smoke alarm clip, a speech recording, a look-alike control) is a new false alert; a carbon monoxide alarm test that no longer alerts is `NOW MISSED`. A smoke alert on a synthetic carbon monoxide test is recorded as it is (Android's YAMNet scores the beeps as a smoke alarm on some), so a change in either direction is named.

### The iPhone's sound classifier

The second job, “Smoke alarm alert, iPhone classifier”, runs on a Mac in the iOS Simulator. [SoundAlertReplayTests](../Tests/OzenPlatformTests/SoundAlertReplayTests.swift) plays the same files through the app’s `SoundAnalysisDetector` (classifier and beat detectors together) and `SoundEventPolicy` at default settings. Its [baseline](../scripts/sound-alerts/alarm-baseline-iphone-classifier.tsv) has separate `iphone-app` and `iphone-app-co` columns. Any change fails the comparison, including improvements (`NOW HEARD`, `NO LONGER FALSE`). An Xcode or simulator update can change the classifier even if the app code stays the same.

It cannot be run on the Linux builders. To change its baseline, download the artifact `sound-alert-results-iphone-classifier` of the run that has the new results and, from the repository root:

```
python3 -I scripts/sound-alerts/sound_guard.py write <index.tsv> <iphone-classifier.tsv> \
  scripts/sound-alerts/alarm-baseline-iphone-classifier.tsv --column iphone-app --exact --reason "why"
```

The two files sit in folders of their own inside the artifact. The rest of this section is about the first job.

Run it by hand on a builder laptop, from the repository root:

```
remote.sh -- /home/shrek/ozen-tools/env scripts/sound-alerts/run-sound-guard.sh
```

The script uses the clips in `$OZEN_ALARM_SET` (the shared drive if it is mounted, else `~/ozen-alarm-set`, downloading what is missing) and installs the pinned `numpy` and `ai-edge-litert` of `requirements-guard.txt` into `~/.cache/ozen-sound-guard`.

To change the baseline on purpose (a deliberate improvement, a new clip, or a loss that was decided on), do it in the same pull request as the change, with one line saying why:

```
remote.sh -g scripts/sound-alerts/alarm-baseline.tsv -- /home/shrek/ozen-tools/env scripts/sound-alerts/run-sound-guard.sh write --reason "why"
```

The reason is added to the lines at the top of the file. Check the diff: every changed row is a clip whose result changed.

## Result (2026-12-05, master 639c29b19 for Android, `origin/iphone-smoke-alarm-beat` 452e418db for iPhone)

| real alarms alerted | Android | iPhone |
|---|---|---|
| all 58 alarms, alone | 11 of 58 | 11 of 58 |
| all alarms + background, equal loudness | 139 of 812 (17%) | 139 of 812 (17%) |
| all alarms, 6 dB below background | 103 of 812 (13%) | 103 of 812 (13%) |
| 15 three-beep alarms, alone | 11 of 15 | 11 of 15 |
| three-beep alarms + background, equal loudness | 139 of 210 (66%) | 139 of 210 (66%) |
| three-beep alarms, 6 dB below background | 103 of 210 (49%) | 103 of 210 (49%) |

| non-alarm group | clips | Android false alerts | iPhone false alerts |
|---|---|---|---|
| kitchen timers | 62 | 0 | 0 |
| microwaves | 101 | 0 | 0 |
| other beepers | 42 | 0 | 0 |
| appliances | 19 | 0 | 0 |
| phones and doorbells | 11 | 0 | 0 |
| sirens and horns | 10 | 0 | 0 |
| vehicle sounds | 15 | 0 | 0 |
| speech | 17 | 0 | 0 |
| music | 18 | 0 | 0 |
| all (alone and mixed: 590 tests) | 295 | 0 | 0 |

The two phones agree on all 2272 clips. No non-alarm clip, alone or mixed, raised a smoke alarm alert.

The 11 alarms heard alone: `124734`, `182401`, `369847`, `509251`, `530094`, `608739`, `680073`, `699906`, `736926`, `851902` and `516057` (heard in 9 of 29 tests), all with the standard timing (beeps 0.5 s, a second apart, rounds 4 s apart). Of the 15 three-beep clips, four are never heard: `345497` and `325367` run about 15% and 18% fast (see below), `882929` is a 7 s clip whose loop join leaves no pause after its second round, and `577314` is a very reverberant school hall where the beeps run into each other. The other 43 alarms are not three-beep patterns (continuous tones, sirens, bells, chirps, panel beeps) and are never heard, as intended.

## Why `345497` was missed

`345497` (smoke_alarm.wav) is a real three-beep alarm at 3.09 kHz, but it runs fast: beeps 0.43 s, gaps 0.42 s, so the beeps start 0.848 s apart (the detector asks for 0.85 to 1.15 s) and a round starts every 3.39 s (the detector asks for 3.5 to 4.6 s). Every beep, gap and pause passes the other checks. `325367` (fire house alarm) is the same kind: 0.82 s apart, rounds 3.28 s apart. Their timing is the standard's scaled by 0.82 to 0.85, as if the recording ran fast or the alarm's clock does.

Widening the beep spacing to 0.80 to 1.15 s and the round spacing to 3.2 to 4.6 s makes both heard (24 and 25 of 29 tests, each phone), takes the three-beep clips alone from 11 to 13 of 15, equal-loudness mixes from 66% to 79%, and keeps 0 false alerts on all 295 non-alarm clips (590 tests) on both phones. Both detectors, Android and iPhone, now use the widened timing. The figures above are the measurements before the widening (the baseline) except where this paragraph gives the widened ones.

## With the SoundBible recording (2026-12-10, detector of master a81ee92f3, recording set of this change)

The detector is the one on master at a81ee92f3; the recordings are that master's 58 alarms plus the SoundBible fire drill this change adds to the manifest, 59 in all. Checking out a81ee92f3 alone replays the 58-alarm set.

| beat detector, current timing | Android | iPhone |
|---|---|---|
| all 59 alarms, alone | 13 of 59 | 13 of 59 |
| all alarms + background, equal loudness | 168 of 826 (20%) | 168 of 826 (20%) |
| all alarms, 6 dB below background | 123 of 826 (15%) | 123 of 826 (15%) |
| 16 three-beep alarms, alone | 13 of 16 | 13 of 16 |
| three-beep alarms + background, equal loudness | 168 of 224 (75%) | 168 of 224 (75%) |
| three-beep alarms, 6 dB below background | 123 of 224 (55%) | 123 of 224 (55%) |

No false alerts on the 590 non-alarm tests, and the phones agree on all 2301.

The new recording (`soundbible-2022`) has the standard timing (beeps and gaps of 0.5 s, rounds 4 s apart) and is missed alone; it is heard in 1 of its 14 equal-loudness mixes and 1 of 14 at 6 dB below. Its horn sits at 2.0 to 2.3 kHz, at the bottom edge of the detector's 2 to 4.5 kHz band. A frame-by-frame look suggests why it is missed: in several beeps the loudest pitch jumps by more than the 10% a beep may vary, and in the later rounds the peak slips below 2 kHz and is counted as another sound between the beeps. The detector was not changed.

## Low and wavering tones (2026-12-10)

Two kinds of alarm were missed or barely heard, on both phones.

A buzzing horn near 2 kHz (the school fire drill, SoundBible 2022, CC-BY 3.0 by Cullen Card, the 59th recording, in the section above). Its pitch does not waver. It is a buzzer with overtones every 219 Hz, and which overtone is loudest changes while it sounds:

- Within a beep the loudest one jumped between 2.0, 2.2 and 2.4 kHz, more than the 10% a beep's pitch might vary, so the beep was thrown out. This broke most rounds.
- In later rounds the loudest one was at or under 2 kHz, outside the 2 to 4.5 kHz band.

Synthetic signals (made by a script for this measurement, not recordings):

- A wavering tone (±5% around 2.05 kHz) dropped under the 2 kHz edge for part of each swing, which cut the beep apart.
- A slow waver (±5% around 2.1 or 2.2 kHz, under once a second) left the three beeps up to 10% apart in pitch, more than the 6% allowed.
- A 520 Hz square wave, the low-frequency alarm for people who sleep through high beeps, was below the band. It was heard only through its 5th harmonic at 2.6 kHz, which background sound easily covers.

### What changed

- A beep that has started may glide down to 1.9 kHz, and still counts when most of it is below 2 kHz as long as three of its frames are not. A 1.9 or 1.95 kHz tone still cannot start one.
- An overtone that is within 10 dB of the loudest for at least 80% of a beep also counts as the beep's pitch.
- All six beeps of the two rounds must be within 11% of each other in pitch (a round's three beeps had to be within 6%, and only the first beep of each round was compared with the other round).
- A second listener takes beeps from 470 to 600 Hz that carry the square wave's third harmonic (1.4 to 1.8 kHz), which has to die away when the beep stops: in enough of the beep it must be 4 dB above what the same frequency held in about two thirds of the last 1.8 s of quiet. So a steady tone at that pitch, or two that beat against each other, does not stand in for it. It keeps its own beat, with the same timing rules.

### Result

All 59 real recordings, the same on Android and iPhone. "Before" is the detector of the section above.

| beat detector | before | after |
|---|---|---|
| all 59 alarms, alone | 13 of 59 | 14 of 59 |
| all alarms + background, equal loudness | 168 of 826 (20%) | 189 of 826 (23%) |
| all alarms, 6 dB below background | 123 of 826 (15%) | 139 of 826 (17%) |
| 16 three-beep alarms, alone | 13 of 16 | 14 of 16 |
| three-beep alarms + background, equal loudness | 168 of 224 (75%) | 189 of 224 (84%) |
| three-beep alarms, 6 dB below background | 123 of 224 (55%) | 139 of 224 (62%) |

The fire drill goes from not heard alone, 1 of 14 equal-loudness mixes and 1 of 14 at 6 dB below, to heard alone, 13 of 14 and 9 of 14. No test that alerted before is silent now.

Synthetic three-beep signals, each alone, in 14 equal-loudness mixes and in 14 mixes 6 dB below (heard before → after):

| signal | alone | equal loudness | 6 dB below |
|---|---|---|---|
| 520 Hz square wave | 1 → 1 | 8 → 14 | 6 → 13 |
| 470 and 570 Hz square wave, each | 1 → 1 | 7 → 14 | 5 → 13 |
| 2.05 kHz, ±5% three times a second | 0 → 1 | 0 → 14 | 0 → 13 |
| 2.1 kHz, ±5% every two seconds | 0 → 1 | 0 → 14 | 0 → 13 |
| 2.2 kHz, ±5% every 2.7 seconds | 0 → 1 | 0 → 14 | 0 → 13 |
| 2.1, 2.15, 2.2 and 2.3 kHz wavering faster; 3.1, 3.2 and 3.4 kHz | 1 → 1 | 14 → 14 | 13 → 13 |

Neither phone’s beat detector raised a false alert before or after the change on the 590 non-alarm tests (62 kitchen timers, 101 microwaves, 42 other beepers and the rest), the 66 clips of [the Q3d study](sound-alerts-q3d-recordings.md) or 1,174 speech recordings in several languages (3.1 hours of the speech test sets).

### Held out, not used to choose settings

The settings of the low alarm's overtone rule were chosen on the same synthetic signals and sweeps that check them, so two further sets of 4,500 synthetic clips were made afterwards, with their own random seeds and with frequencies, beat rates, loudness and beep timings drawn between and beyond the ones used before, over speech and appliance recordings never mixed with an alarm here, white noise and pink noise. Each set has 2,700 sounds that are not alarms (pure low beeps beside steady or beating tones, beating pairs near 520 Hz, 1.56 kHz and 3 kHz, three notes 14% to 35% apart in the fire rhythm) and 1,800 alarms (520 Hz square waves, some beside a steady tone, and wavering tones near 2 kHz).

The first set found a fault: notes 15% apart raised an alert, because the pitch list of a beep also named the bins beside each overtone, which let beeps be about 14% apart instead of 11%. It was fixed, so only the second set has had no say in the final code.

| both phones | master | before the beating-tone rule | now |
|---|---|---|---|
| first set, false alerts of 2,700 | 0 | 222 | 0 |
| first set, alarms heard of 1,800 | 1,018 | 1,622 | 1,635 |
| second set, false alerts of 2,700 | 0 | 224 | 0 |
| second set, alarms heard of 1,800 | 1,082 | 1,609 | 1,622 |

No alarm that master hears is silent now. Against the detector before the beating-tone rule, which raised the false alerts above, a few are: 4 in the first set and 2 in the second (a square wave in loud background or beside a steady tone at its overtone, and one slow 5% waver, which sits at the 11% limit).

No real recording of a 520 Hz alarm is in the set, so the low alarm rests on synthetic signals alone.

## Carbon monoxide alarm detector (2026-12-17)

`CarbonMonoxideAlarmPattern` (Kotlin in `android/core`, Swift in `Sources/OzenKit`) listens for the four-short-beep signal: four beeps of 0.06 to 0.22 s, 0.15 to 0.30 s apart, a pause of at least 2.5 s, and two rounds 4.4 to 7 s apart, all eight beeps at one pitch in the 2 to 4.5 kHz band. It is the same machinery as the three-beep listener, without the 520 Hz path. It raises its own critical sound, `carbon_monoxide_alarm`, wherever the smoke alarm beat raises `smoke_detector`.

No recording of a real carbon monoxide alarm has been tested. The alarms below are synthesised by `make-monoxide-set.py` (five pitches from 2.9 to 3.7 kHz, a pure tone and a piezo-like tone with a second and third harmonic, three timings: 0.10 s beeps 0.10 s apart with a 5 s pause, 0.11/0.09/4 s, 0.09/0.09/4.5 s), alone and mixed with the same 14 backgrounds as the smoke alarm set at equal loudness and at 6 dB below. Three look-alike controls (four half-second beeps, the three-beep smoke signal, even short beeps) must stay silent.

This experiment used all 14 backgrounds. The nightly check later used five per alarm. To repeat the full experiment, start with the [replay folders](#how-to-re-run) and set `SPEECH` to the folder of 993 speech recordings converted to 16 kHz mono 16-bit PCM. The separate index keeps synthetic alarms out of the 2,301 recorded tests used to count false alerts.

```bash
tools=scripts/sound-alerts
awk -F '\t' 'NR == 1 || $2 ~ /^(alarm|other)/' "${WORK:?Set WORK to the replay folder}/mixed/index.tsv" > "$WORK/recorded.tsv"
python3 -I "$tools/make-monoxide-set.py" "$WORK/alarms/clips" "$tools/alarm-set.tsv" "$WORK/monoxide"
for phone in android iphone; do
  "$tools/replay-alarm-set.sh" "$phone" "$WORK/monoxide" "$WORK/$phone-co.tsv" monoxide
  "$tools/replay-alarm-set.sh" "$phone" "$WORK/mixed" "$WORK/$phone-mixed.tsv" monoxide
  "$tools/replay-alarm-set.sh" "$phone" "${SPEECH:?Set SPEECH to the speech recordings}" "$WORK/$phone-speech.tsv" monoxide
  python3 -I "$tools/report-monoxide-set.py" "$WORK/monoxide/index.tsv" "$WORK/recorded.tsv" \
    "$phone=$WORK/$phone-co.tsv,$WORK/$phone-mixed.tsv,$WORK/$phone-speech.tsv"
done
```

The recorded set included 590 non-alarm tests. Both detectors agreed on every file in the 2026-12-17 run.

| carbon monoxide alarm alerted | Android | iPhone |
|---|---|---|
| 30 synthetic alarms, alone | 30 of 30 | 30 of 30 |
| with a background, equal loudness (420 mixes) | 363 (86.4%) | 363 (86.4%) |
| 6 dB below the background (420 mixes) | 207 (49.3%) | 207 (49.3%) |
| look-alike controls | 0 of 3 | 0 of 3 |

False alerts: none in the 2301 tests of the smoke alarm set (the 590 non-alarm tests, the 59 real alarms and their 1652 mixes) and none in the 993 speech recordings, on either phone.

### Carbon monoxide in the nightly (2026-12-19)

Why the nightly said "0 carbon monoxide alerts in all 2301 tests": the set has no carbon monoxide recording (none of the 59 alarm clips is a four-beep alarm, no title mentions one), and the Android replay ran only the smoke listener, so only the iPhone replay could count one. Both apps feed every chunk of audio to `CarbonMonoxideAlarmPattern` (`YamnetSoundDetector`, `SoundAnalysisDetector`), so the detector was on the path of the phones all along; the nightly now plays the synthetic alarms through it.

Result of the 333 synthetic tests (30 alarms alone, 150 mixes at equal loudness, 150 at 6 dB below, 3 look-alike controls). Android: replay of this change on a builder, and the nightly job on GitHub passes against the baseline. iPhone: run 50485894224 (Xcode 27.1 simulator), the app's own `SoundAnalysisDetector` and `SoundEventPolicy`; the Linux beat replay gives the same numbers.

| carbon monoxide alert raised | tests | Android | iPhone app |
|---|---|---|---|
| alone | 30 | 30 (100%) | 30 (100%) |
| equal loudness | 150 | 128 (85%) | 128 (85%) |
| 6 dB below | 150 | 76 (51%) | 76 (51%) |
| look-alike controls | 3 | 0 | 0 |
| the 2301 smoke tests | 2301 | 0 | 0 |

A carbon monoxide alert comes from the beat alone, so the two phones agree test by test. The synthetic alarms are also heard by the sound classifiers as a smoke alarm or a beeper, so a smoke alert comes with it: Android (YAMNet) on 15 of 30 alone, 2 of 150 and 1 of 150 mixed, and on all 3 controls; Apple's classifier on 30 of 30 alone, 115 of 150 and 87 of 150 mixed, and on all 3 controls. These are recorded in the baselines as they are and are not claims about a real carbon monoxide alarm, which was never tested. No test of the 2301 changed on the iPhone app, and 17 smoke alarm tests the beat detector already hears on both phones (on Android 4 of them) entered `alarm-baseline.tsv`, which was behind the code. The iPhone replay took 2 h 26 min with the 333 added tests, inside the 180 minute limit.

## What the iPhone alerts on, and what it misses (2026-12-18)

The iPhone numbers are the "iPhone classifier" job of nightly run 50312301443 (Xcode 27.1 simulator; the branch of the pull request that added the job). The Android numbers are the same nightly's job of master d51456555, on the same 2301 clip names (the name lists are identical). "Alerted" is the Critical smoke alert as the app raises it: Android is YAMNet through `SoundEventPolicy` plus the beat; iPhone is Apple's classifier plus the beat, through `SoundEventPolicy`. Three-beep means the 15 clips marked three-beep in the mixed set's `index.tsv` (the fire drill, which `mix-alarm-set.py` does not mark, is its own row); "other alarms" are the 43 continuous tones, sirens, bells, chirps and panel beeps. Nothing in the real set is a 520 Hz alarm or a carbon monoxide alarm; those are synthetic and are in the next table.

| real alarm tests alerted | tests | iPhone app | Android | iPhone beat alone |
|---|---|---|---|---|
| three-beep, alone | 15 | 15 | 15 | 13 |
| three-beep, equal loudness | 210 | 203 (97%) | 197 (94%) | 176 |
| three-beep, 6 dB below | 210 | 185 (88%) | 168 (80%) | 130 |
| fire drill, alone / equal / 6 dB below | 1 / 14 / 14 | 1 / 13 / 9 | 1 / 14 / 10 | 1 / 13 / 9 |
| other alarms, alone | 43 | 15 (35%) | 15 | 0 |
| other alarms, equal loudness | 602 | 197 (33%) | 111 (18%) | 0 |
| other alarms, 6 dB below | 602 | 169 (28%) | 88 (15%) | 0 |
| all real alarm tests | 1711 | 807 (47%) | 619 (36%) | 342 |

| non-alarm tests falsely alerted | tests | iPhone app | Android |
|---|---|---|---|
| alone | 295 | 43 (15%) | 9 |
| equal loudness with a background | 295 | 21 (7%) | 1 |
| all | 590 | 64 (11%) | 10 |

The iPhone's 64 false-alert tests come from 44 clips (each clip is tested twice, alone and at equal loudness with a background): 34 of the 202 microwave tests, 17 of the 124 kitchen timer tests and 13 of the 84 other beeper tests, none from appliances, phones and doorbells, sirens and horns, vehicles, speech or music. Six of the 44 clips are among the nine Android also alerts on; the other 38 are new to the iPhone's classifier.

- The iPhone app hears more real alarm tests than Android (807 against 619): 237 that Android misses, against 49 that only Android's YAMNet hears.
- What the iPhone misses is the alarms that are not three-beep patterns: 866 of the 904 misses (the other 38: 32 three-beep tests of 435 and 6 fire drill tests of 29, which the beat detector loses in noise). 24 of the 59 recordings are never heard in any of their 29 tests, and none of the 24 is a three-beep clip. Android never hears 25.
- The pattern detectors already run on the iPhone path in the real app. `SoundAnalysisDetector` (`App/Ozen/ViewModels/LiveCaptionViewModel.swift:366` builds it) feeds every chunk of audio to `SmokeAlarmPattern`, which includes the 520 Hz listener, and to `CarbonMonoxideAlarmPattern`, before it hands the chunk to Apple's classifier. So there is nothing to wire in. The replay test counts only `smoke_detector` Critical alerts, so a carbon monoxide alert would not show in the nightly file; the same clips through `CarbonMonoxideAlarmPattern` offline (the iPhone replay with `monoxide`) raise it on none of the 2301 tests, 0 false alerts on the 590 non-alarm tests, and catch none of the iPhone's misses. The beat detector replayed offline alerts on 342 tests, every one of which the app also alerts on, so no miss is a beat the app lost.
- The two synthetic kinds, from the sections above, rest on the beat listener alone, and Apple's classifier was not run over them: the 520 Hz square wave is heard in 1 of 1 alone, 14 of 14 at equal loudness and 13 of 14 at 6 dB below; the carbon monoxide alarm in 30 of 30 alone, 363 of 420 and 207 of 420.

### Proposal, not done

Any change that raises recall or cuts false alerts on the classifier's side is a choice about how a missed alarm weighs against a false one, and the nightly file does not hold the numbers to make it: it records only alerted or not, not the classifier's confidence.

1. Record the classifier's highest confidence per clip in the replay (done 2026-12-19, see the next section), so a different floor can be tried offline in seconds and not by a new nightly. This is the step before any threshold change; the floor, `SoundEventPolicy.minimumConfidence` 0.6 and `sensitiveConfidence` 0.4, is a product choice the owner makes.
2. The 15% false-alert rate on non-alarm sounds played alone is almost all microwaves, timers and beepers, the same sounds Android's classifier confuses (see "No safe veto" above). The earlier search found no rule from the sound itself that drops them and keeps every real alarm, and Apple's classifier cannot be run on Linux to look again, so a veto is not proposed.
3. The 866 missed tests of continuous alarms need a detector for a steady tone or siren in the alarm band, which is exactly what an oven timer and a microwave end beep also are (clips `134952`, `149506`, `489598`, `488697` above). It would raise recall on the sounds the iPhone misses most and risks false alerts on the 590 non-alarm tests, so it is not made here.
4. Android's YAMNet hears 49 tests the iPhone does not. Bundling it on the iPhone, beside Apple's classifier, would add model size and battery cost and is a product choice.

### Classifier confidence per test (2026-12-19)

The iPhone replay now writes, besides `alerted`, five more columns for every test: `smoke_confidence` and `smoke_label` (the highest score Apple's classifier gave a smoke-alarm label, `smoke_detector` and any `fire_alarm`, in any window; 0 and `-` when it never reached the 0.3 the detector forwards), `smoke_beat` and `co_beat` (whether `SmokeAlarmPattern` and `CarbonMonoxideAlarmPattern` fired on the same audio, run beside the detector in the test), and `co_alerted` (a Critical carbon monoxide alert through `SoundEventPolicy`, counted on its own). The comparison with the baseline reads `alerted` and `co_alerted` only (the latter as its own `-co` column), so the confidence, label and beat columns change no verdict. The check that Apple's classifier produced output counts only readings the beat detector cannot make: `smoke_detector` and `carbon_monoxide_alarm` are not counted, so a beat-only run with a dead classifier fails. The beat detector gives its own readings a fixed 0.9; where it fired, a reading of exactly 0.9 is not counted as the classifier's. The score is written at full precision (`String(smokeConfidence)`), because the policy compares the exact value: a 0.59996 written as 0.6000 would read as an alert the app refuses.

`scripts/sound-alerts/iphone_thresholds.py <mixed>/index.tsv iphone-classifier.tsv [--thresholds 0.4 0.5 ...]` turns the file into the tables below, and the nightly job prints it into its summary and keeps it as `sound-thresholds-iphone.txt`. A test alerts at a confidence when the beat detector fired and the confidence is no higher than the 0.9 the app gives the beat (`smokeAlarmBeatConfidence`; the policy needs the reading at or above the confidence, so above 0.9 a beat-only test no longer alerts), or the classifier's top score is at or above it; at 0.6, the app's floor, that rule agreed with the recorded `alerted` on all 2301 tests of run 50465958730. In run 50489873187, the beep and microwave check below changed 51 results (2250 of 2301 agree). One alert per test is all the policy can raise in a test of 24 to 30 s (the cooldown is 20 s), so nothing else is lost. Nothing is measured below 0.3.

From nightly run 50465958730 (Xcode 27.1 simulator, this branch; the same 2301 tests as the table above, and every number at 0.6 equals it):

| type, condition | tests | beat alone | >=0.4 | >=0.5 | >=0.6 (now) | >=0.7 | >=0.8 | >=0.9 |
|---|---|---|---|---|---|---|---|---|
| fire drill, alone | 1 | 1 | 1 (100%) | 1 (100%) | 1 (100%) | 1 (100%) | 1 (100%) | 1 (100%) |
| fire drill, equal loudness | 14 | 13 | 13 (93%) | 13 (93%) | 13 (93%) | 13 (93%) | 13 (93%) | 13 (93%) |
| fire drill, 6 dB below | 14 | 9 | 9 (64%) | 9 (64%) | 9 (64%) | 9 (64%) | 9 (64%) | 9 (64%) |
| three-beep, alone | 15 | 13 | 15 (100%) | 15 (100%) | 15 (100%) | 15 (100%) | 15 (100%) | 15 (100%) |
| three-beep, equal loudness | 210 | 176 | 204 (97%) | 204 (97%) | 203 (97%) | 202 (96%) | 200 (95%) | 197 (94%) |
| three-beep, 6 dB below | 210 | 130 | 191 (91%) | 187 (89%) | 185 (88%) | 185 (88%) | 179 (85%) | 172 (82%) |
| other alarms, alone | 43 | 0 | 19 (44%) | 19 (44%) | 15 (35%) | 15 (35%) | 12 (28%) | 11 (26%) |
| other alarms, equal loudness | 602 | 0 | 229 (38%) | 216 (36%) | 197 (33%) | 179 (30%) | 151 (25%) | 128 (21%) |
| other alarms, 6 dB below | 602 | 0 | 206 (34%) | 191 (32%) | 169 (28%) | 146 (24%) | 131 (22%) | 113 (19%) |
| all real alarm tests | 1711 | 342 | 887 (52%) | 855 (50%) | 807 (47%) | 765 (45%) | 711 (42%) | 659 (39%) |

| group | tests | beat alone | >=0.4 | >=0.5 | >=0.6 (now) | >=0.7 | >=0.8 | >=0.9 |
|---|---|---|---|---|---|---|---|---|
| alone | 295 | 0 | 57 (19%) | 51 (17%) | 43 (15%) | 34 (12%) | 23 (8%) | 13 (4%) |
| equal loudness | 295 | 0 | 38 (13%) | 29 (10%) | 21 (7%) | 14 (5%) | 7 (2%) | 1 (0%) |
| all | 590 | 0 | 95 (16%) | 80 (14%) | 64 (11%) | 48 (8%) | 30 (5%) | 14 (2%) |
| appliance | 38 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| beeper | 84 | 0 | 23 (27%) | 21 (25%) | 13 (15%) | 13 (15%) | 8 (10%) | 4 (5%) |
| kitchen-timer | 124 | 0 | 19 (15%) | 17 (14%) | 17 (14%) | 11 (9%) | 6 (5%) | 5 (4%) |
| microwave | 202 | 0 | 51 (25%) | 40 (20%) | 34 (17%) | 24 (12%) | 16 (8%) | 5 (2%) |
| music | 36 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| phone-door | 22 | 0 | 1 (5%) | 1 (5%) | 0 | 0 | 0 | 0 |
| siren-horn | 20 | 0 | 1 (5%) | 1 (5%) | 0 | 0 | 0 | 0 |
| speech | 34 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| vehicle-beep | 30 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |

- Carbon monoxide: 0 alerts and 0 beat firings in all 2301 tests (the nightly now also plays synthetic alarms, see above), as the offline replay said; the catalog treats `carbon_monoxide_alarm` as beat-only, so Apple's classifier adds nothing to it.
- Raising the floor from 0.6 to 0.9 takes the false alerts from 64 to 14 tests and real alarm recall from 47% to 39% (807 to 659 tests); lowering it to 0.4 gives 887 tests (52%) and 95 false alerts. 14 non-alarm tests still alert at 0.9, four of them scored above 0.98 (`134952`, `49166`, `651011`, `254814`). The three-beep and fire drill rows barely move, because the beat detector hears them at any floor; the change is all in the continuous alarms.
- The replay took about 1 h 58 min on GitHub's Mac (build included), and the first attempt (run 50451562554) was cut off at the old two-hour limit with about 2100 of 2301 tests played, so the job's limit is now 180 minutes.
- - Above 0.9 the beat detector stops counting: at 0.95 the real alarm recall is 460 of 1711 tests (27%) and 5 non-alarm tests alert, where counting every beat as an alert would have shown 609 (36%). The 0.4 to 0.9 columns above are the same either way. The classifier scores in this run's file were written to four decimals, and none of them sits exactly on a threshold, so none of the 0.4 to 0.9 counts is in doubt.
Choosing the floor is the owner's call; this section holds the numbers for it.

### Why the iPhone alerts on more timers than Android (2026-12-19)

The runs below measured the original smoke alert change. The current baseline comes from master. Repeat the full clip replay with carbon monoxide detection before landing this rule.

Before this change, both phones used the same rule for smoke alerts. Both forward a reading of 0.3 or more, and `SoundEventPolicy` (Swift and Kotlin, with shared cases) raises a Critical `smoke_detector` alert for one reading of 0.6 or more (0.4 when the person made the sound sensitive). There is no number of windows in a row, because `smoke_detector` is not one of the `sustainedIdentifiers`, and the cooldown is 20 s. The beat detector's reading (a fixed 0.9) is an OR on both, not a check that comes first. What differs is the classifier:

| | Android | iPhone |
|---|---|---|
| classifier | YAMNet, 521 labels | Apple's SoundAnalysis `version1` |
| window, step | 0.975 s every 0.4875 s | 1.5 s every 0.75 s |
| labels that make `smoke_detector` | `Smoke detector, smoke alarm` and `Fire alarm` (the higher of the two) | `smoke_detector` only; no `fire_alarm` reading appeared in the 2301 tests |

So the extra false alerts (64 of 590 tests against 10) come from Apple's classifier scoring a microwave or timer beep 0.6 or more as a smoke detector where YAMNet does not, not from a looser rule.

Rules tried offline on the iPhone's scores. The per-test scores of run 50465958730 give a floor; the scores window by window of the 871 tests that alert (run 50482323830, a one-off test that is not kept in the repository: every window's catalog scores of 0.3 or more with the window's end time) give the others. The beat detector counts in every row. There are 435 three-beep tests, 29 fire drill, 1247 other alarms and 590 non-alarm:

| rule | three-beep | fire drill | other alarms | false alerts (microwave, timer, beeper) |
|---|---|---|---|---|
| original rule: one window of 0.6 or more | 403 | 23 | 381 | 64 (34, 17, 13) |
| Android's rule: the same | 403 | 23 | 381 | 64 |
| one window of 0.7 or more | 402 | 23 | 340 | 48 (24, 11, 13) |
| one window of 0.9 or more | 384 | 23 | 252 | 14 (5, 5, 4) |
| 2 windows in a row of 0.6 or more | 389 | 23 | 290 | 32 (17, 9, 6) |
| 0.9 alone, else 2 windows within 2 s of 0.6 or more | 395 | 23 | 298 | 38 (20, 9, 9) |
| 3 windows in a row of 0.8 or more | 364 | 23 | 188 | 5 (1, 2, 2) |
| no alert when `beep` or `microwave_oven` scores within 0.3 of the smoke reading in the same window | 403 | 23 | 365 | 29 (9, 9, 11) |

Every rule that raises the floor or counts windows loses three-beep tests that only the classifier hears (84 of the 464 three-beep and fire drill tests): from 1 (a floor of 0.7) to 39 of the 403. The last rule loses none: in those tests the smoke reading has no `beep` or microwave score within 0.3, while for 35 of the 64 false alerts it has one. Margins of 0.1, 0.2, 0.3 and 0.4 all keep 403 and 23 and leave 41, 34, 29 and 24 false alerts; 0.3 was taken. Split by recording name into two halves, each half keeps its three-beep and fire drill tests and loses about half its false alerts (33 to 14 and 31 to 15).

### The rule, and what it costs

A classifier smoke reading is no alert when, in the same 1.5 s window, `beep` or `microwave_oven` scored within 0.3 of it (`SoundEventPolicy.smokeAlarmRivalMargin`, `SoundEventCatalog.smokeAlarmRivals`), unless the person made the smoke detector sensitive. The beat detector's reading never has a rival, so it always alerts. The rule is the iPhone's only: the margin comes from Apple's scores, and YAMNet's were not measured for it (its replay file holds no `beep` or microwave column), so Android and the shared cases are unchanged.

Run 50489873187 (this change, the same 2301 tests, Xcode 27.1 simulator) against run 50465958730 (before):

| real alarm tests alerted | tests | before | after |
|---|---|---|---|
| three-beep, alone / equal loudness / 6 dB below | 15 / 210 / 210 | 15 / 203 / 185 | 15 / 203 / 185 |
| fire drill, alone / equal loudness / 6 dB below | 1 / 14 / 14 | 1 / 13 / 9 | 1 / 13 / 9 |
| other alarms, alone | 43 | 15 | 15 |
| other alarms, equal loudness | 602 | 197 | 190 |
| other alarms, 6 dB below | 602 | 169 | 160 |
| all real alarm tests | 1711 | 807 (47%) | 791 (46%) |

| non-alarm tests falsely alerted | tests | before | after |
|---|---|---|---|
| kitchen timers | 124 | 17 | 9 |
| microwaves | 202 | 34 | 9 |
| other beepers | 84 | 13 | 11 |
| alone / equal loudness | 295 / 295 | 43 / 21 | 18 / 11 |
| all | 590 | 64 (11%) | 29 (5%) |

The 16 real alarm tests lost are of five recordings that are not three-beep patterns, and none is lost in every test: `419239` (battery low chirp, 7 of its 24 heard tests), `210513` (fire alarm, 5 of 21), `824778` (smoke detector, 2 of 7), `388709` (1 of 18) and `874698` (panel beeps, 1 of 25). All 35 recordings heard before are still heard in some test, and 20 clips (was 44) still alert falsely.

The rule is fitted to this set and to Apple's classifier of Xcode 27.1. A newer classifier can score `beep` differently, and the nightly file (`--exact`) shows it.

## A detector for tones that last or sweep: measured, not built (2026-12-19)

The iPhone app misses 904 of the 1711 real alarm tests and Android 1092. Only 38 of the iPhone's misses are three-beep alarms (see the section above). This section asks whether one more detector, for a loud tone that lasts or sweeps, would hear the rest without a new false alert. A steady-tone detector would not. A repeated-sweep detector hears 50 to 56 more tests (about 6%) with no false alert, but only on the three wail sirens it was tuned on, so nothing is added to the apps. The prototype is `scripts/sound-alerts/tone-siren-prototype.py` (numpy, with the frame maths a phone detector would use: 1024-sample Hann frames every 512 samples, the loudest bin, searched only between 350 Hz and 4.5 kHz, the sum of the five bins around it over five times the median of that band, and the frame's level in dBFS). It is not a class in `OzenKit`: nothing is proven on enough recordings, so it would be code no phone runs.

For this historical replay, use a separate copy of the mixed folder with the 2,301 recorded rows in `index.tsv` (the `recorded.tsv` above). Otherwise the prototype also counts synthetic carbon monoxide tests as non-alarm sounds.

```
python3 -I scripts/sound-alerts/tone-siren-prototype.py <mixed> <speech 16 kHz pcm> iphone.tsv android.tsv <cache folder>
```

`iphone.tsv` and `android.tsv` are the per-clip results of the nightly (run 50465958730 for the iPhone classifier, the scheduled nightly of master f38317779 for Android). The speech folder is 1139 speech recordings (`he`, `other*` and `raw-he` of the test-speech set, converted to 16 kHz mono PCM), more than the 993 of the carbon monoxide section. The features are cached per clip under a name that includes a hash of the audio and of the feature code, so a rebuilt clip or a changed script is measured again.

The first version of these numbers (before review) searched 500 Hz to 5.1 kHz, smoothed the pitch with zero padding (a fake drop at both ends of every tone stretch, which cut real sweeps into pieces and invented sweeps in speech), repeated the feature arrays instead of the audio in the looped test, and could reuse features of an older clip. The numbers below come from the corrected script.

### What is missed, by kind

The kind comes from a rough rule on the recording alone (the share of frames with a clear tone, and the spread of that tone's pitch), not from listening. Three-beep is the 15 marked in `index.tsv` plus the fire drill. Tests heard, of the tests of that kind:

| kind of recording | recordings | tests | iPhone app | Android |
|---|---|---|---|---|
| three-beep | 16 | 464 | 426 (92%) | 405 (87%) |
| steady or pulsed tone | 20 | 580 | 265 (46%) | 151 (26%) |
| siren, sweep or two-tone | 14 | 406 | 37 (9%) | 28 (7%) |
| bell, buzzer or horn with no steady pitch | 9 | 261 | 79 (30%) | 35 (13%) |

- Siren, sweep or two-tone: `155969 165542 204960 210513 22457 316843 382614 563284 609721 613650 623746 802099 82797 830310`. This is the biggest gap, 369 of the iPhone's 904 misses. `165542`, `382614` and `613650` are wail sirens: a tone that sweeps between about 500 and 1000 Hz, jumps back and sweeps again, a new sweep every 1.1 to 1.5 s.
- Bell, buzzer or horn: `237030 273626 388709 393524 419239 460310 780508 824778 863217`. A bell or a buzz has no pitch a tone detector can hold.
- Steady or pulsed tone: `121908 155006 170944 319413 338355 372087 386756 44029 467435 557484 660302 666761 72757 783829 792484 792642 827736 828487 834335 874698`. Most are heard already; `386756` alternates two tones, 800 and 970 Hz, several times a second, and the rule files it here.
- The 24 recordings the iPhone never hears (none is three-beep): 11 sirens, sweeps or two-tone (`155969 165542 204960 316843 382614 563284 613650 623746 802099 82797 830310`), 4 bells and buzzers (`237030 273626 393524 460310`) and 9 steady or pulsed tones (`121908 319413 338355 386756 467435 660302 72757 783829 828487`). Android never hears 25: the same list without `319413` and `467435`, and with `44029`, `780508` and `874698`.

### What the prototype hears, and what it falsely alerts on

Two prototypes, each replayed over all 2301 tests (the 590 non-alarm tests among them: 62 kitchen timers, 101 microwaves, 42 other beepers and the rest) and the 1139 speech recordings. A test counts when the prototype fires at any point of the clip.

- Steady tone: in some window of 6 or 10 s, the share of frames that have a clear tone (the sum of the five bins around the loudest bin is at least SNR dB over five times the median of the band, the frame's level is at least L dBFS (no quieter than L), and the loudest bin lies between 350 Hz and 4.5 kHz) is at least 90% (97% for one row). Sirens and two-tone alarms pass it too, since only the presence of a clear tone counts, not its pitch.
- Repeated sweeps: tone frames joined while the pitch moves under about 4% a frame, each stretch cut into rising and falling runs of at least a third of an octave; it fires on 3 or 4 runs in a row of similar length, no more than 0.4 s apart.

| prototype | iPhone misses heard (of 904) | Android misses heard (of 1092) | recordings | false alerts, of 590 non-alarm tests | speech, of 1139 |
|---|---|---|---|---|---|
| steady tone, 6 s, SNR 30, level -35 | 171 | 179 | 31 | 20 (15 clips) | 0 |
| steady tone, 6 s, SNR 35, level -35 | 97 | 109 | 20 | 6 (4 clips) | 0 |
| steady tone, 10 s, SNR 40, level -35 | 36 | 42 | 9 | 1 (`413391`) | 0 |
| steady tone, 10 s, SNR 35, level -35, 97% | 31 | 35 | 6 | 1 (`413391`) | 0 |
| steady tone, 6 s, SNR 30, level -15 | 4 | 4 | 2 | 0 | 0 |
| repeated sweeps, 4 runs, SNR 25, level -35 | 50 | 50 | 3 | 0 | 0 |
| repeated sweeps, 4 runs, SNR 20, level -35 | 55 | 55 | 3 | 0 | 0 |
| repeated sweeps, 3 runs, SNR 25, level -35 | 56 | 56 | 3 | 0 | 0 |

Where the extra tests come from, for the first row: 102 are siren, sweep or two-tone recordings, 62 steady or pulsed tones, 3 bells or buzzers and 4 three-beep tests the beat detector lost. The three recordings of the sweep rows are the wail sirens `165542`, `382614` and `613650`.

The false alerts of the two 6 s rows are sounds the set files as not alarms: an electronic alarm sequence (`389775`, "Alarms from hell"), a pure 1.2 kHz tone that lasts 21 s (`413391`, "Jarring synth alarm"), a rising and falling sweep sound effect (`119634`), a dial tone (`360480`) and, in the SNR 30 row only, a fax, two pieces of music, a clarinet, a trumpet, a violin, a bus, a recording titled "Alarms" (`407240`) and three microwave recordings (`268525`, `541598`, `742793`). The 10 s rows alert on `413391` and nothing else, so none of the 62 kitchen timers, 101 microwaves and 42 other beepers holds a clear tone that long. To test that, each non-alarm clip alone was looped to 24 s like the alarms, by repeating the audio itself before the features are taken, so the frames across the join are counted: the 10 s rows, the level -15 row and the sweep rows alert on the same clips as before, the SNR 35 row on one more (5 of the 295 clips looped, 4 not looped) and the SNR 30 row on one more (11 looped, 10 not).

No false alert here means none of the 590 non-alarm tests and none of the 1139 speech recordings. The operating points with no false alert are the steady row at level -15, which hears 4 of the iPhone's 904 misses (two recordings), and the three sweep rows, which hear 50, 55 and 56 (5.5% to 6.2%), all from the same three wail sirens (`165542`, `382614`, `613650`). That is a change from the first version of these numbers, where the sweep rows heard 4 to 23 tests and the three-run row alerted on 13 speech recordings: the zero padding of the pitch track had cut each real sweep into pieces and invented sweeps at both ends of every tone stretch. The first steady row with real recall, 36 tests of 9 recordings at 10 s (31 of 6 at 97%), still alerts on a steady synthetic tone that nothing I tried tells from the steady alarms it must hear: loud, narrow and steady, as a steady alarm tone is. The sweep rows are tuned on the three sirens that they hear, so 50 to 56 is what they hear on sirens they were tuned on, not a measure for sirens in general.

What stops this: for steady tones, sounds that look like an alarm are in the non-alarm set and each of them alerts every steady-tone prototype sensitive enough to matter. For sweeps, nothing alerts falsely, and what is left is three recordings of one kind of siren. The siren and low-tone alarms are also the ones that fall under a background at the same level, because the background lowers the tone's height over the spectrum.

### Proposal, not done

1. Keep the apps as they are for now. A steady-tone detector that hears 36 more tests of 904 (4%) and alerts on a steady alarm-like tone is not worth a Critical alert's trust. A repeated-sweep detector hears 56 more tests (6%) with no false alert on this set, but they are three recordings it was tuned on, so it is worth building only once it passes recordings it has not seen (point 2).
2. If a siren or steady-tone listener is wanted, the missing piece is data, not code: recordings of real wail sirens, two-tone horns and low (500 to 1000 Hz) fire bells in rooms, and of a continuous oven or washing machine tone through a phone microphone, so that a rule can be tuned on one set and tested on another. Today three sirens carry the whole result.
3. Cheaper first step, as the proposal above says: the iPhone classifier's confidence per clip is now recorded (the section above); see whether a lower floor, which is the product choice the owner makes, hears more of these than a new detector could.

### Held-out sirens: the sweep rule does not carry over (2026-12-19)

Point 2 above asked for recordings the rule was not tuned on. These are 12 real siren and alarm recordings from Wikimedia Commons (each file's licence page is in `scripts/sound-alerts/siren-set.tsv`: CC0, public domain, CC BY 4.0, CC BY-SA 3.0, 3.0 au and 4.0). A first version also used 8 CC0 recordings from BigSoundBank, but that site's robots.txt disallows its audio folder (`/UPLOAD/`) for every crawler, so they were removed, and their results with them; they are listed at the end of this section for a person to download by hand. `fetch-siren-set.py` now reads the robots.txt of each host and refuses any file that the host disallows either for the script's own name (`sound-alert-measurement`) or for every agent. It checks every address in the list before it downloads anything, and it checks again before it follows a redirect, so a redirect to another host's file that host disallows is refused, not fetched. The audio is not in the repository, as with the other sets: the manifest holds the licence, author, source page, download address and SHA-256 of each file, and `fetch-siren-set.py` downloads them, checks the checksums and converts them with ffmpeg to 16 kHz mono.

| style | recordings |
| --- | --- |
| civil sirens (steady, wail or rising-falling) | Israeli missile alert, Swedish public announcement test, Swiss general alarm and water alarm, Austrian Saturday test, German village motor siren, Chinese air raid, pneumatic air raid siren |
| two-tone (hi-lo) vehicle horns | German fire engine (1960s) and police car (about 2010) |
| wail, yelp and piercer of a fire engine | one US recording |
| building alarms | a building fire alarm sounder |

They were mixed by the same unchanged `mix-alarm-set.py` (`mix-siren-set.py` only builds its manifest): alone, at equal loudness and 6 dB below, over the same 14 backgrounds, the first 30 s of each recording, repeated to 24 s when shorter. The rule is the unchanged one (4 repeated sweeps, SNR 25 dB, level -35 dB), and the two looser sweep rows of the section above are shown too, not tuned.

For `<non-alarm tests>`, use a separate folder with the 590 matching PCM files and an `index.tsv` containing only the header and rows of kind `other-alone` or `other+bg0`. The replay scores every row in that file.

```
python3 -I scripts/sound-alerts/fetch-siren-set.py scripts/sound-alerts/siren-set.tsv <new empty folder>
python3 -I scripts/sound-alerts/mix-siren-set.py <folder>/clips <alarm set>/clips scripts/sound-alerts/alarm-set.tsv scripts/sound-alerts/siren-set.tsv <mix folder>
python3 -I scripts/sound-alerts/siren-heldout.py <mix folder>/mixed <non-alarm tests> <speech 16 kHz pcm> <cache folder> scripts/sound-alerts/siren-set.tsv
```

| | heard alone | equal loudness | 6 dB below | false alerts (590 non-alarm tests, 295 non-alarm clips looped to 24 s, 1139 speech recordings) |
| --- | --- | --- | --- | --- |
| the 3 tuned sirens, 4 runs SNR 25 | 3 of 3 | 27 of 42 tests | 20 of 42 | 0 |
| the 12 Commons sirens, 4 runs SNR 25 | 0 of 12 | 0 of 168 | 0 of 168 | 0 |
| the 12 Commons sirens, 4 runs SNR 20 | 0 of 12 | 0 of 168 | 0 of 168 | 0 |
| the 12 Commons sirens, 3 runs SNR 25 | 1 of 12 (the fire engine's wail and yelp) | 0 of 168 | 0 of 168 | 0 |

What the false-alert column counts: a non-alarm test is one of the 295 non-alarm clips either alone or mixed at equal loudness with one background (590 tests); the looped row has one test per clip (295 clips, each repeated to 24 s alone); the speech row has one test per recording (1139). Only inputs long enough for one 64 ms frame (2048 bytes of 16 kHz PCM) are measured. `siren-heldout.py` prints, for each group, how many it measured and how many were too short, so an empty file cannot pass as a clean test. In the run above no input was too short: all 590 + 295 + 1139 were measured.

The rule hears none of the 12 recordings, not even alone, so there is no per-siren recall to tabulate. It fails for three reasons that the pitch tracks show (the loudest bin of each 64 ms frame):

- Not a sweep. The Chinese air raid recording, the Swiss water alarm and the building alarm sounder stay on one note for most of the 30 s (390 Hz, 405 Hz, and 2.4 to 2.9 kHz for the sounder), and the two-tone horns jump between notes with no glide.
- Too slow. The Austrian Saturday test rises and falls over 10 to 12 s, one or two sweeps in the 30 s used.
- The loudest bin jumps. In the Israeli and Swedish sirens, the pneumatic siren and the German motor siren it wanders over 370 to 1235 Hz, 357 to 1431 Hz, 391 to 2358 Hz and 384 to 1703 Hz (5th to 95th percentile) with no smooth stretch longer than 3.5 s, which fits sounds rich in harmonics. In the three tuned sirens it follows a smooth line that rises and falls about one octave in one to one and a half seconds.

One recording has a quiet stretch (the Swedish test is mostly below -35 dB in its first 30 s), but the rule also misses its loud parts. All 590 non-alarm tests, the 295 looped clips and the 1139 speech recordings stay at zero false alerts for all three sweep rows, so the rule is safe but narrow: it hears fast wail sirens whose loudest bin follows a smooth line, and on this evidence not other kinds of siren.

Conclusion: the 50 to 56 tests gained on the three tuned sirens do not predict anything about other sirens, so the sweep rule is not wired into either phone. What the held-out set would need from a detector, if one is wanted: hold a stretch of alarm-level tone for several seconds (two-tone horns and hi-lo alarms), follow the pitch through harmonic jumps, and accept sweeps of 10 s. Such a rule would be tuned on half of these 12 plus the three tuned sirens and tested on the other half, with new recordings added for each style that has only one or two (Israeli wail, evacuation tones, French two-tone horns), and with the same false-alert check. The 590 non-alarm tests and 1139 speech recordings are the bar: any new rule that alerts on one of them is not shippable.

Owner downloads: these 8 CC0 recordings from BigSoundBank (France; vehicle sirens, evacuation and fire alarms, the national alert) can be downloaded by a person in a browser, with no account. This repository's scripts and agents must not fetch them. Once saved as 16 kHz mono WAV files, they can be added to the same test.

| page | recording | what | licence |
| --- | --- | --- | --- |
| https://bigsoundbank.com/evacuation-alarm-1-s3411.html | Evacuation Alarm #1 | Concert hall evacuation siren | CC0 |
| https://bigsoundbank.com/evacuation-alarm-2-s3412.html | Evacuation alarm #2 | Concert hall evacuation siren | CC0 |
| https://bigsoundbank.com/fire-alarm-communities-3-s2249.html | Fire Alarm: Communities #3 | Fire alarm of a school or community building | CC0 |
| https://bigsoundbank.com/national-alert-signal-s3259.html | National Alert Signal | French national civil siren signal (3 cycles of 1 min 41 s) | CC0 |
| https://bigsoundbank.com/siren-french-gendarmerie-s0886.html | Gendarmerie, Outdoor Siren | French gendarmerie two-tone siren, recorded outside the vehicle | CC0 |
| https://bigsoundbank.com/ambulance-siren-1-s1463.html | Ambulance, 3 Ton Siren | French ambulance horn, recorded outdoors without engine noise | CC0 |
| https://bigsoundbank.com/ambulance-siren-2-s1464.html | Ambulance, 3 Ton Siren (second recording) | French ambulance horn, recorded outdoors without engine noise | CC0 |
| https://bigsoundbank.com/vehicle-siren-s2731.html | Vehicle Siren | French civil security truck siren | CC0 |

## Limits

- This is a smaller, different set than the 948 recordings behind the earlier 34% to 84% figures (commit `b2b3b4506`), which is not in the repository, so the percentages do not compare. Only 16 clips pass the three-beep check, so the three-beep rows rest on 16 recordings.
- The timer and microwave groups are picked by title and search terms. Many of the microwave clips are hums or door sounds around one or two beeps, and the timer clips are mostly a ring or a ding, so few beep three times in the alarm band.
- Alarms are looped to 24 s or more, and the join can break the beat once per loop; a clip shorter than about 8 s can lose its second round.
- The Freesound clips are MP3 previews, not the original files.

## Kitchen timers and the sound classifier (2026-12-08, master eb77bf2e8)

The figures above are for the beat detector. On Android a Critical smoke alert also comes from the sound classifier (YAMNet): one 0.975 s window scoring 0.6 or more as "Smoke detector, smoke alarm" or "Fire alarm". With higher sensitivity turned on for the smoke detector the floor is 0.4. This replay runs the bundled `yamnet.tflite` over the same mixed set, with windows every 7800 samples as `SoundWindows` cuts them.

| Android, floor 0.6 | tests | classifier | beat | either |
|---|---|---|---|---|
| real alarms alone | 58 | 29 | 13 | 30 |
| real alarms + background, equal loudness | 812 | 262 | 167 | 307 |
| real alarms 6 dB below background | 812 | 208 | 122 | 253 |
| non-alarm sounds alone | 295 | 9 | 0 | 9 |
| non-alarm sounds + background | 295 | 1 | 0 | 1 |

At floor 0.4 the classifier alerts on 38, 333 and 274 real alarm tests and falsely on 22 alone and 3 mixed (22 different clips). For the 15 three-beep alarms the beat detector hears 13 alone, 167 of 210 at equal loudness (80%) and 122 of 210 at 6 dB below (58%). The two phones' beat detectors agree on all 2272 tests, with no false alert on any of the 590 non-alarm ones.

The 2026-12-08 replay ran on Linux, which could only run the iPhone beat detector. A [later replay in the iOS Simulator](#the-iphones-sound-classifier) included Apple’s SoundAnalysis classifier.

### What raises the false Critical alerts at 0.6

Nine clips (10 tests): five kitchen timers, two microwaves, two other beepers.

| clip | what it is | main pitch | pattern |
|---|---|---|---|
| `134952` | oven alarm | 2.41 kHz | one 4 s tone |
| `149506` | kitchen timer, done | 3.59 kHz | one 2.3 s tone |
| `219246` | egg boiler alarm | 2.44 kHz | beeps of 0.44 s, 0.27 s apart |
| `489598` | ringing timer (also with background) | 3.16 kHz | 5 s of continuous ringing |
| `651011` | countdown timer | 2.72 kHz | beeps of 0.26 s, uneven gaps |
| `488697` | microwave ping | 3.69 kHz | one 0.47 s ping |
| `628793` | microwave | 2.06 kHz | three beeps of 0.53 s, 0.48 s apart, one round |
| `198612` | moped horn | 2.22 kHz | uneven blasts |
| `49166` | four beeps | 3.56 kHz | beeps of 1.04 s, 0.95 s apart |

The 29 real alarms the classifier hears alone span the same ground: pitch 1.5 to 4.7 kHz, sound present from 14% to 100% of the window, second harmonic from none to nearly as loud as the pitch, steady tones as well as beeps. With backgrounds the measured ranges are wider still.

### No safe veto

Tried: a rule that discards a classifier window from its own audio and the 4 s before it, using one or two of pitch, share of tonal frames, duty cycle, beep length, gap, number of beeps, energy in 2 to 4.5 kHz, below 1 kHz and above 4.5 kHz, pitch spread, second harmonic, energy at a third of the pitch, spectral flatness, level spread, tone prominence, and the classifier's own "Alarm", "Alarm clock", "Beep", smoke and fire scores. Every threshold was searched against all 499 real detections at 0.6 (645 at 0.4).

- No single measure that discards all 10 false tests keeps the real ones: the best one loses 190 of 499.
- Rules after which every real alarm test still alerts at some point discard at most 4 of 10 false tests, and each of the best ones makes at least one real alert come later, by 1 to 4.9 s.
- One kind of rule leaves every real alarm window in the set untouched and discards 3 of 10 (`134952`, `219246`, `628793`): pitch no higher than 2.47 kHz and practically nothing below 1 kHz (0.02% of the energy), or nothing at a third of the pitch (-63 dB). It is not used:
  - It is fitted to those three clips and asks for near-silence around the tone. With room noise added 40 dB below the clip, `134952` alerts again and so does part of `219246`; at 30 dB below, `219246` fires in 14 windows and none is discarded.
  - What it describes, a clean tone at 2 to 2.5 kHz in a quiet room, is also how a real alarm of that pitch would sound. The set has no such recording that scores 0.6 there to test it against.
  - It would have to be applied to the iPhone's classifier, which cannot be measured.

So the classifier's smoke alert stays as it is. A missed or late fire alarm costs far more than a false one.

The remaining gaps include recordings of real alarms pitched 1.5 to 2.5 kHz in quiet rooms and recordings of timers through a phone’s microphone. The [Q3d study](sound-alerts-q3d-recordings.md) tested additional recordings.

### Replaying the classifier

The [replay script](../scripts/sound-alerts/replay-yamnet.py) below is in the repository. With NumPy and `ai-edge-litert` installed, run it from the repository root using the [mixed folder](#how-to-re-run). A test alerts when any of its rows has `smoke` or `fire_alarm` at the floor or above.

```bash
assets=android/app/src/main/assets
python3 -I scripts/sound-alerts/replay-yamnet.py "$assets/yamnet.tflite" "$assets/yamnet_labels.txt" \
  "${WORK:?Set WORK to the replay folder}/mixed" "$WORK/yamnet.tsv"
```

```python
import os
import sys

import numpy
from ai_edge_litert.interpreter import Interpreter

WINDOW = 15600
HOP = 7800
WANTED = ["Smoke detector, smoke alarm", "Fire alarm", "Alarm", "Alarm clock", "Beep, bleep"]


def main(model, labels, mixed, out):
    with open(labels) as handle:
        names = handle.read().splitlines()
    columns = [names.index(name) for name in WANTED]
    interpreter = Interpreter(model_path=model, num_threads=1)
    interpreter.allocate_tensors()
    source = interpreter.get_input_details()[0]["index"]
    target = interpreter.get_output_details()[0]["index"]
    with open(out, "w") as handle:
        handle.write("name\tstart\tsmoke\tfire_alarm\talarm\talarm_clock\tbeep\n")
        for file in sorted(os.listdir(mixed)):
            if not file.endswith(".pcm"):
                continue
            sound = numpy.fromfile(os.path.join(mixed, file), dtype="<i2").astype(numpy.float32) / 32768
            for start in range(0, len(sound) - WINDOW + 1, HOP):
                interpreter.set_tensor(source, sound[start:start + WINDOW])
                interpreter.invoke()
                scores = interpreter.get_tensor(target).reshape(-1)
                values = "\t".join("%.9g" % scores[column] for column in columns)
                handle.write("%s\t%.4f\t%s\n" % (file[:-4], start / 16000, values))


main(*sys.argv[1:5])
```
