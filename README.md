<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/banner-dark.svg">
  <img alt="Ozen: live captions for conversation, for people with hearing loss" src="docs/assets/banner-light.svg" width="100%">
</picture>

<h3 align="center">Live captions for people who are deaf or hard of hearing.<br>On the phone, private, and built to be read all evening.</h3>

<p align="center">
  <a href="https://github.com/arbelonson-source/ozen/actions/workflows/ci.yml"><img alt="CI status" src="https://img.shields.io/github/actions/workflow/status/arbelonson-source/ozen/ci.yml?branch=master&label=CI&logo=github&style=flat-square"></a>
  <a href="https://github.com/arbelonson-source/ozen/actions/workflows/text-checks.yml"><img alt="Text checks status" src="https://img.shields.io/github/actions/workflow/status/arbelonson-source/ozen/text-checks.yml?branch=master&label=text%20checks&style=flat-square"></a>
  <a href="https://github.com/arbelonson-source/ozen/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/arbelonson-source/ozen?label=release&color=orange&style=flat-square"></a>
  <a href="LICENSE"><img alt="Licence: AGPL-3.0" src="https://img.shields.io/badge/licence-AGPL--3.0-blue?style=flat-square"></a>
  <img alt="iPhone and iPad, iOS 17 or later" src="https://img.shields.io/badge/iOS-17%2B-lightgrey?style=flat-square&logo=apple">
  <img alt="Android 8 or later" src="https://img.shields.io/badge/Android-8%2B-lightgrey?style=flat-square&logo=android">
  <img alt="12 languages" src="https://img.shields.io/badge/languages-12-informational?style=flat-square">
</p>

<p align="center">
  <a href="https://apps.apple.com/app/id6821325968"><b>App Store</b></a> ·
  <a href="https://github.com/arbelonson-source/ozen/releases/latest"><b>Android APK</b></a> ·
  <a href="https://ozen.live">Website</a> ·
  <a href="docs/getting-started.md">Getting started</a> ·
  <a href="docs/troubleshooting.md">Help</a> ·
  <a href="docs/features.md">Everything it does</a>
</p>

<p align="center">
  <img src="docs/assets/hero.png" width="720" alt="Three phones showing Ozen: captions on a light background, the same conversation on black with a phrase you asked to hear about highlighted in yellow, and a typed reply in very large letters">
</p>

Ozen (the word means "ear") turns what the people around you say into large,
steady captions on your phone, as they speak. It was built for one
grandmother with hearing loss, who found the transcription apps she tried
either unreliable with external microphones or too shallow to trust. It is
free, has no ads and no account, and its source code is open (AGPL-3.0).
It is made first for Hebrew conversation and also writes eleven other
languages.

## What it does

### Captions
- **Words that hold still.** Text settles in place once it is stable instead
  of jumping around, and a name shows who is talking.
- **Made for reading all evening.** Text from 20 to 64 points, three colour
  schemes, and numbers (a time, how many pills, a phone number) in a heavier
  weight and a second colour.
- **Any microphone.** The phone's own, Bluetooth, wired or USB-C, picked up
  again when it reconnects.
- **Talk back.** Type a reply and the phone says it aloud, or shows it in
  huge letters across the table.
- **History.** Conversations are saved on the phone, searchable and
  shareable, with the important lines starred. A voice note or a recorded
  lecture can be turned into text.
- **Faster start** *(next version)*. Captions begin while the speech model is
  still downloading.

### Sound alerts
- **Your name, or any word you choose,** buzzes the phone and lights up the
  line, including Hebrew names with their attached prefixes.
- **The doorbell, a knock, a crying baby, a smoke alarm** and about 45 more
  sounds show a banner and a different buzz each. Alarms flash the edge of
  the screen. With the phone locked or in a pocket they arrive as a
  notification.
- **Smoke alarms** are recognised by their three-beep pattern. Every night,
  automated checks replay real alarm recordings through both phones.
  Carbon monoxide alarms join them in the *next version*. Ozen is a second
  pair of ears, never a replacement for a real alarm: it can miss one under
  noise.

### Privacy
- No account, no analytics, no tracking. With the phone's own model the
  sound and the words never leave the phone.
- Sound leaves the phone only if you choose a cloud service or your own home
  computer. See [Privacy](#privacy-in-plain-words).

### Twelve languages
- Buttons and settings in twelve languages, and captions in the language the
  people around you speak. See [Languages](#languages).

### Accessibility
- Large text, dark, light and yellow-on-black themes, right-to-left layout for
  Hebrew and Arabic, and a steady glow instead of flashing with Reduce Motion.
- VoiceOver (iPhone) and TalkBack (Android) read the captions line by line, and
  VoiceOver reads alerts the moment they happen. *Next version:* each line is
  read in its own language, and a keyboard on an iPad can close Settings with
  Esc.
- Screens are also tested at the largest text size.

### Home computer (optional)
- A Windows or Linux PC with an NVIDIA graphics card can write the captions
  instead of the phone, paired with a QR code. If it stops, the phone carries
  on with its own model once a backup is downloaded. See [Captions from a computer at home](docs/home-computer.md).

## A look at it

<table>
  <tr>
    <td align="center" width="33%"><img src="docs/gallery/captions.png" width="240" alt="The caption screen: large white captions on black, each line labeled with who said it; a line holding a phrase you asked to be told about is highlighted in yellow"><br><sub>Live captions, with who said each line.</sub></td>
    <td align="center" width="33%"><img src="docs/gallery/captions-light.png" width="240" alt="The same conversation in dark text on a light background"><br><sub>A light theme for daytime.</sub></td>
    <td align="center" width="33%"><img src="docs/gallery/reply.png" width="240" alt="The reply screen: a typed sentence with a Play button and a list of quick phrases such as Could you say that again?"><br><sub>Type a reply and the phone says it aloud.</sub></td>
  </tr>
  <tr>
    <td align="center"><img src="docs/gallery/big-letters.png" width="240" alt="The typed reply filling the screen in very large white letters, with Clear, Flip, Speak and Close buttons"><br><sub>Or show it in letters anyone can read.</sub></td>
    <td align="center"><img src="docs/gallery/settings.png" width="240" alt="Settings: a text size slider with a live preview sentence, colors, and plain switches such as Show speaker names"><br><sub>Settings in plain words.</sub></td>
    <td align="center"><img src="docs/gallery/history.png" width="240" alt="History: saved conversations listed by time with their first line, a Starred lines entry, and a switch to stop saving"><br><sub>Past conversations stay on the phone.</sub></td>
  </tr>
</table>

How it fits together: the microphone feeds the phone, the phone writes the words and tells the voices apart, and the screen shows them. A home computer and cloud captions are optional extras.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/how-it-works-dark.svg">
  <img alt="How Ozen works: a microphone feeds the phone, which skips sounds with no voice, writes the words with a speech model on the phone and tells voices apart, then shows big, steady captions with who is speaking, a buzz for your name and a flash for the smoke alarm. A home computer and cloud captions are optional. Nothing leaves the phone unless you choose to send it." src="docs/assets/how-it-works-light.svg" width="100%">
</picture>

## Get Ozen

| Device | How |
|---|---|
| **iPhone and iPad** (iOS 17 or later) | Free from the [App Store](https://apps.apple.com/app/id6821325968) |
| **Android** (8 or later, 64-bit) | Download `Ozen.apk` from the [latest release](https://github.com/arbelonson-source/ozen/releases/latest) and open it. Ozen is not in Google Play |
| **iPhone without a Mac** | An unsigned `Ozen.ipa` is in each release: [sideloading guide](docs/sideloading-from-linux.md) |
| **Home computer** | `Ozen-Home-Setup.cmd` (Windows) in each release, or `server/setup.sh` on Linux: [setup guide](docs/home-computer.md) |

Step by step: [Install Ozen](docs/install.md) and [Getting started](docs/getting-started.md).
The first time captions start, Ozen downloads a speech model (the recommended
one is about 570 MB on Android and 820 MB on iPhone) over Wi-Fi, then works
without the internet.

> [!NOTE]
> The latest released version is 0.4.0. Items marked *next version* are on
> the main branch and in the [0.4.1 notes](docs/release-notes/0.4.1.md), but
> not in the stores yet. The Android app is newer than the iPhone app and is
> still getting fixes: if something looks wrong,
> [open an issue](https://github.com/arbelonson-source/ozen/issues).

## Privacy in plain words

- With the phone's own model, the sound is turned into words on the phone.
  Ozen has no account, no analytics and sends nothing to the people who made
  it.
- Sound leaves the phone only if **you** turn on cloud captions (with your own
  key), a home computer you own, or Apple's servers for Apple's engine. All
  three are off until you set them up.
- The speech model is downloaded once, from GitHub or Hugging Face, which can
  see the phone's internet address.
- Conversations, names and settings stay on the phone and can be deleted from
  inside the app. A diagnostics report is sent only when you choose to.

The full list, with where each thing is kept and for how long:
[Where your words go](docs/privacy.md). Cloud services:
[which one?](docs/cloud-services.md)

## Languages

Twelve: Hebrew, English, Arabic, Russian, Amharic, French, Spanish, Ukrainian,
German, Portuguese, Chinese (Simplified) and Hindi. The buttons follow the
phone's language, and the captions are in the language you pick for the people
around you (Hebrew unless you change it). Hebrew has Ozen's own speech model;
the other eleven use a general one. Amharic captions are often wrong, and the
smallest models write Hindi badly, so Ozen says so instead of hiding it. How
each language measured: [Android, eleven languages](docs/android-wer-fleurs-languages.md).

## How well it works

Measured on recorded speech, not guessed; each page says how.

- **Hebrew, 36 recorded sentences:** on the main branch, about 1 word in 5 is
  wrong on the phones (iPhone 19.7%, Android 20.4%) and about 1 in 6 on the
  home computer (17.9%).
  See [iPhone](docs/iphone-wer-fleurs.md), [Android](docs/android-wer-fleurs.md),
  [home computer](docs/home-computer-wer.md) and
  [what the wrong words are](docs/hebrew-errors-2026-12.md).
- **A model that hears across a room:** [how it was trained](docs/training.md).
- **Home computer speed by graphics card:** [requirements and timings](docs/home-computer-requirements.md),
  [a two-hour soak test](docs/home-computer-soak.md).
- **Alarms:** [what the smoke alarm detector hears and misses](docs/sound-alerts-measurement.md).
- **Battery on Android:** [CPU use, 0.4.0 against main](docs/android-battery-cpu.md).
- **What is built and how it is checked:** [status](docs/status.md).

## Build it yourself

```bash
swift build && swift test                              # the shared Swift core, on Linux too
cd android && ./gradlew :core:test :app:assembleDebug  # the Android app
```

The iPhone app builds with Xcode 27.1 and XcodeGen. What is where, and every
step: [Build Ozen yourself](docs/building.md).

## Help and support

- New to Ozen? [Getting started](docs/getting-started.md) follows the first launch.
- Something looks wrong? [Troubleshooting](docs/troubleshooting.md) explains each
  message on the status button and how to send a diagnostics report.
- A bug or an idea: [open an issue](https://github.com/arbelonson-source/ozen/issues).
  Security problems: [SECURITY.md](SECURITY.md).

## Contributing

Open an issue first for anything bigger than a small fix, then follow
[CONTRIBUTING.md](CONTRIBUTING.md); `scripts/ci-local.sh` runs the same checks as
CI. Pull requests are published under the same licence, and there is no
contributor agreement to sign.

## Support Ozen

Ozen is free and will stay free. Donating is entirely optional; using Ozen and
telling others about it already helps. [Ways to donate](docs/donate.md).

## Thanks

Companies that gave Ozen free plans or credits, and the press, are on the
[thanks page](docs/thanks.md): code reviews by CodeAnt and CodeRabbit, security
scanning by Snyk, GPU training credits from GarageFarm.NET, and more.

## Licence

GNU Affero General Public License v3.0, see [LICENSE](LICENSE). Ozen is free
software, and every copy has to stay free: anyone who shares the app, a
changed version of it, or runs a changed home-computer server for other people
must pass on the full source code under the same licence. Code from before
2026-09-28 was under MIT; everything from then on is AGPL-3.0.

<p align="center"><img src="docs/assets/icon.png" width="44" alt=""><br>Made by Arbel.</p>
