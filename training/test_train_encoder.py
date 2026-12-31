"""Trains a two-layer Whisper with random weights for a few steps, on the
processor, with and without the add-on (--lora), and reads back what was saved.
From the repo's root:

    training/venv/bin/python -m unittest training/test_train_encoder.py
"""
import io
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

try:
    import numpy as np
    import pyarrow
    import pyarrow.parquet
    import soundfile
    import torch
    from transformers import WhisperConfig, WhisperFeatureExtractor, WhisperForConditionalGeneration, WhisperProcessor, WhisperTokenizer
    from transformers.models.whisper.tokenization_whisper import LANGUAGES
except ImportError as missing:
    raise unittest.SkipTest(f"needs the training venv of training/README.md ({missing.name})")

script = Path(__file__).parent / "train_encoder.py"


def tiny_model(folder):
    printable = [*range(33, 127), *range(161, 173), *range(174, 256)]
    letters = printable + [256 + n for n in range(256 - len(printable))]
    vocabulary = {chr(code): place for place, code in enumerate(letters)}
    # In the order of the real ones: a language is found by its place.
    special = ["<|endoftext|>", "<|startoftranscript|>", *(f"<|{code}|>" for code in LANGUAGES), "<|translate|>", "<|transcribe|>", "<|notimestamps|>"]
    for token in special:
        vocabulary[token] = len(vocabulary)
    folder.mkdir()
    (folder / "vocab.json").write_text(json.dumps(vocabulary), encoding="utf-8")
    (folder / "merges.txt").write_text("#version: 0.2\n", encoding="utf-8")
    tokenizer = WhisperTokenizer(str(folder / "vocab.json"), str(folder / "merges.txt"), unk_token=special[0], bos_token=special[0],
                                 eos_token=special[0], pad_token=special[0], additional_special_tokens=special[1:])
    WhisperProcessor(WhisperFeatureExtractor(feature_size=80), tokenizer).save_pretrained(folder)
    end = vocabulary[special[0]]
    torch.manual_seed(1)
    model = WhisperForConditionalGeneration(WhisperConfig(
        vocab_size=len(vocabulary), d_model=32, encoder_layers=2, decoder_layers=1, encoder_attention_heads=2, decoder_attention_heads=2,
        encoder_ffn_dim=64, decoder_ffn_dim=64, decoder_start_token_id=vocabulary[special[1]], eos_token_id=end, pad_token_id=end,
        bos_token_id=end, suppress_tokens=None, begin_suppress_tokens=None))
    model.save_pretrained(folder)
    return model.state_dict()


def clips(path):
    rows = []
    for n in range(8):
        sound = io.BytesIO()
        t = np.arange(16000) / 16000
        soundfile.write(sound, (0.3 * np.sin(2 * np.pi * (200 + 40 * n) * t)).astype("float32"), 16000, format="WAV")
        rows.append({"audio": {"bytes": sound.getvalue()}, "sentence": f"שלום {n}"})
    pyarrow.parquet.write_table(pyarrow.Table.from_pylist(rows), path)


class Training(unittest.TestCase):
    def train(self, *options):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = Path(tmp)
            before = tiny_model(tmp / "base")
            clips(tmp / "train-0.parquet")
            run = subprocess.run(
                [sys.executable, str(script), "--data", str(tmp / "train-*.parquet"), "--base", str(tmp / "base"), "--rirs", str(tmp / "none"),
                 "--out", str(tmp / "run"), "--batch", "2", "--workers", "0", "--steps", "3", "--warmup", "1", "--lr", "0.01",
                 "--save-every", "100", "--device", "cpu", *options],
                capture_output=True, text=True)
            self.assertEqual(run.returncode, 0, run.stderr)
            after = WhisperForConditionalGeneration.from_pretrained(tmp / "run" / "step-3", dtype=torch.float32).state_dict()
            self.assertEqual(set(before), set(after), "the saved model has other weights than the one it was trained from")
            return {name for name in before if not torch.allclose(before[name], after[name], atol=1e-6)}

    def test_the_encoder_learns_and_the_decoder_never_does(self):
        changed = self.train()
        self.assertTrue(changed)
        self.assertTrue(all(".encoder." in name for name in changed), changed)

    def test_an_add_on_is_folded_into_the_encoders_own_layers_and_nothing_else_changes(self):
        changed = self.train("--lora", "4", "--accumulate", "2", "--checkpointing")
        self.assertIn("model.encoder.layers.0.self_attn.q_proj.weight", changed)
        self.assertIn("model.encoder.layers.1.fc2.weight", changed)
        self.assertTrue(all(".encoder.layers." in name and name.endswith(".weight") for name in changed), changed)

    def test_only_the_top_layers_get_one_when_asked(self):
        changed = self.train("--lora", "4", "--train-layers", "1")
        self.assertTrue(changed)
        self.assertTrue(all(".encoder.layers.1." in name for name in changed), changed)


if __name__ == "__main__":
    unittest.main()
