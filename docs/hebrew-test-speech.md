# Hebrew test speech

The five clips in `scripts/model-release/clips` are too few to judge
transcription quality or to tune decisions such as the 0.7 s pause cut.
Those five recordings are in the repository. For 36 more from the same
open set, the repository includes the list, checksums and reference texts.
Download the audio on demand.

## What it is

- Source: Google FLEURS, Hebrew (`he_il`), test split, on Hugging Face
  (`google/fleurs`). It downloads without an account or a terms gate.
- Licence: CC BY 4.0, which allows redistributing the transcripts with
  attribution (see ATTRIBUTION).
- 36 clips, 4.2 minutes in total, 4.3 to 9.9 seconds each. 36 different
  sentences, none of them the five in `clips/`. 10 contain digits or Latin
  letters (`M16`, `19`, `20`, years). The set has 347 distinct sentences in
  all, so there is plenty more to draw from.
- Speakers: the FLEURS Hebrew test split holds male voices only and does
  not name the speakers, so the clips are different recordings but the
  set does not cover female voices.
- The picks are fixed: `scripts/model-release/test-speech/he-clips.jsonl`
  holds for each clip its FLEURS recording name, SHA-256, reference text
  and length.

## Fetching

Run these commands from the root of the current source tree. The fetch and
whisper.cpp scripts were added after `v0.4.129`. You need Bash, `curl`,
`ffmpeg` and Python 3.9 or later for this walkthrough.

```bash
clips="$HOME/ozen-test-speech/he"
scripts/model-release/fetch-test-speech.sh "$clips"
```

Without a directory argument the script uses
`/srv/nas/Agents/night-shift/ozen/test-speech/he`. It downloads FLEURS'
`test.tar.gz` once (387 MB, kept in `$clips/../raw-he` unless you set
`FLEURS_CACHE`). It checks each recording against its checksum, converts it
to 16 kHz mono WAV (`he-00.wav` and so on) and writes `refs.jsonl` (same
format as `clips/refs.jsonl`) and `manifest.json` (licence and attribution
per clip).

## Scoring

In the same shell, set `model` to your GGML file and make sure `whisper-cli`
is on your path. Use a fresh report directory for each run because the
scorer reads any existing JSON report before the text file.

```bash
model="/path/to/ggml-model.bin"
reports=$(mktemp -d)
scripts/model-release/run-whisper-cpp.sh whisper-cli "$model" "$clips" "$reports"
python3 scripts/model-release/wer.py "$reports" 100 --refs "$clips/refs.jsonl"
```

`run-whisper-cpp.sh` runs plain whisper.cpp (`-l he`, no voice-activity cut,
default decoding) and writes one `<clip>.txt` per clip. Without `--refs`,
`wer.py` scores the five original clips. It prints three word error rates
for Hebrew.

- **Fair** recognises spoken numbers and units and leaves out Latin
  acronyms and spoken letter names.
- **Literal** compares written words, ignoring case, vowel marks,
  punctuation and hyphens.
- **Numbers** extends the fair score to spoken numbers up to 999,999 and
  expressions such as a digit followed by the word for thousand.

The `100` sets the error limit to 100% (default 60%). The scorer exits
with an error above that limit. It shows the expected and heard words and
applies the limit using the fair score by default. Add `--literal` to use
the literal score for both.

## Results

Plain whisper.cpp 1.9.5 (`whisper-cli`), Hebrew, 522 reference words:

| Model | Words wrong (literal) | Wall time for 36 clips |
| --- | --- | --- |
| `ggml-base-q5_1` | 75.1% | 2 min |
| `ggml-small-q5_1` | 53.6% | 8 min |
| `ggml-ozen-a3-q5_0` | 21.5% | 30 min |

Later runs counted 523 literal words and 519 fair words after
[two words in the reference for `he-03` were separated on 9 December 2026](android-wer-fleurs.md#line-end-pad-and-the-pause-that-ends-a-line-run14).

Times were taken on a shared 16-core laptop under load, so they only show
the order of magnitude. The per-clip output is kept in
`/srv/nas/Agents/night-shift/ozen/test-speech/reports/`.

With 522 words, one clip can move a total by a few points: read small
differences between models as noise, large ones (base against ozen-a3) as
real.

## ATTRIBUTION

The audio and reference texts are from FLEURS (Few-shot Learning Evaluation
of Universal Representations of Speech), Hebrew test split:

Alexis Conneau, Min Ma, Simran Khanuja, Yu Zhang, Vera Axelrod, Siddharth
Dalmia, Jason Riesa, Clara Rivera, Ankur Bapna. "FLEURS: Few-shot Learning
Evaluation of Universal Representations of Speech." 2022.
https://huggingface.co/datasets/google/fleurs

Licensed under Creative Commons Attribution 4.0 International
(https://creativecommons.org/licenses/by/4.0/). The clips were converted to
16 kHz mono wav; the reference text is the dataset's own transcription,
unchanged. The text in `he-clips.jsonl` is redistributed under the same
licence.
