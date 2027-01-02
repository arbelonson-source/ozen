#!/usr/bin/env python3
"""Transcribe Hebrew test clips with a Whisper-shaped model from Hugging Face.

  small-model-wer.py <model> <clips-dir> <out-dir> [--threads 4]

<model> is a Hugging Face name (itayinbar/Ozen-v1) or a folder. For each clip in
<clips-dir>/refs.jsonl writes <out-dir>/<clip>.txt for wer.py, and prints how
long the model took for a second of speech and the most memory it used.

Runs before anything is converted for a phone: a model that is no better than
the one a phone already has is not worth a ggml or Core ML build. The times are
this machine's, so compare them with another model's here, never with a phone.

Loads weights as safetensors only and never runs code that comes with a model.
"""
import argparse
import json
import resource
import sys
import time
from pathlib import Path


def complete_settings(model, vocabulary):
    """Some fine-tunes were saved with holes in their settings. The library then
    stops on an empty table of languages, writes 20 tokens at most, and starts
    every line with whatever word sits where the no-timestamps mark should be."""
    settings = model.generation_config
    if getattr(settings, "max_length", None) is None:
        settings.max_length = model.config.max_target_positions
    if getattr(settings, "lang_to_id", None):
        return
    hebrew, transcribe, plain = (vocabulary.get(token) for token in ("<|he|>", "<|transcribe|>", "<|notimestamps|>"))
    if None not in (hebrew, transcribe, plain) and max(hebrew, transcribe, plain) < model.config.vocab_size:
        settings.is_multilingual = True
        settings.lang_to_id = {"<|he|>": hebrew}
        settings.task_to_id = {"transcribe": transcribe}
        settings.no_timestamps_token_id = plain
        return
    if hasattr(settings, "lang_to_id"):
        del settings.lang_to_id
    if plain is None and hasattr(settings, "no_timestamps_token_id"):
        del settings.no_timestamps_token_id


def transcribe(model, processor, samples, torch):
    inputs = processor(samples, sampling_rate=16000, return_tensors="pt", return_attention_mask=True)
    options = {}
    # A Hebrew-only model has no language to choose and refuses the option.
    if getattr(model.generation_config, "is_multilingual", False):
        options = {"language": "he", "task": "transcribe"}
    with torch.inference_mode():
        tokens = model.generate(inputs.input_features, attention_mask=inputs.attention_mask, **options)
    return processor.batch_decode(tokens, skip_special_tokens=True)[0].strip()


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("model")
    parser.add_argument("clips", type=Path)
    parser.add_argument("out", type=Path)
    parser.add_argument("--threads", type=int, default=4)
    args = parser.parse_args()

    refs = [json.loads(line) for line in (args.clips / "refs.jsonl").read_text(encoding="utf-8").splitlines() if line.strip()]
    args.out.mkdir(parents=True, exist_ok=True)
    if any(args.out.glob("*.txt")) or any(args.out.glob("*.json")):
        raise SystemExit(f"{args.out} already holds transcripts wer.py would score instead of this run")

    import soundfile
    import torch
    from transformers import WhisperForConditionalGeneration, WhisperProcessor

    torch.set_num_threads(args.threads)
    processor = WhisperProcessor.from_pretrained(args.model)
    model = WhisperForConditionalGeneration.from_pretrained(args.model, use_safetensors=True, dtype=torch.float32).eval()
    print(f"as saved: {model.generation_config.to_json_string()[:3000]}", file=sys.stderr)
    vocabulary = processor.tokenizer.get_vocab()
    placed = sorted(vocabulary, key=vocabulary.get)
    print(f"{len(placed)} tokens, from {placed[:8]} to {placed[-8:]}", file=sys.stderr)
    complete_settings(model, vocabulary)

    heard = spent = 0.0
    for ref in refs:
        samples, rate = soundfile.read(args.clips / ref["file"], dtype="float32")
        if rate != 16000 or samples.ndim != 1:
            raise SystemExit(f"{ref['file']}: needs 16 kHz mono")
        if len(samples) > 30 * rate:
            raise SystemExit(f"{ref['file']}: longer than the 30 seconds one pass hears")
        started = time.monotonic()
        text = transcribe(model, processor, samples, torch)
        took = time.monotonic() - started
        heard += len(samples) / rate
        spent += took
        (args.out / f"{Path(ref['file']).stem}.txt").write_text(text + "\n", encoding="utf-8")
        print(f"{ref['file']}: {took:.1f} s: {text}", file=sys.stderr)

    # Linux counts this in kilobytes, macOS in bytes.
    peak = resource.getrusage(resource.RUSAGE_SELF).ru_maxrss * (1 if sys.platform == "darwin" else 1024)
    size = sum(weight.numel() for weight in model.parameters())
    print(f"{args.model}: {size / 1e6:.0f}M weights, {spent / heard:.2f} s for each second of speech on {args.threads} threads, {peak / 1e6:.0f} MB at most")


if __name__ == "__main__":
    main()
