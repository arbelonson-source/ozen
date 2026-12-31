# Training

These scripts teach ivrit.ai's Whisper large-v3-turbo to hear across a room.
Only the encoder (the listening half) learns. The decoder (the writing
half, which holds punctuation, names and style) stays frozen. The main README's
[Training section](../docs/training.md)
has the why and the current status.

| Script | What it does |
| --- | --- |
| `download.py` | Fetches the base model, its CTranslate2 copy, the three ivrit.ai training sets, two ivrit.ai test sets and OpenSLR-28's rooms and noises into `hf/` and `rirs/`, about 33 GB. OpenSLR's own site was too slow from a rented machine, so the rooms come from a byte-identical copy on Hugging Face. |
| `dataset_manifest.py` | Writes `manifest.json`: for every set in `datasets.json`, its revision, clip counts, hours and reasons for exclusions. Checks every readable exam recording against the clips accepted for training. Identical audio file bytes stop the run. Re-encoded copies can go undetected. Commit the file with the model it describes. |
| `build_exam.py` | Saves the same 16-bit audio for every model in `exam/`. Each of 400 KAN validation clips and 300 FLEURS test sentences gets five versions. One is clean, two use recorded room responses and noise at 15 and 5 dB, one adds household noise at 5 dB and one adds another Hebrew voice at 10 dB. There are also 60 noise-only clips. |
| `train_encoder.py` | Trains on clean clips or adds room echo and noise, noise alone or another voice. It varies the volume and applies the home server's `speech_gain`. Saves `step-N` folders and stops at `--steps`, `--minutes`, or when a file named `STOP` appears next to `--out`. |
| `score.sh` | Converts a saved step to CTranslate2 float16 and runs the exam on it. |
| `exam.py` | Reports word error rate by source and condition, the share of nonempty clean FLEURS transcripts containing punctuation and how often noise produces words, both before and after the server's voice check. |
| `exam_long.py` | Scores ivrit.ai's 54 WhatsApp voice notes and 17 five-minute talks in full, as recorded and with real room echo and noise at 10 dB. |
| `compare.py` | Exam summaries side by side, with the change against the first. |

Training uses OpenSLR-28's simulated rooms and point-source noises, plus synthetic hiss.
The exam keeps separate recordings for evaluation, using OpenSLR-28's
real rooms and noise, DEMAND household sounds and a KAN TV track.

`exam.py` starts with greedy decoding, retries at temperatures 0.2 and 0.4
when needed and carries no text between clips. Set `EXAM_BEAM=5` for both
models to match the home server's default beam size for finished lines.
The exam fixes the fallback's random seed per clip. Without that, two runs
of the same model differed by 1.5 percentage points.

## Running it

Start in the repository root in Bash on Linux with a CUDA GPU. Training
and scoring import audio helpers from [the home server](../server/ozen_server.py).
Keep the same shell open so all scripts use the folders `download.py` fills.

```bash
cd training
python3 -m venv venv
venv/bin/python -m pip install -r ../server/requirements.txt torch transformers ctranslate2 \
    jiwer pyarrow scipy huggingface_hub nvidia-cublas-cu12 nvidia-cudnn-cu12
export OZEN_HUB="$PWD/hf" OZEN_RIRS="$PWD/rirs/RIRS_NOISES"
export HF_HUB_CACHE="$OZEN_HUB" OZEN_DEMAND="$HOME/ozen-accuracy/demand"
source ./env.sh
venv/bin/python download.py
venv/bin/python dataset_manifest.py
```

`download.py` leaves three exam inputs for you to supply. Use the Hugging
Face dataset cache layout under `$OZEN_HUB` for the first two.

| Dataset | Files needed by [build_exam.py](build_exam.py) |
| --- | --- |
| `imvladikon/hebrew_speech_kan` | `data/validation-*.parquet` and `data/train-00000-*.parquet` in the snapshot |
| `google/fleurs` | `data/he_il/test.tsv` and `data/he_il/audio/test.tar.gz` in the snapshot |
| DEMAND | Kitchen, living-room and washing-machine recordings under `$OZEN_DEMAND/*/ch*.wav`. Change `OZEN_DEMAND` above if needed. |

Build the exam once and score the original CTranslate2 model as `base`
before comparing a checkpoint. This example assumes a single snapshot
of each model in the cache and uses `a1` as an example run name.

```bash
venv/bin/python build_exam.py
base=(hf/models--ivrit-ai--whisper-large-v3-turbo/snapshots/*)
baseline=(hf/models--ivrit-ai--whisper-large-v3-turbo-ct2/snapshots/*)
venv/bin/python exam.py "${baseline[0]}" base
venv/bin/python -u train_encoder.py \
    --data "hf/datasets--ivrit-ai--crowd-recital-whisper-training/snapshots/*/data/train-*.parquet@3" \
           "hf/datasets--ivrit-ai--whisper-training/snapshots/*/data/train-*.parquet" \
           "hf/datasets--ivrit-ai--crowd-transcribe-v5/snapshots/*/data/train-*.parquet" \
    --base "${base[0]}" --rirs "$OZEN_RIRS" --out runs/a1 \
    --batch 32 --workers 12 --steps 8000 --save-every 2000 --checkpointing
./score.sh runs/a1/step-2000 a1-2000
venv/bin/python compare.py base a1-2000
```

`@3` after a pattern means its files are read three times as often. To
stop this run early and save a checkpoint, create `runs/STOP`. The
first run used one RTX PRO 6000 (96 GB). Batch 32 in bfloat16 with
gradient checkpointing took about 31 GB and heard about 16 clips a second
(15.4-15.8 over the first 1,950 steps).

`score.sh` writes the converted model to `models/a1-2000-ct2` and the
exam writes transcripts and summaries to `results/`. Reusing a label
overwrites its outputs. For the separate long-recording comparison, run

```bash
venv/bin/python exam_long.py "${baseline[0]}" base
venv/bin/python exam_long.py models/a1-2000-ct2 a1-2000
venv/bin/python compare.py base.long a1-2000.long
```

These scores precede [conversion for iPhone and iPad](../scripts/model-release/).
The [Android](../docs/android-wer-fleurs.md) and [iPhone](../docs/iphone-wer-fleurs.md)
caption checks use different audio and scoring.

## The home computer's model

The home computer writes finished lines with ivrit.ai's large-v3, about
twice the size of Turbo, which these scripts have not trained yet. Two
ways to, both ending in the same exam:

- **On a home card (11 to 24 GB):** `--lora 32` leaves the model's own
  weights alone at half size and trains a small add-on beside each of the
  encoder's layers, which is folded in when it saves. A small batch is
  made up for with `--accumulate`.
- **On a rented card (80 GB or more):** the command above with the
  large-v3 base and nothing else changed trains the encoder itself.

```bash
venv/bin/hf download ivrit-ai/whisper-large-v3 --cache-dir hf
home=(hf/models--ivrit-ai--whisper-large-v3/snapshots/*)
venv/bin/python -u train_encoder.py \
    --data "hf/datasets--ivrit-ai--crowd-recital-whisper-training/snapshots/*/data/train-*.parquet@3" \
           "hf/datasets--ivrit-ai--whisper-training/snapshots/*/data/train-*.parquet" \
           "hf/datasets--ivrit-ai--crowd-transcribe-v5/snapshots/*/data/train-*.parquet" \
    --base "${home[0]}" \
    --rirs "$OZEN_RIRS" --out runs/home1 --lora 32 --lr 1e-4 \
    --batch 4 --accumulate 8 --steps 8000 --save-every 2000 --checkpointing
EXAM_BEAM=5 ./score.sh runs/home1/step-2000 home1-2000    # the way the server writes finished lines
```

The batch, the rate and the steps are a first guess: nobody has run this on
a card yet. If memory runs out, halve `--batch` and double `--accumulate`.
Stop the home server first, since it keeps about 6.5 GB of the card. Score
`ivrit-ai/whisper-large-v3-ct2` with the same `EXAM_BEAM=5` for the numbers to beat. A step is
worth keeping only if it hears better across the room and no worse close
up. The folder `models/home1-2000-ct2` that `score.sh` leaves is what the home
server takes as `--final-model`.

`training/venv/bin/python -m unittest training/test_train_encoder.py`,
from the repo's root, trains a toy model for three steps on the processor, both ways,
and checks what was saved.
