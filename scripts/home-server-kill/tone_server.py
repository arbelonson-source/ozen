import os
import runpy
import sys
import types

import numpy as np

RATE = 16_000
FRAME = 320
BASE_HZ = 400
STEP_HZ = 10


def tone_words(audio):
    frames = len(audio) // FRAME
    loud = [np.sqrt(np.mean(audio[i * FRAME:(i + 1) * FRAME] ** 2)) > 0.02 for i in range(frames)] + [False]
    words, start = [], None
    for i, is_loud in enumerate(loud):
        if is_loud and start is None:
            start = i
        elif not is_loud and start is not None:
            if i - start >= 7:
                burst = audio[start * FRAME:i * FRAME]
                peak = np.argmax(np.abs(np.fft.rfft(burst, 1 << 14))) * RATE / (1 << 14)
                words.append(f"w{round((peak - BASE_HZ) / STEP_HZ)}")
            start = None
    return words


class ToneModel:
    def __init__(self, *args, **kwargs):
        pass

    def transcribe(self, audio, **kwargs):
        text = " ".join(tone_words(audio))
        segment = types.SimpleNamespace(text=text, no_speech_prob=0.0, avg_logprob=-0.1, compression_ratio=1.0)
        return ([segment] if text else []), None


def stand_in_for_faster_whisper():
    package = types.ModuleType("faster_whisper")
    package.WhisperModel = ToneModel
    utils = types.ModuleType("faster_whisper.utils")
    utils.download_model = lambda name, **kwargs: name
    vad = types.ModuleType("faster_whisper.vad")
    vad.VadOptions = lambda **kwargs: kwargs
    vad.get_speech_timestamps = lambda *args, **kwargs: []
    sys.modules.update({"faster_whisper": package, "faster_whisper.utils": utils, "faster_whisper.vad": vad})


if __name__ == "__main__":
    stand_in_for_faster_whisper()
    server = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "server")
    sys.path.insert(0, server)
    sys.argv = ["ozen_server.py", "--host", "127.0.0.1", "--port", sys.argv[1], "--tls-port", "0",
                "--device", "cpu", "--compute-type", "int8", "--general-model", "", "--speech-gate", "0"]
    runpy.run_path(os.path.join(server, "ozen_server.py"), run_name="__main__")
