# Hebrew test speech

The five clips in `scripts/model-release/clips` are too few to judge
transcription quality or to tune decisions such as the 0.7 s pause cut.
This adds 36 more, from the same open set, fetched on demand. No audio is
in git; only the list, each clip's SHA-256 and its reference text are.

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

```
scripts/model-release/fetch-test-speech.sh [out-dir]
```

Default out-dir `/srv/nas/Agents/night-shift/ozen/test-speech/he`. It
downloads FLEURS' `test.tar.gz` once (387 MB, kept in `../raw-he`), checks
every listed recording against its checksum, converts them to 16 kHz mono
wav (`he-00.wav` ...) and writes `refs.jsonl` (same format as
`clips/refs.jsonl`) and `manifest.json` (licence and attribution per
clip). It needs `curl`, `ffmpeg` and `python3`.

## Scoring

```
scripts/model-release/run-whisper-cpp.sh <whisper-cli> <ggml-model> <out-dir> <report-dir>
python3 scripts/model-release/wer.py <report-dir> 100 --refs <out-dir>/refs.jsonl
```

`wer.py` takes `--refs` for any clip set; without it, it scores the five
original clips. `run-whisper-cpp.sh` runs plain whisper.cpp (`-l he`, no
voice-activity cut, its default decoding) and writes one `<clip>.txt` per
clip, the layout `wer.py` reads. `wer.py` prints two scores: the fair
one (spoken numbers, units and spelling variants forgiven) and the literal
one (letter case, vowel marks, punctuation and hyphens ignored; nothing
else); `--literal` shows the word-by-word diff for the literal one. The
table below is the literal word error rate.

## Results

Plain whisper.cpp 1.9.5 (`whisper-cli`), Hebrew, 522 reference words:

| Model | Words wrong (literal) | Wall time for 36 clips |
| --- | --- | --- |
| `ggml-base-q5_1` | 75.1% | 2 min |
| `ggml-small-q5_1` | 53.6% | 8 min |
| `ggml-ozen-a3-q5_0` | 21.5% | 30 min |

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
