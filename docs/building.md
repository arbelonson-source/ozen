# Build Ozen yourself

What is where in the repository, and how to build and test each part. To send a change back, read [CONTRIBUTING.md](../CONTRIBUTING.md).

## Repo layout

```
Package.swift          OzenKit: platform-independent core logic
Sources/OzenKit/        (builds + tests on Linux — no Mac needed for this half)
Sources/OzenPlatform/  WhisperKit/Speech/AVFoundation/Accelerate integration
                        (Apple-only; built and tested via CI's macOS runner)
Tests/                  Unit tests for both of the above
Tests/Fixtures/         Test cases read by both phones' test suites (Swift and Kotlin)
Sources/OzenKit/Resources/Translations.json
                        Every on-screen text in the languages besides Hebrew and English
App/Ozen/               The SwiftUI app itself (generated via XcodeGen)
App/OzenTests/          The iPhone app's tests; App/OzenUITests/ drives the screens
App/OzenWidget/         Widget extension: lock screen captions, Control Center button
App/Shared/             Code compiled into both the app and the widget extension
project.yml             XcodeGen config — run `xcodegen generate` to get Ozen.xcodeproj
docs/                   Guides: getting started, home computer, cloud services, privacy, troubleshooting
docs/superpowers/specs/ Design doc with the full rationale and open questions
docs/design/            Design docs for newer work: the Android app, the cloud services
android/core/           The Android app's portable core in Kotlin (tests run on the JVM)
android/app/            The Android app: microphone, whisper.cpp, background service, screens
android/app/src/androidTest/
                        Android device tests (run on an emulator or a phone)
server/                 The home computer server (Python), its setup scripts and pairing page
scripts/                The checks CI runs (scripts/ci-local.sh runs them all), model releases
.github/workflows/      CI, releases, TestFlight, screenshots, model checks
training/               Training the speech model to hear across a room, and its exam
```

How to send a change: [CONTRIBUTING.md](../CONTRIBUTING.md). Security problems:
[SECURITY.md](../SECURITY.md).

## Building

This was developed without access to a Mac. The portable core is built and
tested directly:

```bash
swift build && swift test
```

The full app (anything touching WhisperKit/Speech/AVFoundation/SwiftUI)
only builds on iOS — `AVAudioSession` in particular doesn't exist on macOS
at all, so this half is built and tested by CI
(`.github/workflows/ci.yml`) against the iOS Simulator on GitHub's free
macOS runners, not a plain macOS build. CI and every release build use
Xcode 27.1. An older Xcode can still build the app, but without the iPhone
Duo layout: an opened iPhone Duo then shows Ozen as a window in the middle
of the screen. To build it yourself on a Mac with Xcode 27.1:

```bash
brew install xcodegen
xcodegen generate
xcrun simctl list devices available   # pick an iPhone simulator's name
xcodebuild -project Ozen.xcodeproj -scheme Ozen -destination "platform=iOS Simulator,name=<that name>" test
```

The Android app needs Java 21 and the Android SDK, plus the NDK for
whisper.cpp:

```bash
cd android
./gradlew :core:test            # the portable core, on the JVM, no emulator
./gradlew :app:assembleDebug    # the debug APK
```
