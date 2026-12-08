# Measuring the smoke alarm beat detector

The three-beep detector (`SmokeAlarmPattern`, Kotlin in `android/core` and Swift in `Sources/OzenKit`) is checked against real, freely licensed recordings mixed with real backgrounds. No audio is stored in git: a script downloads a fixed, checksummed list, and the same mixed clips are streamed through both phones' code.

## What is measured

- Alarms: 58 recordings titled or tagged as a smoke alarm, smoke detector or fire alarm (13 from FSD50K, 45 from Freesound). 15 of them are marked "three-beep" by a rough check in `mix-alarm-set.py` (at least two rounds of exactly three beeps of 0.3 to 0.8 s in the 2 to 4.5 kHz band). The rest are continuous tones, sirens, bells, single chirps, panel beeps and other patterns. Each alarm is looped to 24 to 30 s, so a recording shorter than about 8 s has a join in the middle of its beat.
- Backgrounds: 14 recordings (5 speech, 5 music, 4 kitchen noise: dishes, frying, a running tap, a fan, a crowd). The set has no television recordings, so speech and music stand in for it.
- Each alarm is tested alone, mixed with every background at equal loudness (same RMS over the whole clip), and mixed with the alarm 6 dB below the background.
- Non-alarm sounds (295 clips, 3 s or longer): kitchen timers (62: egg timers, oven and toaster timers, air fryer and watch alarms), microwaves (101: beeps at the end, button beeps and running sounds), other beepers (42: alarm clocks, buzzers, phone beeps), appliances, phones and doorbells, sirens and horns, vehicle sounds, speech and music. Each is tested alone and mixed at equal loudness with one background.
- A clip counts as alerted when `SmokeAlarmPattern.add` answers true at any point while the clip is streamed in 1600-sample chunks (0.1 s) of 16 kHz mono audio. A new detector is made for each clip.
- No recording of a carbon monoxide alarm (four beeps) with a CC0 or CC-BY licence was found: FSD50K has none and a Freesound search for carbon monoxide, CO alarm and CO detector finds none either.

## Sources and licences

- FSD50K (Zenodo record 4060432) redistributes Freesound clips with one licence each. Only CC0 and CC-BY 3.0 clips are used (no NC, ND or sampling licences).
- Freesound, for the extra alarms, timers and microwaves: the public search page gave the candidates (CC0 and Attribution filters only) and the clip is the site's public high-quality preview (an MP3, not the uploader's original file). Each clip's page was checked for its licence version where it is CC-BY. The preview URL is in the list, and a changed preview fails the checksum.
- The list is `scripts/sound-alerts/alarm-set.tsv` (file, split, label, licence, uploader, title, SHA-256, size, url). Rows with split `freesound` have a url; `build-alarm-list.py` keeps them when it rewrites the FSD50K rows. `fetch-alarm-set.sh` also writes `manifest.tsv` next to the clips with the licence and attribution line of every clip. Credit goes to each clip's uploader; the Freesound page of clip `N` is `https://freesound.org/s/N/`.

The download is about 400 MB: it reads only the wanted FSD50K clips out of the Zenodo archives with range requests, fetches the Freesound previews one by one, and checks every SHA-256. On the builder laptops the clips live in `/srv/nas/Agents/night-shift/ozen/alarm-set/`.

## How to re-run

```
scripts/sound-alerts/fetch-alarm-set.sh [folder]
python3 -I scripts/sound-alerts/mix-alarm-set.py <folder>/clips scripts/sound-alerts/alarm-set.tsv <mixed>
scripts/sound-alerts/replay-alarm-set.sh android <mixed> android.tsv
scripts/sound-alerts/replay-alarm-set.sh iphone <mixed> iphone.tsv
python3 -I scripts/sound-alerts/report-alarm-set.py <mixed>/index.tsv android=android.tsv iphone=iphone.tsv
```

- `mix-alarm-set.py` needs numpy and ffmpeg; the builder laptops have them in `/home/shrek/ozen-tools/venv`. The mixed set is about 1.6 GB of 16-bit PCM (2272 clips), so keep it on a local disk. Result and mixed-set paths may be relative: the replay script turns them into absolute paths before it changes folder.
- The Android run is the Gradle task `:core:replaySmokeAlarm` (`SmokeAlarmReplay.kt` in the test sources). The iPhone run is the small package in `scripts/sound-alerts/replay-swift`, which is not part of the main package, so it builds on Linux once `SmokeAlarmPattern.swift` is on the branch. Run both through `remote.sh` on a builder laptop.
- `build-alarm-list.py` rebuilds `alarm-set.tsv` from the Zenodo metadata (deterministic: clips are picked by a hash of the file name). Rerun it only to change the selection.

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

## Limits

- This is a smaller, different set than the 948 recordings behind the earlier 34% to 84% figures (commit `b2b3b4506`), which is not in the repository, so the percentages do not compare. Only 15 clips pass the three-beep check, so the three-beep rows rest on 15 recordings.
- The timer and microwave groups are picked by title and search terms. Many of the microwave clips are hums or door sounds around one or two beeps, and the timer clips are mostly a ring or a ding, so few beep three times in the alarm band.
- Alarms are looped to 24 s or more, and the join can break the beat once per loop; a clip shorter than about 8 s can lose its second round.
- The Freesound clips are MP3 previews, not the original files.
