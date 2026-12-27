# Install Ozen

## iPhone and iPad

Install Ozen for free from the [App Store](https://apps.apple.com/app/id6821325968).
You’ll need iOS 17 or later on iPhone or iPadOS 17 or later on iPad.
The [setup guide](getting-started.md) walks you through your first
conversation.

## iPhone or iPad without a Mac

To install from Linux, download the unsigned `Ozen.ipa` from the
[latest release](https://github.com/arbelonson-source/ozen/releases/latest)
and follow the [sideloading guide](sideloading-from-linux.md).
On iOS or iPadOS 26 and later, sign with [Impactor](https://github.com/claration/Impactor).
If you use a free Apple ID, renew the installation every seven days with
the same account.

The [troubleshooting guide](troubleshooting.md) explains status
messages and how to share a diagnostics report.

## Android

Ozen requires 64-bit Android 8 or later.

1. On your phone, open the [latest release](https://github.com/arbelonson-source/ozen/releases/latest)
   and download `Ozen.apk` under **Assets**.
2. Open the file. If Android asks, allow your browser or Files app to
   install apps from this source. Return to the installer and tap **Install**.
3. Open Ozen and choose the language people around you speak. Ozen suggests
   a speech model based on your phone’s speed and memory.
4. Allow microphone access and tap **Start**. Ozen shows the download
   progress. Once the model is ready, captions work offline.

Use Wi-Fi without a data limit for the first download. To use mobile data,
turn on **Download models on cellular data too** in Settings.

The multilingual whisper.cpp models on Hugging Face include Turbo (574 MB),
Small (190 MB) and Base (60 MB). For Hebrew, you can also
choose [Ozen Turbo Hebrew](https://github.com/arbelonson-source/ozen-models/releases)
(574 MB) or Turbo Hebrew by ivrit.ai (1.62 GB).

**Updating from GitHub.** Install the newer `Ozen.apk` over the previous
release to keep your conversations, names and settings. The
[release workflow](../.github/workflows/release.yml) signs it with Ozen’s key.
If Android rejects `app-debug.apk`, keep your installed copy and use
`Ozen.apk` instead. The debug build uses a different signing key.
