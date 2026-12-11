# iPhone: does one caption pass carry anything into the next?

No. On Android the speech library read leftovers of an earlier, longer pass, which made captions much worse. The iPhone uses a different library (WhisperKit 1.1.1), and on the same audio its results do not depend on what the model decoded before. No app code was changed.

## How it was checked

The five clips in [the worst-clips table](iphone-wer-fleurs.md#worst-clips-against-plain-whispercpp), Ozen Turbo Hebrew (`ozen-turbo-hebrew-a3-8bit`), in the iOS Simulator on a GitHub macOS runner, 2026-12-10 (runs 48589878295 and 48609339444).

A temporary build of the app's `WhisperKitEngine` kept the exact audio and settings of every pass. Each of the 13 passes was then decoded two more times:

- again on the model the app had been using;
- on a model loaded from disk just for that pass, so with a new encoder, decoder and audio front end.

## Result

Words wrong, fair count. The reference words are the ones in `wer.py`'s Hebrew set.

| clip | words | as the app runs | model reloaded before each pass | the whole clip in one pass | plain whisper.cpp |
|---|---|---|---|---|---|
| he-12 | 21 | 10 | 10 | 0 | 0 |
| he-15 | 11 | 6 | 6 | 1 | 1 |
| he-23 | 11 | 4 | 4 | 1 | 1 |
| he-26 | 11 | 3 | 3 | 0 | 0 |
| he-01 | 16 | 5 | 5 | 3 | 4 |
| all five | 70 | 28 (40.0%) | 28 (40.0%) | 5 (7.1%) | 6 (8.6%) |

On the reloaded model all 13 passes gave the same tokens with the same scores, to the last bit. Because nothing changed on these clips, the other 27 were not run again.

On the used model 12 of the 13 were also identical. The other one, the last line of he-15, is a line the model cannot decode at temperature 0: eight repeats (four on each model) all came back empty. The app then retries with random sampling at a higher temperature (0.4 here), so the text differs from one try to the next, on a new model as much as on a used one. All the tries were wrong words.

Reading the code agrees: WhisperKit makes a new token cache, new masks and a new audio buffer for every pass, and the app gives the model no earlier text, only the names list.

## Where the words are lost

Decoding each clip in one pass, with the same model file, gives 7.1% words wrong against 40.0%. So these clips are lost in what the app hands the model, not in the model or its state.

| clip | clip length | audio in the finished lines |
|---|---|---|
| he-12 | 7.9 s | 5.9 s |
| he-15 | 5.9 s | 5.1 s |
| he-23 | 6.5 s | 5.1 s |
| he-26 | 6.1 s | 3.4 s |
| he-01 | 6.8 s | 5.0 s |

On he-12, he-23, he-26 and he-01 the last words are in the whole-clip result and in none of the app's passes: the end of the clip did not reach the model. he-15 is different: it loses words in the middle, where a one-second pass came back empty, and its last line is the one that cannot be decoded.

These recordings are very quiet, and the end of he-26 is below the -60 dBFS under which the app's speech detector counts a sound as silence. A change for quiet sentence endings, like the Android one, is being worked on separately; it was not measured here.

## Limits

- The Simulator runs the model on the processor. A phone's Neural Engine was not tested.
- The reloaded model ran in the same app process, so anything Core ML keeps for a whole process was not cleared.
- Simulator passes take about 30 seconds, far longer than a phone's, which changes where lines are cut.

Raw output: `/srv/nas/Agents/night-shift/ozen/test-speech/app-wer/run19-iphone-carry/`.
