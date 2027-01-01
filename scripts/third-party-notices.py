#!/usr/bin/env python3
import argparse
from hashlib import sha256
from io import BytesIO
from pathlib import Path
import re
import subprocess
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parents[1]
OUTPUT = ROOT / "notices"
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
            if not name.startswith("jni/") or name.split("/")[1] in ("arm64-v8a", "x86_64"):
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
        if group.startswith(("androidx.", "org.jetbrains.kotlin")) or group in {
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
                    "campp.tflite", "yamnet.tflite", "yamnet_labels.txt", "silero-v6.2.0-ggml.bin",
                }:
                    raise SystemExit(f"Review new asset {file}")
                files.append(f"{sha256(file.read_bytes()).hexdigest()}  {file.relative_to(ROOT)}")
    return sorted(files)


def license_text(name):
    return (LICENSES / f"{name}.txt").read_text(encoding="utf-8").strip()


def compact(parts):
    seen = set()

    def share(match):
        key = " ".join(match.group().split()).replace("https://", "http://")
        if key not in seen:
            seen.add(key)
            return match.group()
        return f"See {label} above."

    result = []
    for part in parts:
        text = "\n".join(line.rstrip() for line in part.strip().splitlines())
        for label, pattern in (
            ("Apache License 2.0", r"Apache License\s+Version 2\.0, January 2004.{1,14000}?END OF TERMS AND CONDITIONS"),
            ("Apache License appendix", r"APPENDIX: How to apply the Apache License.{1,1500}?limitations under the License\."),
            ("GPL 2 with Autoconf Exception", r"GNU GENERAL PUBLIC LICENSE\s+Version 2,.{1,21000}?Autoconf Exception.{1,2000}?END OF TERMS AND CONDITIONS"),
            ("GPL 3 with Bison Exception", r"GNU GENERAL PUBLIC LICENSE\s+Version 3,.{1,38000}?Bison Exception.{1,2000}?END OF TERMS AND CONDITIONS"),
        ):
            text = re.sub(pattern, share, text, flags=re.S)
        key = " ".join(text.split())
        if key not in seen:
            seen.add(key)
            result.append(text)
    return "\n\n".join(result) + "\n"


def generate(product, files):
    parts = [license_text(product)]
    if product == "ios":
        parts.extend(["Core ML files (SHA-256)", *[f for f in files if "  Sources/" in f],
                      license_text("Silero"), license_text("WhisperKit")])
    if product == "android":
        libraries, embedded_texts = android()
        for model in ("campp", "yamnet"):
            parts.append(license_text(f"{model}-LICENSE"))
        parts.extend(["Android release libraries", libraries, license_text("Silero"),
                      license_text("whisper.cpp"), license_text("libc++"),
                      "Notices included by Android libraries", *embedded_texts])
        parts.extend(["Android assets (SHA-256)", *[f for f in files if "  android/" in f]])
    return compact(parts)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--write", action="store_true")
    parser.add_argument("--product", choices=("ios", "android", "server"))
    args = parser.parse_args()
    files = inventory()
    for product in ([args.product] if args.product else ["ios", "server", "android"]):
        output = OUTPUT / product / "THIRD-PARTY-NOTICES.txt"
        text = generate(product, files)
        if args.write:
            output.parent.mkdir(exist_ok=True, parents=True)
            output.write_text(text, encoding="utf-8")
        elif not output.exists() or output.read_text(encoding="utf-8") != text:
            raise SystemExit(f"{product} notices differ. Review and run python3 scripts/third-party-notices.py --write")
        print(f"{product} notices match the release libraries and resources.")
