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

Start in the repository root. For local checks on Linux, follow the
[build guide](docs/building.md) for Swift and Android. The CI jobs use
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
addresses. It tests the CI scripts, runs the Swift core, Python and Android
unit tests, then builds and checks the debug APK.

When a release dependency or bundled model changes, check its source and
license, update [the inventory](scripts/licenses/inventory.txt) and the
[terms for review](docs/license-review.md), then run
`python3 scripts/third-party-notices.py --write`. The script reads the
Android release libraries with Gradle. Review and commit the generated
[notices](notices/THIRD-PARTY-NOTICES.txt). Local checks regenerate the
text in memory and fail if it differs.

[Main CI](.github/workflows/ci.yml) also runs Android lint, builds and checks
the release APK and compiles the Android device tests. The device tests,
iOS build and [home computer setup tests](#what-runs-on-github) run separately.

### Android device tests

Start an emulator or connect a test phone without personal Ozen data.
The [device tests](android/app/src/androidTest/) change app settings.
From the repository root, run the following commands.

```bash
cd android
./gradlew :app:connectedDebugAndroidTest
```

On GitHub, the [Android device tests](.github/workflows/android-device-tests.yml)
workflow runs the `all` selection every night. For a manual run in **Actions**,
use the `classes` field.

| Enter | Tests selected |
| --- | --- |
| Leave blank | A short smoke test suite |
| `all` | The nightly selection, which [excludes](scripts/device-tests/run-instrument.sh) the screen tour and runs selected `whisper` tests |
| `com.arbelonson.ozen.DiagnosticsScreenDeviceTest` | One class. Separate multiple classes or `Class#method` entries with commas. Use fully qualified class names. |
| `com.arbelonson.ozen.StartupWaitDeviceTest` | Startup timing. Enter this class alone so the runner can prepare the app before launch. |
| `com.arbelonson.ozen.StrictModeSessionDeviceTest#tenMinutesOfUseBreaksNoNewStrictModeRule` | The ten-minute StrictMode check. Select the method explicitly. |

The `all` selection runs startup alone, then checks model cancellation, CPU
loading and Hebrew recognition before the general suite. Use `required` to
run just these four tests. A missing or skipped result fails either selection.
The ten-minute StrictMode check still needs an explicit selection.
Even on a green run, look for skipped tests in **Count the tests that ran**.
The [result check](scripts/device-tests/count-tests.py) fails if any test
fails or stays unfinished, or if all tests are skipped. Each named class
or method must also have at least one completed test that was not skipped.

Nightly runs and manual runs with a nonempty selection prepare the Base,
Small and Hebrew models and a [Hebrew reading](scripts/device-test-reading/).
The runner links `files/device-test/model.bin` to the Hebrew model in `files/`.
The required recognition check needs the recording. Speed and accuracy
benchmarks stay separate.
The separate [Nightly guards](.github/workflows/android-wer-nightly.yml)
workflow runs `whisper.WerBaselineDeviceTest#ozen` to measure Hebrew accuracy.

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
- The [iOS Simulator job](scripts/iphone-job-plan.sh) runs on branches whose
  changes since `master` affect the Apple build or tests. Temporary `gate-*`
  branches skip it. A push to `master` can reuse a passing result for the
  same commit. The nightly run includes slower suites.
  See [building for iPhone and iPad](docs/building.md#iphone-and-ipad-app)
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
