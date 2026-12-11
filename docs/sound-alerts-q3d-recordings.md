# More alarm and household-beep recordings (Q3d)

Collected 2026-12-09 to test a kitchen-timer veto on the smoke alert more honestly (see "No safe veto" in `sound-alerts-measurement.md`). No audio is in git. `scripts/sound-alerts/q3d-sources.jsonl` lists every clip (file, sha256, source_url, mirror_url, author, licence, kind, notes); the clips are on the builders' shared drive at `/srv/nas/Agents/night-shift/ozen/test-sounds/q3d/`. None of them is in the earlier 58 + 295 set.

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

Run, from `scripts/sound-alerts/`: `python3 prepare-q3d.py <q3d folder> <pcm folder>`, `python3 replay-yamnet.py ...`, `bash replay-alarm-set.sh android <pcm folder> beat.tsv`, `python3 report-q3d.py yamnet.tsv beat.tsv <q3d folder>/manifest.jsonl` (it fails and names any clip of the manifest missing from either result, so the totals always cover every clip) (on a builder through `remote.sh`; `replay-yamnet.py` needs `numpy` and `ai-edge-litert`).
