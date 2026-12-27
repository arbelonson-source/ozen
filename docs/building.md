# Build Ozen yourself

Ozen was first developed without a Mac. You can still build and test its
portable Swift code on Linux. Choose the part you want to work on and
start each set of commands in the repository root.

## Swift core on Linux

On Linux, [Package.swift](../Package.swift) builds only OzenKit and its tests.
The [CI workflow](../.github/workflows/ci.yml) uses Swift 6.1.3.

```bash
swift build && swift test
```

## iPhone and iPad app

The full app uses iOS audio APIs, so run its tests in an iOS Simulator
on a Mac. Use Xcode 27.1 to match CI and [release builds](../.github/workflows/release.yml).
Swift compilers before 6.4 omit the [iPhone Duo layout](../App/Ozen/Views/FoldSplitReader.swift).

Install XcodeGen with Homebrew, generate the project, and list the available
simulators.

```bash
brew install xcodegen
xcodegen generate
xcrun simctl list devices available
```

Replace `<UDID>` with the identifier in parentheses beside an iPhone
running an iOS version your Xcode supports. The identifier distinguishes
simulators with the same name.

```bash
xcodebuild -project Ozen.xcodeproj -scheme Ozen \
  -destination "platform=iOS Simulator,id=<UDID>" test
```

The `Ozen` scheme runs unit tests for the app, OzenKit and OzenPlatform.
The [UI tests](../.github/workflows/ui-screenshots.yml) use the `OzenUITests` scheme.

## Android app

Use JDK 21 and the Android SDK. [The app's build file](../android/app/build.gradle.kts)
specifies SDK platform 37.2, NDK 30.0.16248370 and CMake 4.1.2.
The native build downloads whisper.cpp and uses the `patch` command to
apply Ozen's changes.

```bash
cd android
./gradlew :core:test :app:testDebugUnitTest :app:assembleDebug
```

Both test suites run on the JVM without an emulator. The debug APK is
`android/app/build/outputs/apk/debug/app-debug.apk` relative to the repository
root. For tests on a phone or emulator, see [CONTRIBUTING.md](../CONTRIBUTING.md#check-your-change).


## Repo layout

When you change how captions or alerts work, update both the [Swift core](../Sources/OzenKit/)
and the [Kotlin core](../android/core/). Both test suites read examples from
[`Tests/Fixtures/`](../Tests/Fixtures/), so you can check the same case on both platforms.

| What you want to work on | Where to start |
| --- | --- |
| iPhone and iPad | [`App/Ozen/`](../App/Ozen/) contains the SwiftUI screens. [`Sources/OzenPlatform/`](../Sources/OzenPlatform/) connects the app to Apple’s audio and speech frameworks and WhisperKit. |
| Lock Screen captions and Control Center | [`App/OzenWidget/`](../App/OzenWidget/) contains the extension. [`App/Shared/`](../App/Shared/) holds code it shares with the app. |
| Apple builds and tests | [`Package.swift`](../Package.swift) defines the Swift libraries and [their tests](../Tests/). The Swift core runs on Linux. XcodeGen reads [`project.yml`](../project.yml) to create the app project with [app tests](../App/OzenTests/) and [UI tests](../App/OzenUITests/). |
| Android | [`android/app/`](../android/app/) contains the screens, microphone, background service and whisper.cpp integration. Run [core tests](../android/core/src/test/) on the JVM and [device tests](../android/app/src/androidTest/) on a phone or emulator. |
| Translations | Edit Hebrew and English in the source code. Both apps use [`Translations.json`](../Sources/OzenKit/Resources/Translations.json) for the other languages. |
| Home computer | [`server/`](../server/) contains the Python server, pairing page and setup scripts. |
| Speech model | [`training/`](../training/) contains tools to train and evaluate the model for speech heard across a room. |
| Checks and releases | [`scripts/ci-local.sh`](../scripts/ci-local.sh) runs the portable checks. See the [model release scripts](../scripts/model-release/) and [GitHub workflows](../.github/workflows/) for automated checks and releases. |
| Documentation | [`docs/`]() contains user guides, [original design notes](superpowers/specs/) and [later design decisions](design/). |

Read [CONTRIBUTING.md](../CONTRIBUTING.md) before sending a change.
Report security problems privately as described in [SECURITY.md](../SECURITY.md).
