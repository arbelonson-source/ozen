import os
import sys

os.environ.setdefault("HF_HUB_DISABLE_PROGRESS_BARS", "1")

FAST = "ivrit-ai/whisper-large-v3-turbo-ct2"
ACCURATE = "ivrit-ai/whisper-large-v3-ct2"


def size_mb(name):
    try:
        from huggingface_hub import HfApi
        info = HfApi().model_info(name, files_metadata=True)
        return sum(s.size or 0 for s in info.siblings) / 1048576
    except Exception:
        return None


def fetch(names, say=print, download=None, size=size_mb):
    if download is None:
        from faster_whisper.utils import download_model as download
    for name in names:
        mb = size(name)
        say(f"Downloading the speech model {name}" + (f" ({mb:,.0f} MB)" if mb else "") + "; it is not stuck while this line stays on screen...")
        path = download(name)
        say(f"Downloaded {name}" + (f" ({mb:,.0f} MB)" if mb else "") + ".")
        yield path


if __name__ == "__main__":
    names = [FAST] + ([ACCURATE] if "--accurate" in sys.argv[1:] else [])
    for _ in fetch(names, lambda text: print(text, flush=True)):
        pass
