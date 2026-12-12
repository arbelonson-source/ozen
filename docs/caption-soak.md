# Swift caption pipeline soak test

Run this on Linux from the repository root:

```sh
swift run -c release --package-path scripts/caption-soak CaptionSoak --minutes 120 --every 10
```

Add `--help` to list the run options and short checks without starting captions.

The numeric options `--minutes`, `--every`, `--phase`, and `--conversation`
take positive integers. `--idle-after-stop` also accepts zero. A missing or
invalid numeric value stops the run with an error before captions start. Options that exceed the
clock interval range also report an error before captions start. Unknown or
misspelled options report an error instead of starting the default run.
The harness always samples at the requested end. A five-minute run with
`--every 2` samples at minutes two, four and five after the initial baseline.
If the sampling interval exceeds the run length, only the baseline and
end-of-run samples are taken before cleanup.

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
during recovery. `linesSaved` counts segments in persisted conversations after
the history writer finishes its pending writes. A saved line can still be
visible, so adding the two counts can count that line twice.

Clearing the screen can lower `linesHeld` without losing a saved caption.
An engine handoff can also rewrite a line from replayed audio, so comparing
counts alone cannot establish whether words were lost. For a scripted handoff,
compare the expected caption text with the displayed or saved conversation.

In two-minute runs with transcript clearing enabled, both modes generated
18 final updates. The switching run recorded five engine changes and held
17 lines at two minutes. The fixed-engine run recorded zero changes and held
12 lines. Both ended cleanup with zero lines held and both counters intact.

A two-minute run on builder-24gb recorded nine generated finals, twelve
displayed lines and nine saved lines after the first engine change. After
three changes and final cleanup, it had generated sixteen final updates,
held zero lines and saved twenty-nine lines across two conversations.
The shutdown check passed with zero open streams.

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

## Fifteen-minute engine comparison

Both runs used `--minutes 15 --every 3 --phase 45 --conversation 1
--clear-between-conversations --idle-after-stop 30`. The second run added
`--fixed-engine`. The initial sample is taken before either driver starts
audio. Both runs started at 30 MB process memory, 2.0 MB heap, and zero live
streams and final caption updates.

| Minute | Switching RSS (MB) | Fixed RSS (MB) | Switching heap (MB) | Fixed heap (MB) |
|---:|---:|---:|---:|---:|
| 0 | 30 | 30 | 2.0 | 2.0 |
| 3 | 43 | 41 | 7.2 | 6.6 |
| 6 | 45 | 41 | 6.4 | 6.6 |
| 9 | 47 | 41 | 7.5 | 6.7 |
| 12 | 50 | 41 | 6.9 | 6.8 |
| 15 | 50 | 41 | 6.6 | 6.8 |

The switching run emitted 126 final caption updates and changed engine type
31 times. The fixed run emitted 128 final updates with zero engine changes.
Both had one active stream at every in-session sample. After stopping and
clearing, both had zero streams and eight open files. After 30 seconds idle,
both had five threads and 5.8 MB heap. Process memory stayed at 50 MB for
the switching scenario and 41 MB for the fixed engine. This comparison
includes the effects of interruptions and restarts and does not identify the
source of the process memory difference.

## Linux resident memory breakdown

Each sample reads total RSS, anonymous RSS, file-backed RSS and shared-memory
RSS from the same `/proc/self/status` read. The CSV columns are `rssMB`,
`rssAnonMB`, `rssFileMB` and `rssSharedMB`. Empty cells mean the corresponding
field was unavailable. Values are rounded independently to a tenth of a MB.

After stop and clear in a one-minute switching run, total RSS was 41.1 MB,
made up of 11.7 MB anonymous, 29.4 MB file-backed and 0.0 MB shared-memory
RSS. After five seconds idle the same components were 11.6, 29.4 and 0.0 MB,
for 41.0 MB total. Both samples had zero active streams.

## Peak concurrent streams

`peakStreams` records the largest number of streams open at once since the
start of the run. The harness updates it at every stream opening, so the
value can include overlaps between periodic samples.

In a one-minute run with 15-second engine phases, the peak was one and the
live count was zero both after clearing and after five seconds idle. The
total number of streams opened increased from eight to nine between those
samples. The extra stream closed before the idle sample. These counts do
not explain what caused it to open during cleanup.

## Resident memory in the fifteen-minute comparison

A repeat on builder-48gb with the same caption clearing and engine
schedules reported this memory breakdown:

| Mode and sample | Total RSS (MB) | Anonymous (MB) | File-backed (MB) | Shared (MB) |
|---|---:|---:|---:|---:|
| Switching, before audio | 30.1 | 4.7 | 25.4 | 0.0 |
| Fixed, before audio | 30.0 | 4.7 | 25.3 | 0.0 |
| Switching, 15 minutes | 46.1 | 16.8 | 29.3 | 0.0 |
| Fixed, 15 minutes | 41.2 | 12.2 | 29.0 | 0.0 |
| Switching, 30 seconds idle | 46.2 | 16.9 | 29.3 | 0.0 |
| Fixed, 30 seconds idle | 41.1 | 12.1 | 29.0 | 0.0 |

After idle, the gap was 5.1 MB, of which 4.8 MB was anonymous memory.
Both runs measured 5.8 MB heap, zero active streams, five threads and
eight open files after idle. Peak active streams was one in both runs.
The Linux breakdown locates the gap in anonymous pages. These samples
do not identify which allocations account for it.

## Stopping the phase scheduler

In the one-minute switching fixture, the harness previously opened an extra
stream while waiting for its cancelled driver to finish, before calling the
pipeline's stop method. The total went from eight to nine during that wait
and stayed at nine through cleanup. A cancelled phase sleep now ends the
driver without running the following scripted action. An autosave waiting
when the run ends also exits before writing.

On the same fixture after the change, the total stayed at eight before
cancellation, after waiting for the tasks, after stopping, and after five
seconds idle. Both cleanup samples showed zero live streams.

## Final conversation save

Run `--check-final-save` separately from `--cleanup`. It cancels the autosaver
before its scheduled write, then stops captions and saves the conversation.
On builder-48gb, cancellation left the save request count at zero. The
final save made one request, stored one ended conversation with the
expected ID, and saved both remaining caption lines.

Add `--check-shutdown` to fail the run if the cumulative stream-open count
changes between cancellation and the final sample, or if any stream remains
live at the final sample. The check rejected the old opening sequence
`8, 9, 9, 9` and accepted `8, 8, 8, 8` with zero live streams. A new rapid
switching run ended with the latter sequence and zero live streams.

## Free allocator memory

On glibc, `freeArenaMB` reports free allocator blocks from the same snapshot
as `heapMB`. It is an allocator measurement, so it cannot be added to
process RSS. Both columns are blank when the snapshot is unavailable.

In matched one-minute runs, the switching scenario measured 6.2 MB live
heap and 4.0 MB free arena memory at the end. The fixed-engine run measured
6.4 and 3.4 MB. After clearing and five seconds idle, both had 5.8 MB live
heap. Free arena memory was 4.4 MB for the switching run and 4.1 MB for the
fixed run, with zero live streams in both.

## Allocator state in the fifteen-minute comparison

A repeat of the matched fifteen-minute runs, with strict shutdown enabled,
reported these values after 30 seconds idle:

| Mode | Process memory (MB) | Anonymous (MB) | File-backed (MB) | Heap (MB) | Free arena (MB) |
|---|---:|---:|---:|---:|---:|
| Switching | 48.6 | 19.2 | 29.3 | 5.8 | 11.7 |
| Fixed phone engine | 41.1 | 12.1 | 29.0 | 5.8 | 4.6 |

Both had zero live streams and eight open files. The free-arena reading was
7.1 MB higher after the switching run, similar in size to the 7.1 MB anonymous
memory gap. This is consistent with the allocator retaining more free blocks.
The two measurements do not identify which free blocks remained resident.
