# How Ozen is tested

Ozen is available for iPhone and iPad on the [App Store](https://apps.apple.com/app/id6821325968).
The [latest GitHub release](https://github.com/arbelonson-source/ozen/releases/latest)
includes `Ozen.apk` for [Android](../README.md#installing-on-android) and an unsigned
`Ozen.ipa` for iPhone and iPad. The source here can be newer than your
download. For example, sharing a saved conversation as an `.srt` subtitle
file was added to the source after [build 129](https://github.com/arbelonson-source/ozen/releases/tag/v0.4.129).

The published Android [build 129](https://github.com/arbelonson-source/ozen/releases/tag/v0.4.129)
can close at startup. [Read the installation advice](install.md#android)
before updating. The [release workflow](../.github/workflows/release.yml)
now checks the packaged code and opens the signed app on an emulator,
both after an update and on a clean installation.

Automated tests check captions, alerts and History in Swift on Linux and
Kotlin on the JVM. App tests run in the iOS Simulator and an Android
emulator. Ozen has also run on a physical iPhone and iPad.
These checks cannot predict battery life or how well your phone handles
background noise.

Try a short conversation in the room where you plan to use Ozen. Check
that the intended microphone picks up speech, especially with a Bluetooth
headset, and that Ozen tells speakers apart. See the [hardware checklist](superpowers/specs/2026-09-13-ozen-live-captions-design.md#testing-strategy)
and [Hebrew model training](../README.md#training-a-model-that-hears-across-the-room).

On Android, LiteRT runs Google's [YAMNet](https://github.com/tensorflow/models/tree/master/research/audioset/yamnet)
(Apache 2.0) for sound alerts and WeSpeaker CAM++ for speaker recognition.
See the [Android design notes](design/2026-10-10-android.md).
