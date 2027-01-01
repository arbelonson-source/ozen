# How Ozen is tested

Ozen is available for iPhone and iPad on the [App Store](https://apps.apple.com/app/id6821325968).
The [latest GitHub release](https://github.com/arbelonson-source/ozen/releases/latest)
includes `Ozen.apk` for [Android](../README.md#installing-on-android) and an unsigned
`Ozen.ipa` for iPhone and iPad. [Release v0.4.132](https://github.com/arbelonson-source/ozen/releases/tag/v0.4.132)
was released on 1 January 2027. It pairs Android 0.4.132 with iOS 0.4.3 (132). [Ozen 0.4.3](release-notes/0.4.3.md) is also on TestFlight.
Apple released
[iPhone and iPad version 0.4.1](release-notes/0.4.1.md) on 29 December 2026.
Its build number in **Settings → About → Version** is 130.15.1.
If you installed Ozen from the App Store, update it there.

Android [build 129](https://github.com/arbelonson-source/ozen/releases/tag/v0.4.129)
can close at startup. [Update it in place](install.md#android). **Do not
uninstall Ozen or clear its data.** The [release workflow](../.github/workflows/release.yml)
checks the packaged code and opens the signed app on an Android emulator
after an update and after a clean installation.

Automated tests check captions, alerts and History in Swift on Linux and
Kotlin on the JVM. App tests run in the iOS Simulator and an Android
emulator. Earlier builds have also run on a physical iPhone and iPad.
These checks cannot predict battery life or how well your phone handles
background noise.

Recorded voices help test [live caption filtering](getting-started.md#when-someone-reads-the-captions-aloud).
The tests check that captions and name alerts skip the reader’s voice
but respond when someone else says the same words.
The iOS Simulator tests use scripted text. Android emulator tests also
transcribe English and Hebrew recordings. Both bypass the microphone.

In **Settings → Saved speakers**, **Don't caption this person** is off by
default. Turning it on can delay captions. Ozen may still show the reader’s
words or miss a reply. If you use a home computer or cloud service for
captions, it still receives the audio.

Try a short conversation in the room where you plan to use Ozen. Check
that the intended microphone picks up speech, especially with a Bluetooth
headset, and that Ozen tells speakers apart. See the [hardware checklist](superpowers/specs/2026-09-13-ozen-live-captions-design.md#testing-strategy)
and [Hebrew model training](../README.md#training-a-model-that-hears-across-the-room).

On Android, LiteRT runs Google's [YAMNet](https://github.com/tensorflow/models/tree/master/research/audioset/yamnet)
(Apache 2.0) for sound alerts and WeSpeaker CAM++ for speaker recognition.
See the [Android design notes](design/2026-10-10-android.md).
