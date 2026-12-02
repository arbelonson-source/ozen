# Splitting a line when a second person starts talking (iPhone design, for the Android port)

Problem: one line (one engine utterance) can hold two people ("how are you / fine thanks" with no pause, or B cutting A off). The voice analysis gave every 1.5 s window to the open line and the last window overwrote the line's speaker, so the whole line showed the last person.

## Rules (CaptionPipeline.hear / trySplit, CaptionStabilizer.split)
- A line's speaker is the voice heard in most windows (strictly more than the current speaker), never just the last window. The first window sets it (as before).
- Per open line keep: window counts per cluster, `boundaryWords` (words on the line when the previous window ended), a suspect run (`suspectStart` = boundaryWords before the first suspect window, `suspectCluster`, `suspectWindows`).
- A window is suspect when its cluster differs from the line's speaker, or the clusterer called it doubtful (new `EmbeddingClusterer.lastWindowDoubtful`: matched no voice well but not clearly new, so it was counted with the nearest voice). A non-doubtful window of the line's own speaker ends the run.
- Confirmed (no flapping): the other cluster in 2 windows in a row (`windowsToConfirmSpeakerChange = 2`), or the clusterer opened a new cluster on this window (it already needed two agreeing windows).
- On confirm, split at `suspectStart` words. Words said before stay on the line (finished, first person); the rest moves to a new open line with the new cluster. If `suspectStart == 0`, nothing was said before: no split, the whole line is relabelled.
- If the engine has not yet written more than `suspectStart` words, wait: retry at each next window (state stays confirmed until a window of the line's own voice).
- Stabilizer `split(id:afterWords:newID:)`: only the newest line, still open; cuts at the Nth whitespace word; kept part finished and final, new line open, same confidence. No words on one side = no split (the majority rule then decides).
- Engine keeps sending the whole sentence under the old id: remember a route `engineID -> (newLineID, spoken words)`; each later token drops the spoken words with the existing tolerant matcher (`words(of:after:)`, the one the screen-clear uses) and goes to the new line; its final finishes the new line and removes the route. A second split on the new line extends the same route (spoken = old spoken + new kept words). Routes are cleared when the session ends.
- Word choice: engines give no word timings, so the split is at the word count when the previous window ended. Engine lag can push a word or two of A to B's line; accepted.
- Embeddings kept for naming (`utteranceEmbeddings`) are only the line's own speaker's windows, so naming a line uses its voice.

## Not split
- Cloud engine (`.cloud`): it already finishes a sentence as one line per speaker (startsNewSpeakerTurn); splitting live text would duplicate those lines. The phone's windows never carry a cloud label (cloud tokens have no cluster), so nothing is overridden there.
- A line the user moved to another person (corrected); a line with cleared words (screen clear mid-sentence); a line that is not the newest.

## Edge cases / thresholds
- Window 1.5 s, speech fraction >= 0.4 (unchanged). Detection delay: 1.5 s (new voice) to 3 s (two windows of a known voice).
- Overlapping windows (1.5 s every 0.75 s) would halve that delay but double embedding work; not shipped, needs measuring on a device (per-window cost on the oldest supported phone, battery) first.
- Tests: tests/ "CaptionPipelineSpeakerSplitTests" (answer without pause, cut off mid-sentence needing two windows, stray window changes nothing). The Android test should use the same sequences.
