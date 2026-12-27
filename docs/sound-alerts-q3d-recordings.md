# More alarm and household-beep recordings (Q3d)

Collected on 2026-12-09 to check whether filtering out kitchen timers would also suppress smoke alarms. See [No safe veto](sound-alerts-measurement.md#no-safe-veto). The [clip manifest](../scripts/sound-alerts/q3d-sources.jsonl) lists files, checksums, sources, authors, licences and notes. The audio is outside Git on the builders’ shared drive at `/srv/nas/Agents/night-shift/ozen/test-sounds/q3d/`. None of these clips was in the earlier set of 58 alarms and 295 other sounds.

## What was found

| group | clips | licences |
|---|---|---|
| alarms: fire, shop, building and security alarms, fire bells | 12 | 7 CC0, 3 CC-BY 3.0, 1 CC0 (Commons), 1 Public domain (Commons smoke alarm) |
| alarms: synthetic smoke/fire effects (not room recordings) | 2 | CC0, CC-BY 3.0 |
| household: alarm clocks | 16 | CC0, CC-BY 3.0 |
| household: microwave beeps and running (FSD50K) | 11 | CC0, CC-BY 3.0 |
| household: microwave recorded on phones in real homes (RealDESED, 15-35 s) | 15 | 12 CC0, 3 CC-BY 4.0 |
| household: appliance beeps, door chimes, buzzers, one synthetic tone | 10 | CC0, CC-BY 3.0, CC-BY 4.0 |

Sources: FSD50K (Zenodo 4060432), RealDESED (Zenodo 20056072) and Wikimedia Commons (API). Freesound's search pages are disallowed by its robots.txt and BigSoundBank's audio files are disallowed by its robots.txt, so neither was used. NC, BY-SA, ND and sampling licences were skipped.

Gaps: only one new real smoke alarm (Commons, marked Public domain, not CC0 or CC-BY), no carbon monoxide alarm, no washing machine or dishwasher end beep (those clips are cycle noise), and 14 alarms instead of the 30 asked for.

## Result on Android's detector (each clip alone, 16 kHz, clips under 3 s looped to 3 s)

The classifier is `yamnet.tflite` with the replay in `scripts/sound-alerts/replay-yamnet.py` (smoke or fire alarm score at the floor or above in any 0.975 s window, hop 0.49 s). The beat detector is `SmokeAlarmPattern` through `:core:replaySmokeAlarm`.

| floor | alarms Critical | household Critical |
|---|---|---|
| 0.6 | 2 of 14 | 1 of 52 |
| 0.4 | 3 of 14 | 3 of 52 |

The beat detector alerted on none of the 66 clips. At 0.6 the alarms that alert are the Commons smoke alarm (0.996) and a close-miked alarm bell (0.80); the household clip is a mechanical alarm clock (`fsd50k_329895`, 0.67). At 0.4 a door chime (0.50) and a phone recording of a microwave (`realdesed_004928`, 0.50) join. Most of these alarms are not smoke detectors, so a low alert rate on them says little about smoke alarms. Per-clip scores: `results/report.txt` next to the clips.

To repeat the replay, use a builder through `remote.sh` with ffmpeg, the Android build tools and the [Python dependencies](../scripts/sound-alerts/requirements-guard.txt). Start at the repository root. Set `Q3D` to the folder containing the original `alarms/` and `household/` recordings and `WORK` to an empty output folder.

```bash
tools=scripts/sound-alerts
assets=android/app/src/main/assets
python3 -I "$tools/prepare-q3d.py" "${Q3D:?Set Q3D to the recording folder}" "${WORK:?Set WORK to an empty folder}/pcm"
python3 -I "$tools/replay-yamnet.py" "$assets/yamnet.tflite" "$assets/yamnet_labels.txt" "$WORK/pcm" "$WORK/yamnet.tsv"
bash "$tools/replay-alarm-set.sh" android "$WORK/pcm" "$WORK/beat.tsv"
python3 -I "$tools/report-q3d.py" "$WORK/yamnet.tsv" "$WORK/beat.tsv" "$tools/q3d-sources.jsonl"
```

The report names any clip missing from either result or absent from the manifest and exits with an error.
