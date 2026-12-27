# Publishing a Whisper model as release assets

These steps package a Hebrew Whisper checkpoint for WhisperKit on iPhone
and iPad. Ozen keeps model releases in the public
[ozen-models repository](https://github.com/arbelonson-source/ozen-models)
so the app can download them without signing in.
[ReleaseModelDownloader](../../Sources/OzenKit/ReleaseModel.swift) checks
file paths, sizes and SHA-256 hashes. The [model store](../../Sources/OzenPlatform/WhisperModelStore.swift)
compiles the Core ML packages at the end of the download.

For example, Ozen v0.4.129 uses tag `model-ozen-turbo-hebrew-a3-8bit-1`
for Ozen Turbo Hebrew on iPhone and iPad. [Android's phone catalog](../../android/core/src/main/kotlin/com/arbelonson/ozen/core/PhoneModelCatalog.kt)
downloads a separate GGML file for the same model.

## Convert and check locally

Start in the repository root on Linux with Python 3 and `uv`. Use Argmax's
`whisperkittools` at commit `84f77a8` (2026-02-20). Set `checkpoint` to a
Hugging Face model ID or a local [training checkpoint](../../training/README.md).
Use a fresh conversion directory for each checkpoint. The converter skips
components with a `.done` file from an earlier run.

```bash
cd scripts/model-release
git clone https://github.com/argmaxinc/whisperkittools
git -C whisperkittools checkout --detach 84f77a8
uv venv wkt
uv pip install --python wkt/bin/python "torch==2.5.0" --index-url https://download.pytorch.org/whl/cpu
uv pip install --python wkt/bin/python -e ./whisperkittools
checkpoint=../../training/runs/a1/step-2000
converted=converted-a1-2000
wkt/bin/python convert_linux.py whisperkittools "$checkpoint" "$converted"
```

[convert_linux.py](convert_linux.py) skips the macOS-only prediction and
`xcrun` compilation steps, leaving `.mlpackage` bundles. Choose the catalog's
`folderName` before packaging. **[package.sh](package.sh) deletes and
recreates both `$folder` and `$folder-assets`.** Use fresh paths.

```bash
folder=ozen_example_8bit
PYTHON=wkt/bin/python ./package.sh "$converted" "$folder" 8 uniform
python3 manifest.py unpack "$folder-assets" "$folder-check"
```

The script compresses eligible encoder and decoder weights to 8 bits,
copies the mel front end and configuration files unchanged, then runs
`manifest.py pack`. This flattens the folder into assets and writes each
file's path, asset name, size and SHA-256 hash to `manifest.json`. The
`unpack` command rebuilds a local copy and verifies sizes and hashes.

## Publish and verify

Publishing needs an authenticated GitHub CLI with write access to
`arbelonson-source/ozen-models`. Set `tag` to a new tag for this model
version and `notes` to the release notes. This command publishes the
manifest and model files together.

```bash
gh release create "${tag:?Set a new model tag}" -R arbelonson-source/ozen-models \
    --title "$tag" --notes "${notes:?Set release notes}" "${folder:?Set the model folder}-assets"/*
```

Run [Verify model release](../../.github/workflows/verify-model.yml) in
the Ozen app repository with the same tag. On macOS the workflow downloads
the assets, verifies the manifest, compiles the packages and checks the
WhisperKit version against the app's pin. It transcribes [five clips](clips/)
from Google's FLEURS Hebrew test set (CC BY 4.0) and compares them with
[their transcripts](clips/refs.jsonl). By default [wer.py](wer.py) fails
the check when the combined `fair` word error rate exceeds 60%. The workflow
saves the transcripts in `model-check-report`. This small check is separate
from the [iPhone caption measurements](../../docs/iphone-wer-fleurs.md).

After verification, add the tag as `source: .ozenRelease(tag: …)` and the
original `folderName` to [WhisperModelCatalog](../../Sources/OzenKit/WhisperModelCatalog.swift).
Keep the [Kotlin catalog](../../android/core/src/main/kotlin/com/arbelonson/ozen/core/WhisperModelCatalog.kt)
and [shared test data](../../Tests/Fixtures/logic/whisper-model-catalog.json)
in sync.
