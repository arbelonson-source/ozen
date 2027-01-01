#!/usr/bin/env python3
import argparse
from hashlib import sha256
from io import BytesIO
from pathlib import Path
import re
import subprocess
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parents[1]
OUTPUT = ROOT / "notices/THIRD-PARTY-NOTICES.txt"
LICENSES = ROOT / "scripts/licenses"
MAIN = ROOT / "android/app/src/main"
ASSETS = MAIN / "assets"
GOOGLE = "https://dl.google.com/dl/android/maven2"
CENTRAL = "https://repo.maven.apache.org/maven2"
MEDIA = (".wav", ".mp3", ".ogg", ".m4a", ".flac", ".aac", ".caf", ".aiff", ".ttf", ".otf", ".woff", ".woff2")


def artifacts():
    result = subprocess.run([
        "./gradlew", "--no-daemon", "--max-workers=2", "-Dorg.gradle.jvmargs=-Xmx2g",
        "--no-configuration-cache", "-q", "-I", "../scripts/notice-artifacts.gradle", ":app:noticeArtifacts",
    ], cwd=ROOT / "android", check=True, stdout=subprocess.PIPE, text=True)
    rows = sorted(line.split("\t")[1:] for line in result.stdout.splitlines() if line.startswith("NOTICE\t"))
    if not rows:
        raise SystemExit("Gradle returned no release libraries")
    return rows


def embedded(archive, label, texts, entries):
    for name in sorted(archive.namelist()):
        if name == "classes.jar":
            with ZipFile(BytesIO(archive.read(name))) as classes:
                embedded(classes, label, texts, entries)
        elif name.lower().endswith(MEDIA + (".so", ".tflite")):
            entries.append(f"  {name}")
        elif re.fullmatch(r"(?:.*/)?(?:(?:third.party.)?(?:licenses?|notices?))(?:[.-](?:txt|md))?", name, re.I):
            text = archive.read(name).decode().strip()
            if text:
                texts.setdefault(text, set()).add(label)


def android():
    rows, texts = [], {}
    for coord, path in artifacts():
        group, module, version = coord.split(":")
        repo = GOOGLE if group.startswith(("androidx.", "com.google.android.", "com.google.ai.edge.")) else CENTRAL
        if group == "com.google.android.play":
            license = "Play-Core"
        elif group == "com.google.android.gms":
            license = "Android-SDK"
        elif group.startswith(("androidx.", "org.jetbrains.kotlin")) or group in {
            "com.google.ai.edge.litert", "com.google.guava", "com.google.zxing",
            "com.google.errorprone", "com.google.j2objc", "org.jetbrains", "org.jspecify",
        }:
            license = "Apache-2.0"
        else:
            raise SystemExit(f"Check the license of {coord}")
        url = f"{repo}/{group.replace('.', '/')}/{module}/{version}/{Path(path).name}"
        rows.append(f"{coord} [{license}]\n  {url}")
        with ZipFile(path) as archive:
            embedded(archive, coord, texts, rows)
    return "\n".join(rows), ["\n".join(sorted(names)) + "\n\n" + text for text, names in texts.items()]


def inventory():
    swift = (ROOT / "Package.swift").read_text()
    cmake = (MAIN / "cpp/CMakeLists.txt").read_text()
    if swift.count(".package(") != 1 or '.package(url: "https://github.com/argmaxinc/argmax-oss-swift.git", exact: "1.1.1")' not in swift:
        raise SystemExit("Review Swift packages and update the license texts")
    if cmake.count("FetchContent_Declare(") != 1 or "ggml-org/whisper.cpp/archive/refs/tags/v1.9.5.tar.gz" not in cmake:
        raise SystemExit("Review native libraries and update the license texts")
    if 'ndkVersion = "30.0.16248370"' not in (ROOT / "android/app/build.gradle.kts").read_text():
        raise SystemExit("Refresh libc++ and libc++abi from the NDK toolchain NOTICE")
    files = []
    for folder in ("App/Ozen", "App/Shared", "App/OzenWidget", "Sources", "android/core/src/main", "android/app/src/main", "server"):
        for file in (ROOT / folder).rglob("*"):
            if not file.is_file():
                continue
            if file.suffix.lower() in MEDIA + (".so", ".jar", ".aar", ".tflite", ".onnx", ".bin", ".mlmodel", ".mlmodelc") or ASSETS in file.parents:
                if file.parent != ASSETS and not any(part in ("CAMPlusPlus.mlpackage", "SileroVAD.mlpackage") for part in file.parts):
                    raise SystemExit(f"Review new resource {file}")
                if file.parent == ASSETS and file.name not in {
                    "campp.tflite", "campp-LICENSE.txt", "yamnet.tflite", "yamnet_labels.txt",
                    "yamnet-LICENSE.txt", "silero-v6.2.0-ggml.bin",
                }:
                    raise SystemExit(f"Review new asset {file}")
                files.append(f"{sha256(file.read_bytes()).hexdigest()}  {file.relative_to(ROOT)}")
    return "\n".join(sorted(files))


def generate():
    files = inventory()
    libraries, embedded_texts = android()
    parts = [(LICENSES / "inventory.txt").read_text(), files, "Android release libraries", libraries]
    for name in ("WhisperKit", "Silero", "whisper.cpp", "libc++", "Android-SDK", "Play-Core"):
        parts.extend([name, (LICENSES / f"{name}.txt").read_text()])
    parts.extend(["Apache-2.0 and model notices", (ASSETS / "campp-LICENSE.txt").read_text(),
                  (ASSETS / "yamnet-LICENSE.txt").read_text(), "Notices included by Android libraries", *embedded_texts])
    return "\n\n".join("\n".join(line.rstrip() for line in part.strip().splitlines()) for part in parts) + "\n"


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args()
    text = generate()
    if args.write:
        OUTPUT.parent.mkdir(exist_ok=True)
        OUTPUT.write_text(text, encoding="utf-8")
    elif not OUTPUT.exists() or OUTPUT.read_text(encoding="utf-8") != text:
        raise SystemExit("Notices differ. Review the changes and run python3 scripts/third-party-notices.py --write")
    print("Third-party notices match the release libraries and resources.")
