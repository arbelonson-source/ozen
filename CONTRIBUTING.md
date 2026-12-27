# Contributing to Ozen

Ozen gives live captions and sound alerts to deaf and hard-of-hearing people.
Thank you for helping. A few things keep it working for the people who rely on it.

## Before you start

- Report vulnerabilities privately through [SECURITY.md](SECURITY.md). Keep
  security reports out of public issues.
- For other changes bigger than a small fix, [open an issue](https://github.com/arbelonson-source/ozen/issues)
  first so we can agree on the approach.
- Ozen is licensed under [AGPL-3.0](LICENSE). A pull request is published
  under the same license. There is no contributor agreement to sign.

## Check your change

### Local checks

Start in the repository root. For the portable checks on Linux, follow the
[build guide](README.md#building) for Swift and Android. The CI jobs use
Swift 6.1.3, JDK 21 and Python 3.12. Install the Android SDK, NDK and CMake
versions in the guide, plus `patch`, `unzip` and `jq`. On Ubuntu, run
`sudo apt install patch unzip jq` to install those three tools.

In Bash, create a Python environment for the checks. The server tests
simulate the speech engine, so you can leave out `faster-whisper`.

```bash
python3.12 -m venv "$HOME/.venvs/ozen-checks"
source "$HOME/.venvs/ozen-checks/bin/activate"
python -m pip install -r <(grep -v '^faster-whisper' server/requirements.txt)
scripts/ci-local.sh
```

[The script](scripts/ci-local.sh) checks translations, Siri phrases, quoted
app text, conflict markers, pinned libraries and accidental pairing codes or
addresses. It runs the Swift, Python and Android unit tests, then builds
and checks the debug APK. Device tests run separately.

### Android device tests

Start an emulator or connect a test phone without personal Ozen data.
The [device tests](android/app/src/androidTest/) change app settings.
From the repository root, run the following commands.

```bash
cd android
./gradlew :app:connectedDebugAndroidTest
```

On GitHub, the [Android device tests](.github/workflows/android-device-tests.yml)
workflow runs nightly. For a manual run in **Actions**, use the `classes` field.

| Enter | Tests selected |
| --- | --- |
| Leave blank | A short smoke test suite |
| `all` | The nightly selection, which [excludes](scripts/device-tests/run-instrument.sh) the `whisper` and `tour` packages |
| `com.arbelonson.ozen.DiagnosticsScreenDeviceTest` | One class. Use commas for multiple classes or `Class#method` with a fully qualified class name for individual tests. |

Nightly runs and manual runs with a nonempty selection prepare the Base,
Small and Hebrew models and a [Hebrew reading](scripts/device-test-reading/).
If the recording is unavailable, the tests that need it are skipped.

### Capture the Android tablet layout

Use a dedicated emulator with no personal data. The screen tour changes
the display size and density and resets both when it finishes. Selecting
the class alone skips the tour. From the repository root, run it with the
Hebrew tablet layout and copy the screenshots and `overlaps.txt` to your
computer.

```bash
cd android
./gradlew :app:installDebug :app:installDebugAndroidTest
adb shell am instrument -w -e tour 1 -e configs he-tablet \
  -e class com.arbelonson.ozen.tour.ScreenTourDeviceTest \
  com.arbelonson.ozen.test/com.arbelonson.ozen.OzenTestRunner
adb pull /sdcard/Android/data/com.arbelonson.ozen/files/tour ./tablet-tour
```

For other layouts, see the [screen tour configurations](android/app/src/androidTest/kotlin/com/arbelonson/ozen/tour/ScreenTourDeviceTest.kt).

### What runs on GitHub

- [Main CI](.github/workflows/ci.yml) runs on branch pushes in this repository.
  Changes limited to Markdown, `docs/` or `LICENSE` skip main CI but still get
  [text checks](.github/workflows/text-checks.yml). Both workflows skip
  `release/verified-*` branches.
- Main CI runs the iOS Simulator job on `master` and on branches whose changes
  since `master` affect the Apple build or tests. The nightly run includes
  slower suites. See [building for iPhone and iPad](README.md#iphone-and-ipad-app)
  and the separate [UI test workflow](.github/workflows/ui-screenshots.yml).
- A pull request from a fork needs a maintainer to push the branch here for
  main CI. The [Linux](.github/workflows/linux-setup.yml) and
  [Windows](.github/workflows/windows-setup.yml) setup workflows also run
  directly on pull requests that touch the files they list.

## How changes are written

- **Both phones together.** Most of Ozen is written in both Swift
  (`Sources/OzenKit`, `App/`) and Kotlin (`android/core`, `android/app`). A
  change to how captions, alerts, History or settings behave goes to both in
  the same pull request, with tests on both. Test cases in `Tests/Fixtures` are
  read by both test suites to catch differences in behavior.
- **Test first.** Write a test that fails without the change, then make it
  pass. Say in the pull request how you saw it fail. Never weaken an
  existing test to make it pass.
- **Comments.** A file of 100 lines or fewer has no comments. In longer files,
  a comment explains why the code takes that approach.
- **Words on the screen** are written in the code as `tr("Hebrew", "English")`.
  The other languages are in `Sources/OzenKit/Resources/Translations.json`, and
  `scripts/check-translations.py` checks that every text has all of them.
  Use natural, gender-neutral Hebrew with plural commands or impersonal
  phrasing. For iOS system text, check the [shared strings](App/Shared/Localizable.xcstrings),
  [Siri phrases](App/Ozen/AppShortcuts.xcstrings) and [permission prompts](App/Ozen/InfoPlist.xcstrings).
- **Docs that quote the app** must match its wording exactly
  (`scripts/check-doc-quotes.py`).
- **No real values.** No real pairing codes, tailnet names or keys anywhere,
  tests included (`scripts/check-no-real-values.py`).
- **Accessibility is the product.** Every screen has to work with VoiceOver
  and TalkBack, with braille displays, and at the largest text sizes.
  [Review guidance](.coderabbit.yaml) also covers right-to-left layouts,
  contrast, reduced motion and Android touch targets of at least 48 dp.

## AI tools

Changes written with AI tools are welcome. Say so in the pull request, name the
tool and the model, and check the change yourself. You answer for it as if you
had written it.

## Pull requests

- One topic per pull request.
- A title that says what changes for the person using the app.
- A description that says why, what changed, and how it was checked.
