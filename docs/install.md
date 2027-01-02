# Install Ozen

## iPhone and iPad

Install Ozen for free from the [App Store](https://apps.apple.com/app/id6821325968).
You’ll need iOS 17 or later on iPhone or iPadOS 17 or later on iPad.
If you installed Ozen from the App Store, update it there. Version 0.4.4
includes the [reader switch](getting-started.md#when-someone-reads-the-captions-aloud).
You can keep your saved voices. In Ozen, **Settings → About → Version**
shows `0.4.4 (132.20.1)` for this App Store release.

For your [first conversation](getting-started.md), choose the language
people around you speak, allow microphone access and tap **Start**.
Ask someone nearby to say a short sentence and check the captions.

## iPhone or iPad without a Mac

On Linux, download `Ozen.ipa` under **Assets** for
[build 133](https://github.com/arbelonson-source/ozen/releases/tag/v0.4.133)
or the [latest release](https://github.com/arbelonson-source/ozen/releases/latest).
Use the same unsigned file for iPhone and iPad. Follow the
[sideloading guide](sideloading-from-linux.md)
to sign and install it over USB. On iOS or iPadOS 26 and later, use
[Impactor](https://github.com/claration/Impactor).

With a free Apple ID, plan to [renew the installation](sideloading-from-linux.md#refreshing)
every seven days. Keep the existing copy installed and use the same
Apple ID and app identifier.

In Ozen, **Settings → About → Version** shows `0.4.5 (133)` for this
GitHub build. If someone reads the captions aloud, you can
[reduce repeated lines](getting-started.md#when-someone-reads-the-captions-aloud)
in **Settings → Saved speakers**. The option is off by default.

The [troubleshooting guide](troubleshooting.md) explains status
messages and how to share a diagnostics report.

## Android

Ozen requires 64-bit Android 8 or later.

**Android build 129 (`0.4.129`) can close at startup.**
[Build 132](https://github.com/arbelonson-source/ozen/releases/tag/v0.4.132)
includes the [startup fix](https://github.com/arbelonson-source/ozen/pull/1186).

Even if Ozen won’t open, **do not uninstall it or clear its storage**.
You could lose saved conversations, voices and settings.

- **Installed from an app store?** Update Ozen through the same store.
- **Installed from GitHub?** Download `Ozen.apk` under **Assets** on the
  [release page](https://github.com/arbelonson-source/ozen/releases/tag/v0.4.133)
  and install it over your current copy. You can also update directly from
  [build 128](https://github.com/arbelonson-source/ozen/releases/tag/v0.3.128).

For the GitHub download, **Settings → About → Version** shows
`0.4.133` for build 133.

**First installation**

1. Download `Ozen.apk` under **Assets** on the
   [latest release page](https://github.com/arbelonson-source/ozen/releases/latest).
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

The [release workflow](../.github/workflows/release.yml) signs `Ozen.apk` with Ozen’s key.
If Android rejects `app-debug.apk`, keep your installed copy and use
`Ozen.apk` instead. The debug build uses a different signing key.
