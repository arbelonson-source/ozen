# Swift caption pipeline soak test

Run this on Linux from the repository root:

```sh
swift run -c release --package-path scripts/caption-soak CaptionSoak --minutes 120 --every 10
```

The harness drives the shared caption pipeline with simulated audio and
transcription engines. It cycles through cloud, home computer and on-phone
captions, drops and restores connections, and exercises restarts and
conversation saves. The default engine cycle is 180 seconds and a new
conversation starts every 30 minutes.

The output records process memory, heap usage, threads, open files, active
streams and caption history. Compare samples after startup and check the final
sample after the pipeline stops and clears its transcript.

## Two-hour Linux run

On 2026-12-12, builder-48gb ran the harness against Ozen commit
`454c3b671`. It exercised 13 drops of each engine type and 23 switches
back to a preferred engine.

| Sample | Process memory (MB) | Heap (MB) | Threads | Open files | Active streams |
|---|---:|---:|---:|---:|---:|
| 10 minutes | 45 | 7.1 | 14 | 8 | 1 |
| 60 minutes | 53 | 8.3 | 15 | 8 | 1 |
| 120 minutes | 61 | 8.5 | 14 | 8 | 0 |
| After stop and clear | 61 | 6.4 | 5 | 8 | 0 |

The run saved 1,584 caption lines across four conversations. From the first
in-session sample to the last, process memory rose by 16 MB and measured
heap rose by 1.4 MB while 1,455 more lines were held. The heap fell below
the first in-session sample after clearing the transcript. Process memory
stayed at 61 MB after cleanup, so this run did not establish a long-term
memory plateau. Thread and open-file counts returned to their warmed-up
levels or below.

## Repeated start and stop

Use the short cleanup check to start and stop the same pipeline twice:

```sh
swift run -c release --package-path scripts/caption-soak CaptionSoak --cleanup
```

On builder-48gb, each session had one active stream and eight open files.
After each stop, the stream count returned to zero and the process still had
eight open files. The check fails if a stop leaves a stream open or the second
stop leaves more open files than the first.

## Retained and cleared transcripts

Two four-minute runs on builder-48gb used 45-second engine phases and
one-minute conversation breaks. Run with `--minutes 4 --every 1 --phase 45
--conversation 1`. Add `--clear-between-conversations` to clear the displayed
transcript after each conversation is saved.

| Mode at four minutes | Lines held | Process memory (MB) | Heap (MB) | Live streams |
|---|---:|---:|---:|---:|
| Retain transcript | 55 | 43 | 7.7 | 1 |
| Clear at conversation breaks | 11 | 43 | 7.6 | 1 |

After final cleanup, both runs measured 43 MB process memory, 5.9 MB heap,
and zero live streams. Clearing reduced the number of lines held. Memory
readings were nearly identical at this sample size. The comparison leaves
the source of the longer run's process memory growth unresolved.

## Engine switching and a fixed engine

On the same Linux builder, two four-minute runs used
`--minutes 4 --every 1 --phase 45 --conversation 1 --clear-between-conversations`.
Add `--fixed-engine` to keep the simulated phone engine running throughout.

| Mode at four minutes | Process memory (MB) | Heap (MB) | Threads | Streams opened | Live streams |
|---|---:|---:|---:|---:|---:|
| Switching scenario | 42 | 7.7 | 15 | 14 | 1 |
| Fixed phone engine | 40 | 6.5 | 9 | 1 | 1 |

After stopping and clearing, both runs had eight open files and zero live
streams. Heap was 6.0 MB for the switching scenario and 5.8 MB for the fixed
engine. The switching scenario also includes interruptions and restarts, so
these runs measure the combined workload. Four minutes cannot establish
long-term memory behavior.

## Caption and engine counters

The CSV includes `generatedFinals`, the number of final caption updates the
simulated engines sent into their streams, and `engineChanges`, the number
of times a newly opened stream used a different engine type. Reopening a stream
with the same engine type leaves the second counter unchanged. `linesHeld`
counts the displayed transcript, including live previews and lines cut off
during recovery.

In two-minute runs with transcript clearing enabled, both modes generated
18 final updates. The switching run recorded five engine changes and held
17 lines at two minutes. The fixed-engine run recorded zero changes and held
12 lines. Both ended cleanup with zero lines held and both counters intact.

## Memory after an idle period

Add `--idle-after-stop 30` to sample immediately after clearing and again
after 30 seconds of idle time. A two-minute switching run with transcript
clearing on builder-48gb produced these samples:

| Sample | Process memory (MB) | Heap (MB) | Threads | Open files | Live streams |
|---|---:|---:|---:|---:|---:|
| After stop and clear | 42 | 6.2 | 9 | 8 | 0 |
| After 30 seconds idle | 41 | 5.8 | 5 | 8 | 0 |

This measures short-term cleanup in the simulator harness. It does not
establish whether process memory levels off during a longer caption session.
