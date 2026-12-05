# Measuring the smoke alarm beat detector

The three-beep detector (`SmokeAlarmPattern`, Kotlin in `android/core` and Swift in `Sources/OzenKit`) is checked against real, freely licensed recordings mixed with real backgrounds. No audio is stored in git: a script downloads a fixed, checksummed list, and the same mixed clips are streamed through both phones' code.

## What is measured

- Alarms: 13 recordings titled or tagged as a smoke alarm, smoke detector or fire alarm. 3 of them are marked "three-beep" by a rough check in `mix-alarm-set.py` (at least two rounds of exactly three beeps of 0.3 to 0.8 s in the 2 to 4.5 kHz band). Each alarm is looped to 24 to 30 s.
- Backgrounds: 14 recordings (5 speech, 5 music, 4 kitchen noise: dishes, frying, a running tap, a fan, a crowd). The set has no television recordings, so speech and music stand in for it.
- Each alarm is tested alone, mixed with every background at equal loudness (same RMS over the whole clip), and mixed with the alarm 6 dB below the background.
- Non-alarm sounds (166 clips, 3 s or longer): kitchen-timer named sounds (egg timers, oven alarm, microwave bell, camera timers and ticks), other beepers (alarm clocks, buzzers, car horns, phone beeps), microwaves, appliances, phones and doorbells, sirens and horns, vehicle sounds, speech and music. Each is tested alone and mixed at equal loudness with one background.
- A clip counts as alerted when `SmokeAlarmPattern.add` answers true at any point while the clip is streamed in 1600-sample chunks (0.1 s) of 16 kHz mono audio. A new detector is made for each clip.

## Sources and licences

All clips come from FSD50K (Zenodo record 4060432), which redistributes Freesound clips with one licence each. Only CC0 and CC-BY 3.0 clips are used (no NC, ND or sampling licences). The list is `scripts/sound-alerts/alarm-set.tsv` (file, split, label, licence, uploader, title, SHA-256, size). `fetch-alarm-set.sh` also writes `manifest.tsv` next to the clips with the licence and attribution line of every clip. Credit goes to each clip's uploader; the Freesound page of clip `N.wav` is `https://freesound.org/s/N/`.

The download is about 210 MB and takes a few minutes: it reads only the wanted clips out of the Zenodo archives with range requests and checks every SHA-256. On the builder laptops the clips live in `/srv/nas/Agents/night-shift/ozen/alarm-set/`.

## How to re-run

```
scripts/sound-alerts/fetch-alarm-set.sh [folder]
python3 -I scripts/sound-alerts/mix-alarm-set.py <folder>/clips scripts/sound-alerts/alarm-set.tsv <mixed>
scripts/sound-alerts/replay-alarm-set.sh android <mixed> android.tsv
scripts/sound-alerts/replay-alarm-set.sh iphone <mixed> iphone.tsv
python3 -I scripts/sound-alerts/report-alarm-set.py <mixed>/index.tsv android=android.tsv iphone=iphone.tsv
```

- `mix-alarm-set.py` needs numpy and ffmpeg; the builder laptops have them in `/home/shrek/ozen-tools/venv`. The mixed set is about 400 MB of 16-bit PCM, so keep it on a local disk.
- The Android run is the Gradle task `:core:replaySmokeAlarm` (`SmokeAlarmReplay.kt` in the test sources). The iPhone run is the small package in `scripts/sound-alerts/replay-swift`, which is not part of the main package, so it builds on Linux once `SmokeAlarmPattern.swift` is on the branch. Run both through `remote.sh` on a builder laptop.
- `build-alarm-list.py` rebuilds `alarm-set.tsv` from the Zenodo metadata (deterministic: clips are picked by a hash of the file name). Rerun it only to change the selection.

## Result (2026-12-05, master 639c29b19 for Android, `origin/iphone-smoke-alarm-beat` 452e418db for iPhone)

| real alarms alerted | Android | iPhone |
|---|---|---|
| all 13 alarms, alone | 2 of 13 | 2 of 13 |
| all alarms + background, equal loudness | 26 of 182 (14%) | 26 of 182 (14%) |
| all alarms, 6 dB below background | 20 of 182 (11%) | 20 of 182 (11%) |
| three-beep alarms, alone | 2 of 3 | 2 of 3 |
| three-beep alarms + background, equal loudness | 26 of 42 (62%) | 26 of 42 (62%) |
| three-beep alarms, 6 dB below background | 20 of 42 (48%) | 20 of 42 (48%) |

| non-alarm group | clips | Android false alerts | iPhone false alerts |
|---|---|---|---|
| kitchen-timer named sounds | 54 | 0 | 0 |
| other beepers | 62 | 0 | 0 |
| microwaves | 36 | 0 | 0 |
| appliances | 38 | 0 | 0 |
| phones and doorbells | 22 | 0 | 0 |
| sirens and horns | 20 | 0 | 0 |
| vehicle sounds | 30 | 0 | 0 |
| speech | 34 | 0 | 0 |
| music | 36 | 0 | 0 |
| all | 332 | 0 | 0 |

The two phones agree on all 709 clips. No non-alarm clip, alone or mixed, raised a smoke alarm alert.

Per alarm clip (Android, of 29 tests each: 1 alone, 14 backgrounds at equal loudness, 14 at 6 dB below): `182401` Fire Alarm 20, `369847` smoke detector in a neighbouring room 28, everything else 0. `345497` smoke_alarm.wav passes the three-beep check but is never heard, so its beat is probably not the standard timing.

## Limits

- This is a smaller, different set than the 948 recordings behind the earlier 34% to 84% figures (commit `b2b3b4506`), which is not in the repository, so the percentages do not compare. Only 3 clips pass the three-beep check, so the three-beep rows rest on 3 recordings. More alarms with a verified three-beep timing would make them much firmer.
- The kitchen-timer group is picked by title and tags. Some of those clips are ticks, camera timers or voices, and only a few are a timer beeping to its end, so it is a weak test of the kitchen-timer question: a clear pass needs more recordings of timers that beep three times.
- Alarms are looped to 24 s or more, and the join can break the beat once per loop.
