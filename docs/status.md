# Status: what is built and how it is checked

Ozen is two apps and an optional server. Both apps are used and tested, and both are still being fixed; the Android app is the newer of the two. The latest released version is 0.4.0 (build 129). Work that has landed since is in [the 0.4.1 notes](release-notes/0.4.1.md) and is not in the stores yet.

## iPhone and iPad

The whole caption pipeline (permission, session, microphone listing, engine preparation with progress, capture, words into lines, speaker clustering, engine swap, pause and resume, automatic recovery and every failure path) lives in `OzenKit` as `CaptionPipeline`. It is unit tested on Linux against fakes, together with the alert matching, history, statistics, vocabulary, model download, recovery, battery, notification and layout logic. The platform layer (the speech engines, real audio capture, the speaker model) and the app's view model are built and tested on the iOS Simulator on GitHub's macOS runners, with the view model driven end to end by the same fakes. Screen tests drive the real screens, including at the largest text size and with a screen reader.

The app has been installed and run on a real iPhone 15 Pro Max (iOS 18) and an iPad (iPadOS 27). How well it writes Hebrew in a real room, with an external microphone and with several speakers, is measured on recorded speech and still being checked by hand; see the design doc's [checklist](superpowers/specs/2026-09-13-ozen-live-captions-design.md#testing-strategy) and [How well it works](../README.md#how-well-it-works).

## Android

The Android app is a full Kotlin rewrite, started on 10 October 2026, and ships in every release since build 119 as `Ozen.apk` (see [Install Ozen](install.md#android)). The portable core and the caption pipeline run their tests on the JVM. whisper.cpp runs on the phone with the same Hebrew model as the iPhone, or with its general Turbo model for the other spoken languages, either downloaded the first time captions start. The walkthrough, captions, History, Settings, Diagnostics and typing a reply for the phone to say are checked by device tests on an Android emulator every night. Sound alerts are recognised by Google's [YAMNet](https://github.com/tensorflow/models/tree/master/research/audioset/yamnet) (Apache 2.0) and speaker names come from the same WeSpeaker CAM++ model as the iPhone, both run on the phone with LiteRT. Most of the testing runs on an emulator, so expect rough edges on some phones. The plan and how far it has got are in [the Android design doc](design/2026-10-10-android.md).

## Home computer server

The Python server in [`server/`](../server/README.md) has its own tests, a soak test that runs two simulated phones for hours ([results](home-computer-soak.md)), and the speed measurements in [Home computer requirements](home-computer-requirements.md).

## Every night

GitHub runs the full test suites, the Android device tests, the Hebrew word-error checks and the smoke and carbon monoxide alarm checks every night, and fails if a result gets worse. The workflows are in [`.github/workflows/`](../.github/workflows/).

Ozen's own version of the speech model, trained to hear across a noisy room, has been the recommended model since 9 October 2026; see [Training](training.md).
