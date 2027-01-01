<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/banner-dark.svg">
  <img alt="Ozen: live captions for conversation, for people with hearing loss" src="docs/assets/banner-light.svg" width="100%">
</picture>

<p align="center">
  <a href="https://github.com/arbelonson-source/ozen/actions/workflows/ci.yml"><img alt="CI" src="https://img.shields.io/github/actions/workflow/status/arbelonson-source/ozen/ci.yml?branch=master&label=CI&logo=github"></a>
  <a href="https://github.com/arbelonson-source/ozen/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/arbelonson-source/ozen?label=release&color=orange"></a>
  <a href="LICENSE"><img alt="License: AGPL-3.0" src="https://img.shields.io/badge/license-AGPL--3.0-blue"></a>
  <img alt="iOS 17 or later" src="https://img.shields.io/badge/iOS-17%2B-lightgrey?logo=apple">
  <img alt="Android 8 or later" src="https://img.shields.io/badge/Android-8%2B-lightgrey?logo=android">
</p>

<p align="center"><strong>Read a conversation as it happens. Reply by voice or in large type.</strong></p>

Ozen turns nearby speech into live captions on iPhone, iPad and Android.
It started with a Hebrew-speaking family and a grandmother who wanted to
follow the conversation around the table. You can use a microphone close to
the speaker and keep the phone where you can read it.

**Free and open source.** No ads, tracking or Ozen account. Once you’ve
downloaded a speech model, you can use it offline.

| Get Ozen | What to choose |
| --- | --- |
| [iPhone and iPad](https://apps.apple.com/app/id6821325968) | Install from the App Store on iOS or iPadOS 17 or later. |
| [Android](docs/install.md#android) | Requires 64-bit Android 8 or later. [Install or update Ozen](docs/install.md#android). |
| [Optional home computer](docs/home-computer.md) | Pair a computer on your network to handle speech recognition. You can use the phone on its own. |

[Getting started](docs/getting-started.md) · [Gallery](#gallery) ·
[Privacy](docs/privacy.md) · [Troubleshooting](docs/troubleshooting.md) ·
[Build from source](#building) · [Website in English and Hebrew](https://ozen.live)

## Your first conversation

1. **Choose the language people are speaking.** You can keep the menus in
   another language. Connect to Wi-Fi for the first model download.
2. **Allow microphone access.** Ask someone to say a short sentence. If
   the words are hard to read, adjust the text size and colors in Settings.
3. **Try a reply.** Type a sentence to have the phone speak it or turn the
   screen toward the other person to show it in large letters.

Ozen saves conversations on the phone by default. On iPhone or iPad, open
**Settings → Previous conversations**. On Android, tap **History** on the
caption screen. Turn off **Save conversations** to stop saving new ones.
You can still find and delete earlier conversations there.

> [!TIP]
> For a noisy room, try placing the microphone closer to the person speaking.
> Confirm names, amounts and times with the speaker. Even confident-looking
> captions can contain mistakes.

From 0.4.3, tap the question mark beside a doubtful caption to
ask for a repeat aloud when a voice is available. If you’re setting up
Ozen for someone else, you can also [leave a number for help](docs/getting-started.md#the-caption-screen).

## How it works

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/how-it-works-dark.svg">
  <img alt="A built-in, wireless or wired microphone feeds speech to the phone. On the phone, Ozen filters out pauses, turns speech into captions and labels speakers. The phone vibrates for a name and flashes for a smoke alarm. You can also choose to send audio to a home computer or a cloud service." src="docs/assets/how-it-works-light.svg" width="100%">
</picture>

## Gallery

The first row shows two themes on Android. On iPhone, iPad and
Android, open **Settings → Display → Colors**. Choose
**Ocean** for pale text on deep blue or **Paper** for dark text on warm cream.

A glint moves across the listening symbol until the first caption appears.
The symbol stays still with **Reduce Motion** on iPhone or animations
turned off on Android.

<table>
  <tr>
    <td align="center" width="33%"><img src="docs/gallery/ocean-listening.png" width="240" alt="Ocean listening screen with an ear between teal waves, a name alert prompt and a Pause captions button"><br><sub>Ocean. Ozen is listening for the first words.</sub></td>
    <td align="center" width="33%"><img src="docs/gallery/caption-colors.png" width="240" alt="Six color samples show Today and 18:30. A check mark identifies Ocean as the selection."><br><sub>Compare words and numbers in all six color choices.</sub></td>
    <td align="center" width="33%"><img src="docs/gallery/paper-captions.png" width="240" alt="Right-to-left Hebrew captions on cream. The train leaves at 10:30 from platform 3. A green bar marks the unfinished line on the right."><br><sub>Paper. The train time and platform stand out in Hebrew.</sub></td>
  </tr>
  <tr>
    <td align="center" width="33%"><img src="docs/gallery/captions.png" width="240" alt="Large white captions on black with speaker names and a phrase highlighted in yellow"><br><sub>Choose a phrase to highlight whenever someone says it.</sub></td>
    <td align="center" width="33%"><img src="docs/gallery/captions-light.png" width="240" alt="The same conversation in dark text on a light background"><br><sub>A light theme for daytime reading.</sub></td>
    <td align="center" width="33%"><img src="docs/gallery/reply.png" width="240" alt="The reply screen: a typed sentence with a Play button and a list of quick phrases such as Could you say that again?"><br><sub>Type a reply and the phone says it aloud. Common phrases are one tap away.</sub></td>
  </tr>
  <tr>
    <td align="center"><img src="docs/gallery/big-letters.png" width="240" alt="The typed reply filling the screen in very large white letters, with Clear, Flip, Speak and Close buttons"><br><sub>Show it full screen, in letters anyone across the table can read.</sub></td>
    <td align="center"><img src="docs/gallery/settings.png" width="240" alt="Settings with a text size slider, a preview sentence, colors and a Show speaker names switch"><br><sub>Text from 20 to 64 points, with a live preview.</sub></td>
    <td align="center"><img src="docs/gallery/history.png" width="240" alt="History: saved conversations listed by time with their first line, a Starred lines entry, and a switch to stop saving"><br><sub>Past conversations are saved on the phone, and can be deleted any time.</sub></td>
  </tr>
</table>

<sub>The Paper conversation is in Hebrew. The other examples are in English.
Twelve languages are available for captions. In Settings, you can choose
the spoken language separately from the app language.</sub>

## Why this exists

At a family dinner, the best spot for a microphone can be a long way
from the best spot for a screen. The first person Ozen was built for
needed a clip-on microphone that worked with the phone, captions that
stayed still long enough to read, and a way to tell who was speaking.
Those needs still guide the design.

## What it does

| During a conversation | Afterward |
| --- | --- |
| **Read at your pace.** Scroll back while the microphone keeps listening, then jump to the newest line. | **Find a detail.** Search saved conversations or return to a line you starred. |
| **Follow different voices.** Speaker labels help you track changes. You can attach a name to a voice. | **Improve familiar words.** Save a spelling correction for a name the recognizer often gets wrong. |
| **Choose how to reply.** Use a saved phrase, speak typed text aloud or show it across the screen. | **Share what you choose.** Review a conversation before exporting it. |

[Explore all features](docs/features.md) · [Identify a speaker](docs/features.md#voices-and-microphones) ·
[Set up alerts](docs/features.md#alerts) · [Use History](docs/features.md#history)

If someone reads captions aloud, [add the reader](docs/getting-started.md#when-someone-reads-the-captions-aloud)
in **Settings → Saved speakers**. Turn on
**Don't caption this person** under their name. It’s off by default.

Ozen skips live captions for speech it matches to that voice, including
replies. Captions can take a few seconds longer, and Ozen can confuse
voices. If you use a home computer or cloud service for captions, it
still receives the audio.

### Twelve languages

Choose from Hebrew, English, Arabic, Russian, Amharic, French,
Spanish, Ukrainian, German, Portuguese, Simplified Chinese and Hindi.
You can read the menus in one language and caption speech in another.
[See how the models compare](docs/android-wer-fleurs.md).

## Privacy

With a downloaded model, the phone can write captions offline.
If you choose a home computer or a cloud service, the audio goes there
for transcription. [What Ozen stores, shares and deletes](docs/privacy.md)
covers conversations, voice profiles, backups and notifications.

## Installing on Android

**Android build 129 can close at startup.** [Build 132](https://github.com/arbelonson-source/ozen/releases/tag/v0.4.132)
includes the fix. If you installed Ozen from GitHub, download
`Ozen.apk` under **Assets** and [install it over your existing copy](docs/install.md#android).
If you installed from a store, update through that store. Keep the app
and its data. Uninstalling or clearing storage can erase conversations,
saved voices and settings.

## Installing on a phone without a Mac

If you installed Ozen from the [App Store](https://apps.apple.com/app/id6821325968),
update it there. For the GitHub version, [sign and install `Ozen.ipa` from Linux](docs/install.md#iphone-or-ipad-without-a-mac).
A copy signed with a free Apple ID usually needs weekly renewal.

## Status

[Ozen 0.4.1](https://apps.apple.com/app/id6821325968) is on the App Store for iPhone and iPad.
The latest GitHub release, [build 132](https://github.com/arbelonson-source/ozen/releases/tag/v0.4.132),
includes Ozen 0.4.3 for iPhone and iPad and 0.4.132 for Android.
Ozen 0.4.3 is also on TestFlight.

[What changed in 0.4.3](docs/release-notes/0.4.3.md) ·
[Latest release](https://github.com/arbelonson-source/ozen/releases/latest) ·
[What we’ve tested](docs/status.md)

## Home computer requirements

A home computer can run a larger speech model for your phone.
[Check the hardware and speed measurements](docs/home-computer-requirements.md)
before you [set it up and pair your phone](docs/home-computer.md).

## Training a model that hears across the room

[Read about the Hebrew model](docs/training.md), the noisy rooms it was trained for
and the recordings used to test it.

## Building

Start with the [build guide](docs/building.md) and [contribution guide](CONTRIBUTING.md).

### Swift core on Linux

[Run the portable Swift tests](docs/building.md#swift-core-on-linux).

### iPhone and iPad app

[Generate the Xcode project and run it on a simulator](docs/building.md#iphone-and-ipad-app).

### Android app

[Build a debug APK](docs/building.md#android-app).

## Repo layout

[Find the apps, shared logic, server and training tools](docs/building.md#repo-layout).
Please [report security problems privately](SECURITY.md).

## Support Ozen

Using Ozen, reporting a problem or telling someone about it helps.
[Donations are optional](docs/donate.md). The app is free.

## In the press

[Read the story of Ozen’s first users and the Hebrew model](docs/thanks.md#in-the-press).

## Supporters

[Meet the people and organizations who helped](docs/thanks.md#supporters).

## License

Open **Open source licenses** at the end of About in Settings, or read
the notices for [iPhone and iPad](notices/ios/THIRD-PARTY-NOTICES.txt),
[Android](notices/android/THIRD-PARTY-NOTICES.txt) and the
[home server](notices/server/THIRD-PARTY-NOTICES.txt).

GNU Affero General Public License v3.0 — see [LICENSE](LICENSE).

Ozen is free software, and every copy has to stay free: anyone who shares
the app, a changed version of it, or runs a changed home-computer server for
other people must pass on the full source code under the same license. Code
taken from an earlier version before 2026-09-28 was under MIT; everything from
then on is AGPL-3.0.

<p align="center"><img src="docs/assets/icon.png" width="44" alt=""><br>Made by Arbel.</p>
