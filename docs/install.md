# Install Ozen

## iPhone and iPad

Install Ozen for free from the [App Store](https://apps.apple.com/app/id6821325968).
You’ll need iOS 17 or later on iPhone or iPadOS 17 or later on iPad.
The [setup guide](getting-started.md) walks you through your first
conversation.

## iPhone or iPad without a Mac

On Linux, download `Ozen.ipa` under **Assets** on the
[release page](https://github.com/arbelonson-source/ozen/releases/latest).
The file is unsigned. Follow the [sideloading guide](sideloading-from-linux.md)
to sign and install it over USB. On iOS or iPadOS 26 and later, use
[Impactor](https://github.com/claration/Impactor).

With a free Apple ID, plan to [renew the installation](sideloading-from-linux.md#refreshing)
every seven days. Keep the existing copy installed and use the same
Apple ID and app identifier.

The [troubleshooting guide](troubleshooting.md) explains status
messages and how to share a diagnostics report.

## Android

Ozen requires 64-bit Android 8 or later.

**Skip Android build 129 (`0.4.129`).** It can close at startup.
The [startup fix](https://github.com/arbelonson-source/ozen/pull/1186)
is in the source. It cannot change a file you’ve already downloaded.

- **Already using Ozen?** Keep your installed copy, even if build 129
  closes. Uninstalling or clearing app storage can erase conversations,
  saved voices and settings. Wait for a newer signed `Ozen.apk` that
  includes the fix and install it over your current copy.
- **First installation?** Check the [release notes](https://github.com/arbelonson-source/ozen/releases/latest)
  for a newer build with the fix. If 129 is still the latest,
  [build 128](https://github.com/arbelonson-source/ozen/releases/tag/v0.3.128)
  opens on the test emulator. This older version has fewer features.
  Use it only on a phone without Ozen installed.

1. On the release page for your chosen build, download `Ozen.apk` under **Assets**.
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

**Updating from GitHub.** Skip build 129. Once a newer release includes
the startup fix, install its `Ozen.apk` over your current copy to keep your
conversations, names and settings. The
[release workflow](../.github/workflows/release.yml) signs it with Ozen’s key.
If Android rejects `app-debug.apk`, keep your installed copy and use
`Ozen.apk` instead. The debug build uses a different signing key.
