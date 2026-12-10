# Android: CPU the speech engine uses, 0.4.0 against master

Battery use was checked after the changes to how much of the model's window a line reads. 0.4.0 (commit `7e4715d84`) was compared with master (commit `dd0fa219d`, 2026-12-10). **Master used no more CPU than 0.4.0 beyond the spread between runs, for any of the four models measured.** No change to the app comes out of this.

The numbers come from an x86_64 emulator, so they are **only good for comparing the two versions**. They say nothing about hours of battery on a phone.

## What was measured

- The app's speech engine with its default settings and voice check, fed audio in real time by `CpuCostDeviceTest`. CPU time is the app process's user and system time from `/proc/self/stat`.
- **Speech**: 3 minutes of the Hebrew FLEURS clips, one after another with a second of faint noise between them, with live previews, as with the app in front.
- **Screen away**: the same audio with the app not in front, so only finished lines are written.
- **Silence**: 2 minutes of faint noise. The model never runs.
- Emulator `ozen-test` with 4 cores (the engine uses 4 threads) on builder-48gb, which was shared with other work.
- Not included: the screen, the microphone, the foreground service.
- Not measured: the ivrit.ai model.

## Results

CPU-seconds per minute of audio fed: all the CPU the app used from the first piece of audio until the last line was written, divided by the length of the audio (3 minutes, or 2 for silence). This is `cpuSecondsPerAudioMinute` in the test's output. It is not per minute of clock time: where the emulator fell behind it went on working after the audio ended, so a number can be above 240, which is all 4 cores can do in one minute. The ratio is master divided by 0.4.0.

| model | audio | 0.4.0 | master | ratio |
|---|---|---|---|---|
| Base | speech | 156 (143–160) | 115 (109–141) | 0.74 |
| Base | screen away | 44 (36–48) | 55 (32–65) | 1.25 |
| Base | silence | 1.5 (1.0–1.6) | 1.0 (0.9–1.2) | 0.67 |
| Small | speech | 240 (231–280) | 218 (210–240) | 0.91 |
| Small | screen away | 151 (126–179) | 114 (105–137) | 0.76 |
| Small | silence | 1.0 (0.9–1.5) | 1.1 (1.0–1.3) | 1.1 |
| Ozen Hebrew | speech | 680 (584, 776) | 612 (543, 680) | 0.90 |
| Ozen Hebrew | screen away | 593 (524, 662) | 470 (467, 473) | 0.79 |
| Ozen Hebrew | silence | 0.9 (0.8, 1.0) | 0.9 (0.9, 0.9) | 1.0 |
| Turbo | speech | 652 (616, 687) | 601 (488, 715) | 0.92 |
| Turbo | screen away | 652 (628, 676) | 545 (488, 602) | 0.84 |
| Turbo | silence | 1.0 (1.0, 1.0) | 1.2 (0.9, 1.5) | 1.2 |

Base and Small: three runs of each version, taking turns in one emulator session; the middle value, with the lowest and highest. Ozen Hebrew and Turbo: two runs of each version, in separate sessions; the average, with both values.

The spread is wide, up to twice from the lowest run to the highest, so a difference of a few tens of percent would not show. Base with the screen away reads 1.25, but the two ranges overlap (36–48 against 32–65). A ratio under 1 is not evidence that master is cheaper either.

Silence costs about 1 CPU-second per minute with every model in both versions, about 2% of one core.

## What the code says

- **Base, Small, Ozen Hebrew**: live passes and finished lines read the same amount of the window as in 0.4.0 (the line plus 1 s, and the line plus 5 s).
- **Turbo and ivrit.ai**: a finished line now reads at least 15 s. This costs more for lines under 10 s: 8.3 s became 15 s for a 3 s line. Over the 36 clips, one line each, the finished lines read 15.0 s on average against 12.3 s, 22% more. Live previews did not change, and a phone fast and cool enough to read the full 30 s window does so in both versions.

The Turbo difference is too small to see in the table. It is kept on purpose: without the minimum Turbo got 1.9 points more words wrong on short lines ([second run](android-wer-fleurs-languages.md#second-run-after-the-patch)).

## Two ways of measuring that did not work

- On the emulator's usual 2 cores, speech kept both cores busy for every model, so the figure only showed that they were busy.
- Comparing separate sessions on a shared laptop moved with its load. Base with the screen away read 35 and 38 for 0.4.0 and 76 and 111 for master; in the runs taking turns it read 44 and 55. This is why Base and Small were measured again that way.

Raw numbers and the driver scripts are in `/srv/nas/Agents/night-shift/ozen/battery/run1/`. The raw files were written by an earlier form of the test; there the figure is `cpuWithFlushSeconds` divided by the minutes of audio (`recompute_per_audio_minute.py`).
