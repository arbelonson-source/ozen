# Install Ozen

Three ways to get Ozen on a phone. The first two are what most people want.

## iPhone and iPad

Free from the [App Store](https://apps.apple.com/app/id6821325968), for iOS or
iPadOS 17 or newer. [Getting started](getting-started.md) walks through the first launch.

## Android

Each release has `Ozen.apk`, built by `.github/workflows/release.yml` and
signed with Ozen's own key, for Android 8 or later on a phone with a 64-bit
processor:

1. On the phone, open the [latest release](https://github.com/arbelonson-source/ozen/releases/latest)
   and tap `Ozen.apk` to download it.
2. Open the downloaded file. Android asks whether to allow installing apps
   from the browser or the Files app; allow it, then tap Install.
3. Open Ozen. The walkthrough asks which language the people around you
   speak, then tests how fast the phone is and suggests a speech model.
   The first time captions start, Ozen downloads that model (574 MB for
   the recommended one; on a slower phone the walkthrough may suggest
   Small, about 190 MB, or Base, about 60 MB), over Wi-Fi unless
   "Download models on cellular data too" is on in Settings, and shows how
   far it has got; after that it works without the internet.

A newer `Ozen.apk` installs over the old one and keeps the conversations,
names and settings. The Hebrew model is Ozen's own, the same one the
iPhone uses, converted for whisper.cpp (a release of
[ozen-models](https://github.com/arbelonson-source/ozen-models/releases));
the other languages use whisper.cpp's general Turbo model from Hugging
Face.

## iPhone or iPad without a Mac

Most people should get Ozen from the [App Store](https://apps.apple.com/app/id6821325968) instead. This is the
way to install it yourself.

`.github/workflows/release.yml` builds an unsigned `Ozen.ipa` on GitHub's
macOS runners and attaches it to a release. Signing and installing it with
a free Apple ID from a Linux machine is documented step by step, including
the three things that were broken along the way, in
[sideloading-from-linux.md](sideloading-from-linux.md).

**On iOS or iPadOS 26 and later, install with
[Impactor](https://github.com/claration/Impactor), not AltServer.** A build
signed by AltServer-Linux installs without an error but never opens: the
system rejects its signature before the app starts (`AMFI: code signature
validation failed` in the device log), so it looks like the app crashes on
launch and leaves no crash report. Confirmed on iPadOS 27 on 2026-09-27.

When something goes wrong, [troubleshooting.md](troubleshooting.md) says what every status message means and what to do about it, and how to get the diagnostics report sent over.
