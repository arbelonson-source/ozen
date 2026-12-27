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
| [Android](https://github.com/arbelonson-source/ozen/releases/latest) | Download `Ozen.apk` for a 64-bit device running Android 8 or later. [Installation steps](#installing-on-android) |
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

## How it works

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/how-it-works-dark.svg">
  <img alt="A built-in, wireless or wired microphone feeds speech to the phone. On the phone, Ozen filters out pauses, turns speech into captions and labels speakers. The phone vibrates for a name and flashes for a smoke alarm. You can also choose to send audio to a home computer or a cloud service." src="docs/assets/how-it-works-light.svg" width="100%">
</picture>

## Gallery

**Android preview.** The first row shows two themes in development for
iPhone and Android. Build 129 doesn’t include **Ocean** (pale text on
deep blue) or **Paper** (dark text on warm cream).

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

### Everything it does

Open a section for instructions and limits. Items marked **in development**
describe changes in the source that may be newer than the
[latest download](https://github.com/arbelonson-source/ozen/releases/latest).

<details>
<summary><img src="docs/assets/icons/captions.svg" width="24" align="absmiddle" alt=""> <b>Captions</b> · Reading live conversations and choosing a speech model</summary>

**Follow a conversation**

- Words appear as people speak. The last line can change as Ozen hears
  more. A question mark flags a line the model is unsure about, and
  dots can mark individual words. Check important details with the speaker
  even when nothing is marked.
- Scroll up to reread without pausing. Tap **To the last line** to catch
  up. As people keep talking, that button shows a count like **3 new
  lines**. Ozen normally keeps the newest 300 lines on screen. For older
  lines, open [History](docs/getting-started.md#history) if saving is on.
- Turn on **Show speaker names** to see who starts each turn.
- Turn on **Screen doesn’t turn off while listening** to keep the screen
  awake. On battery the phone locks as usual after a quarter hour with
  nothing said, but on a charger it stays on.
- With VoiceOver or TalkBack, Ozen can read each finished line aloud in
  its language. Turn off **VoiceOver reads new lines aloud** or **TalkBack
  reads new lines aloud** in Settings to silence those readings. Alerts
  still come through.

**Adjust the text**

- **Text size 20 to 64 points.** Spread two fingers to enlarge captions
  or pinch to shrink them. In **Settings → Display**, preview the size and
  try **Bold text**. Under **Colors**, choose white or yellow on black,
  black on white, or **Match the phone (light or dark)**.
- **Bold numbers** makes times, quantities and phone numbers stand out.
  With **Yellow on black**, white boxes surround numbers in finished lines.
  [See which languages also highlight numbers written as words](docs/getting-started.md#numbers-stand-out).
- **In development.** Use **Settings sections** to jump to **Display**
  from the list icon at the top on iPhone or the bottom bar on Android.
  [Ocean and Paper](#gallery) join the color previews. At large text sizes,
  the choices stack. A thin bar marks the unfinished line.

**Choose a speech model**

- Download a model over Wi-Fi to caption offline. In **Settings**, choose
  **Model** under **Whisper** on iPhone or **Speech model on the phone**
  on Android. Compare download sizes and check whether the model can keep
  up. Phone models often miss words in Amharic and Hindi.
- The iPhone catalog lists eleven models from 76 MB to 3 GB. The
  recommended Hebrew model, Ozen Turbo Hebrew, is compressed to 8 bits
  (819 MB).
- Ozen Turbo Hebrew builds on
  [ivrit.ai's Hebrew Whisper](https://huggingface.co/ivrit-ai/whisper-large-v3-turbo)
  (Apache-2.0), with further training on speech in noisy rooms.
  Ozen [packages the model](scripts/model-release/) for
  [WhisperKit](https://github.com/argmaxinc/argmax-oss-swift) on iPhone
  and whisper.cpp on Android. Apple also offers on-device speech
  recognition for some languages and iOS versions.
- To use a home computer or cloud service, first check
  [where your words go](docs/privacy.md).

</details>


<details>
<summary><img src="docs/assets/icons/mic.svg" width="24" align="absmiddle" alt=""> <b>Voices and microphones</b> · Choose a microphone, name speakers and fix words</summary>

**Choose a microphone.** Put the phone near the person speaking or connect a wired or USB Audio microphone. Tap the microphone button on the captions screen and choose an input. While Ozen is listening, ask the person to speak and watch **Input level**. If a device is missing, reconnect it and tap **Refresh**.

A Bluetooth headset or hearing aid picks up sound near your ear. Ozen prefers a built-in, wired or remote microphone when available, unless you choose the headset or hearing aid. Ozen tries to resume after calls and switch back when your preferred microphone reconnects. If the phone refuses a switch, check the warning in the microphone list.

**Name a speaker.** Ozen numbers unfamiliar voices from 1 in each conversation. It can mistake one person for several, especially across a room. Press and hold a finished caption and choose **Who is speaking?** to give a voice a name.

Under **Settings → Saved speakers**, tap **Add speaker** to record 30 seconds. Try three or four samples under the same name in different rooms. Ozen keeps a separate voiceprint on the phone for each recording and discards the sample audio. It uses the closest matching voice, so a similar voice can still get the wrong name. Renaming a speaker updates saved conversations too.

In [three recorded English meetings](https://github.com/arbelonson-source/ozen/pull/1184) from the AMI corpus, the Android app assigned 93.7% of the 1.5-second speech samples to the right person. It showed five to seven voices in each meeting of four people. Results can differ with other speakers, languages and microphones.

**Does someone read the captions aloud?** A [switch for individual speakers](docs/getting-started.md#when-someone-reads-the-captions-aloud) is in development to help stop their words coming back as another caption. Build 129 doesn’t include it.

**Help with spelling.** Add names, places or medicines under **Settings → Names and special words**. Put important entries first. On the phone, Whisper can use only the beginning of a long list. To correct a finished caption, press and hold it, choose **Fix a word** and enter the correction. Turn on **Fix it every time** to reuse it. Ozen can remember up to 100 corrections.

**If captions lag**, Ozen may offer a lighter model when you stop captioning. Choose **Switch** or **Not now**.

[WeSpeaker CAM++](https://huggingface.co/Wespeaker/wespeaker-voxceleb-campplus-LM) distinguishes voices on the phone. [Silero VAD](https://github.com/snakers4/silero-vad) helps filter out sounds without speech before Whisper runs. The iPhone uses [FluidAudio’s Core ML conversion](https://huggingface.co/FluidInference/silero-vad-coreml) (MIT).

</details>


<details>
<summary><img src="docs/assets/icons/bell.svg" width="24" align="absmiddle" alt=""> <b>Alerts</b> · names, household sounds and low battery</summary>

**Never rely on Ozen in an emergency.** It can miss sounds or give false
alerts. It isn’t a certified alarm. Keep your smoke alarms in place and
official emergency alerts turned on.

- **Important words.** Add your name under **Settings → Alerts → Important
  words**. Ozen recognizes common Hebrew prefixes, so “ve-le-Ruti” can
  match “Ruti.” Every matching line stays highlighted. With Ozen open,
  each word triggers a vibration at most once every 15 seconds. For the
  grandmother who inspired Ozen, that means three quick taps for her name.
- **Sounds at home.** Both apps can alert you to a doorbell, a knock,
  a baby crying or a smoke alarm. The iPhone list also includes
  a civil-defense siren and about 45 more sounds. You can mute individual
  sounds. Alarms take priority over other banners. The screen edges flash
  repeatedly for alarms. They signal the doorbell and a crying baby twice.
  On iPhone, Reduce Motion replaces the flashes with a steady glow.
- **Lock screen.** Allow notifications, start the test in
  [Alerts through the night](docs/troubleshooting.md#sound-alerts-at-night)
  and lock your phone. Wait for the sample alert. This tests notification
  delivery only. In the background, Ozen normally limits notifications
  to one every 30 seconds per sound or word. Critical alerts can repeat sooner.
  Focus, Do Not Disturb and battery restrictions can block alerts. A call
  can interrupt listening.
- **Battery warnings** at 20% and 10% suggest plugging in your phone
  while Ozen is listening on battery power.

**In development.** Both apps can recognize the repeating four-beep pattern
of a carbon monoxide alarm. The iPhone app also offers optional camera flashes.

</details>


<details>
<summary><img src="docs/assets/icons/lock.svg" width="24" align="absmiddle" alt=""> <b>Lock screen and coming back</b></summary>

- **Read without unlocking.** The newest two lines can include speaker
  names. Ozen uses an iPhone Live Activity or an Android notification,
  and after a quiet minute it says how long ago the last line was spoken.
  A line from before five quiet minutes never sits above a new one.
  On supported iPhones, press and hold the Dynamic Island to read more.
- **Hide private captions.** By default, the newest two lines show on the lock screen.
  Anyone looking at the phone can read them. To hide them, turn off
  **Captions on the lock screen too** under **Settings → Display** in Ozen.
- **Catch up.** After switching apps or locking your phone, tap
  **What was said meanwhile** to jump to the first line you missed.
  Being away less than 15 seconds, or missing a single line, won’t add
  a new marker. After five minutes or more with nothing said, a timestamp
  marks when speech resumes. Tap the screen to bring back hidden controls.
- **Reopen a conversation.** If your phone closes Ozen, the empty caption
  screen offers the latest saved conversation if it was still going in
  the last 20 minutes. Unsaved words may be missing.

</details>


<details>
<summary><img src="docs/assets/icons/reply.svg" width="24" align="absmiddle" alt=""> <b>Talking back</b> · speech, big letters or Siri</summary>

- **Speak a reply.** Tap **Say**, type a reply and tap **Play**, or tap a quick phrase like “Could you say that again?” Captions pause during speech and resume automatically. Replay your last reply or save it as a quick phrase. Speech needs an installed voice for that language.
- **Show a reply.** Choose **Full screen, big letters**. Tap **Flip** so someone across the table can read it, or hand them the phone to type back.
- **On iPhone**, try “Start captions in Ozen”, “Stop captions in Ozen” or “Say with Ozen” with Siri. “Write to me in Ozen” opens big letters. You can assign that shortcut to the Action button. On iOS 18 or later, add **Start captions** to Control Center or the Lock Screen.

**In development.** Playback buttons adapt to larger text above the keyboard. On iPhone, **Hide keyboard** keeps your reply and new phrase drafts.

</details>


<details>
<summary><img src="docs/assets/icons/star.svg" width="24" align="absmiddle" alt=""> <b>History</b> · Saved conversations and starred lines</summary>

Open **Settings → Previous conversations** on iPhone or iPad. On Android,
tap **History** on the caption screen.

- **Find a conversation.** Search for `dentist Tuesday`. Both words must
  appear, in either order, even on different lines. Filter by speaker, open
  a result and tap **Next match** to move between highlighted lines.
- **Check a detail.** The summary shows each speaker’s share of the words.
  Under **Numbers mentioned**, tap a time, amount or phone number to read
  the surrounding lines. Hold a line to copy or star it. **Starred lines**
  collects your stars across conversations. Shared text keeps stars and any
  warnings about lines Ozen may have misheard.
- **Choose what stays.** Turn off **Save conversations** to stop saving.
  Automatic deletion is off by default. If you turn it on, conversations
  can delete themselves after a week, a month, three months or a year.
  Ozen keeps conversations you named or starred.
  **Delete all** removes those too.
- **Transcribe a recording.** Share a voice note or video with Ozen, or
  tap **Transcribe a recording** in History. The recording stays on your
  phone. Live captions pause during transcription and usually resume
  automatically. The screen tells you if sound alerts also pause.
  Share the timed transcript as
  text or subtitles (`.srt`). History and shared text warn if Ozen
  couldn't read the end of the recording.

**In development.** Search results highlight the preview without repeating
a matching title. If nothing matches, **Show all conversations** clears
both the words and the speaker filter. You can also export subtitles
directly from a saved conversation.

</details>


<details>
<summary><img src="docs/assets/icons/shield.svg" width="24" align="absmiddle" alt=""> <b>Privacy, the home computer and the cloud</b> · what stays on your phone and what you can share</summary>

**On your phone.** Download a model for offline captions. Ozen has no
accounts, tracking or analytics. Home and cloud captions are off by default.
If Hebrew is unavailable locally, Apple’s recognizer can send audio to Apple
only with **Allow processing on Apple’s servers** turned on.

**Save conversations** is on by default in [History](docs/getting-started.md#history).
Turning it off leaves earlier conversations intact. On iPhone and iPad,
iCloud or computer backups can include transcripts, settings, names and
voice prints. They exclude problem clips,
the diagnostics journal and downloaded models. Ozen disables Android cloud
backup, but phone-to-phone transfers may copy saved conversations and settings.

Diagnostics go out only when you send them. Reports may include caption
lines from problems you marked. Sharing audio clips takes a separate tap.
See [Where your words go](docs/privacy.md).

**Your home computer.** On Windows, run `Ozen-Home-Setup.cmd` from the
latest release. For Windows or Linux with NVIDIA graphics, see
[Home computer requirements](#home-computer-requirements) and
[setup and pairing](server/README.md).

Scan the latest QR code to encrypt audio, names and the pairing code
sent to your computer over Wi-Fi. Older `ws://` connections send them
unencrypted. Away from home, Tailscale
Funnel provides a public, encrypted `wss://` address. Keep the pairing
code private. Allow about 120 MB per hour on mobile data.

The computer uses ivrit.ai’s Whisper Turbo for live Hebrew and can use
large-v3 for finished lines. It logs connection details without saving
audio or captions.

**Cloud captions.** In Settings, enter your own service key. Your provider
receives audio and can receive names and important words for spelling.
[Soniox](https://soniox.com), [Speechmatics](https://www.speechmatics.com)
and [AssemblyAI](https://www.assemblyai.com) keep a live connection open
and can receive silence and background sounds.
[Deepgram](https://deepgram.com), [OpenAI](https://openai.com),
[ElevenLabs](https://elevenlabs.io) and [Google Gemini](https://ai.google.dev)
can receive unfinished sentences repeatedly, increasing data use and cost.
[OpenRouter](https://openrouter.ai) forwards audio to Gemini.
[Groq](https://groq.com) receives completed sentences.
Check [service fees and audio policies](docs/cloud-services.md).

Ozen stores keys and pairing codes in the Apple Keychain or encrypted
Android storage, outside backups.

**If the connection drops**, a downloaded model can take over. It also
covers invalid keys or exhausted credit. Without a model, a paired computer
can cover a cloud outage. Otherwise captions may pause.
Prepare in **Settings → Home computer → Download a backup to the phone**.

If your home computer goes offline and you have no backup, captions wait.
With Ozen on screen, captions normally resume within about 15 seconds of
it answering. Sound alerts can keep listening while you wait.

On Android and in the iPhone version in development, background checks
slow down to save battery. With Ozen out of sight or the screen off, the
phone asks less often after two minutes, up to every five minutes, and
asks at once when it joins a network or Ozen is back on screen.
After about ten minutes, Android stops keeping the phone awake just to
check. With sound alerts off, Android may wait until the phone wakes and
iOS may wait until you reopen Ozen.

</details>

<details>
<summary><img src="docs/assets/icons/recover.svg" width="24" align="absmiddle" alt=""> <b>Reliability</b> · recovery, downloads and install reminders</summary>

- **If captions stop**, check the [status button](docs/troubleshooting.md#what-the-status-button-says).
  Ozen retries temporary failures, waits for calls to end and restarts a
  stalled microphone. If microphone access is off, enable it in Settings.
- **Downloading a model.** Ozen checks storage first. If needed, free the space shown
  and reopen Ozen, or choose a smaller model. Downloads normally wait for
  unmetered Wi-Fi with Low Data Mode off. Choose **Download now** to approve
  mobile data. The status button shows progress and estimates time remaining
  when possible. Interrupted downloads can resume. On iPhone, Ozen asks
  before switching models if captions would stop.
- **While waiting for Wi-Fi**, use your phone’s built-in speech recognition
  if it supports your language offline (iPhone or Android 13 and later).
  The model takes over at a pause in speech. A smaller starter model
  **in development** can caption during the first download for some
  languages, excluding Hebrew.
- **Sideloaded iPhone and iPad installs** signed with a free Apple ID
  usually expire after seven days. If Ozen can read the expiry date, it
  warns during the last two days and can schedule a daytime notification
  at least 24 hours before expiry.
  [Refresh the install](docs/sideloading-from-linux.md#refreshing)
  before it expires. App Store installs have no weekly deadline.

</details>


<details>
<summary><img src="docs/assets/icons/help.svg" width="24" align="absmiddle" alt=""> <b>Setup and help</b> · First launch, languages and diagnostics</summary>

**First launch.** [Setup](docs/getting-started.md) asks which language people
around you speak, explains any model download and asks for microphone access.
On **When you’re called**, add a name or nickname to get an alert when
someone says it.

**Twelve interface languages.** In Settings, choose **App language** and **Spoken language**
separately. You can keep the menus in English while reading Hebrew captions.
Hebrew and Arabic menus read right to left. Each caption follows its own text.

Both lists include Hebrew, English, Arabic, Russian, Amharic, French, Spanish,
Ukrainian, German, Portuguese, Simplified Chinese and Hindi.
[Translation checks](scripts/check-translations.py) cover all twelve.

Amharic captions are often wrong on phones and home computers. Phone models
also struggle with Hindi. Check important details with the speaker.

**If captions stop**, open **Settings → Diagnostics** and check the timeline
for microphone interruptions or retries. Use **Copy report** or **Send report**
to [get help](docs/troubleshooting.md). If conversation saving was on when
you tapped **Mark a problem now**, the report can include nearby caption
lines. Audio clips are shared separately.

</details>


## Installing on Android

Ozen requires 64-bit Android 8 or later.

1. On your phone, open the [latest release](https://github.com/arbelonson-source/ozen/releases/latest)
   and download `Ozen.apk` under **Assets**.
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

**Updating from GitHub.** Install the newer `Ozen.apk` over the previous
release to keep your conversations, names and settings. The
[release workflow](.github/workflows/release.yml) signs it with Ozen’s key.
If Android rejects `app-debug.apk`, keep your installed copy and use
`Ozen.apk` instead. The debug build uses a different signing key.


## Installing on a phone without a Mac

Install Ozen for free from the [App Store](https://apps.apple.com/app/id6821325968).
You’ll need iOS 17 or later on iPhone or iPadOS 17 or later on iPad.
The [setup guide](docs/getting-started.md) walks you through your first
conversation.

To install from Linux, download the unsigned `Ozen.ipa` from the
[latest release](https://github.com/arbelonson-source/ozen/releases/latest)
and follow the [sideloading guide](docs/sideloading-from-linux.md).
On iOS or iPadOS 26 and later, sign with [Impactor](https://github.com/claration/Impactor).
If you use a free Apple ID, renew the installation every seven days with
the same account.

The [troubleshooting guide](docs/troubleshooting.md) explains status
messages and how to share a diagnostics report.


## Status

Ozen is available for iPhone and iPad on the [App Store](https://apps.apple.com/app/id6821325968).
The [latest GitHub release](https://github.com/arbelonson-source/ozen/releases/latest)
includes `Ozen.apk` for [Android](#installing-on-android) and an unsigned
`Ozen.ipa` for iPhone and iPad. The source here can be newer than your
download. For example, sharing a saved conversation as an `.srt` subtitle
file was added to the source after [build 129](https://github.com/arbelonson-source/ozen/releases/tag/v0.4.129).

Automated tests check captions, alerts and History in Swift on Linux and
Kotlin on the JVM. App tests run in the iOS Simulator and an Android
emulator. Ozen has also run on a physical iPhone and iPad.
These checks cannot predict battery life or how well your phone handles
background noise.

Try a short conversation in the room where you plan to use Ozen. Check
that the intended microphone picks up speech, especially with a Bluetooth
headset, and that Ozen tells speakers apart. See the [hardware checklist](docs/superpowers/specs/2026-09-13-ozen-live-captions-design.md#testing-strategy)
and [Hebrew model training](#training-a-model-that-hears-across-the-room).

On Android, LiteRT runs Google's [YAMNet](https://github.com/tensorflow/models/tree/master/research/audioset/yamnet)
(Apache 2.0) for sound alerts and WeSpeaker CAM++ for speaker recognition.
See the [Android design notes](docs/design/2026-10-10-android.md).


## Home computer requirements

Ozen works on the phone alone. For captions from a home computer, keep it
awake on the same network as the phone. For optional remote access,
[Tailscale Funnel](server/README.md#reaching-it-from-the-phone) gives the
server a public internet address.

Use Windows 10/11 or Linux with the NVIDIA driver and a GTX 16-series,
RTX 20-series or newer card. GTX 10-series and earlier cards and AMD,
Intel and Apple graphics are unsupported.

| Hebrew captions | Graphics memory | Free disk space | Live words | Finished lines |
|---|---|---|---|---|
| Minimum | 6 GB | 7 GB | ivrit.ai Turbo | ivrit.ai Turbo |
| Recommended | 8 GB or more | 12 GB | ivrit.ai Turbo | ivrit.ai large-v3 |

The [Windows installer](https://github.com/arbelonson-source/ozen/releases/latest/download/Ozen-Home-Setup.cmd)
automatically installs both models on cards with at least 8 GB of graphics
memory. **That setup requires 12 GB free** on first install.

On [Linux](server/README.md#running-it-on-linux), add the second model
manually. To try Ozen without a supported card, use `bash setup.sh --cpu`.
The [Linux installer in source](server/setup.sh) adds hardware and disk
checks and offers `--service` to start at boot.

For speech in other languages, allow about 1.6 GB extra for a separate
model the server downloads on first use.

[Pair your phone](docs/home-computer.md#connecting-the-phone), then open
**Settings → Home computer → Speed or accuracy** to adjust how many
possible wordings the computer considers per sentence. The default is 5.

The chart shows processing time for the same 100 Hebrew sentences on
27 September 2026, using both models at the default setting. The chart
excludes the wait for silence. Normally, a sentence counts as finished
after a 0.7 s pause whatever the card.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/home-speed-dark.svg">
  <img alt="Processing times for live words and finished sentences. The table below lists each result in seconds." src="docs/assets/home-speed-light.svg" width="100%">
</picture>

<details>
<summary>The same numbers as a table</summary>

The two RTX 2080 Ti results came from different computers.

| Card | Finished sentence | Live words |
|---|---|---|
| RTX 4090 | 0.33 s | 0.12 s |
| RTX 3090 | 0.52 s | 0.22 s |
| RTX 4060 Ti | 0.69 s | 0.27 s |
| RTX 3060 12 GB | 0.77 s | 0.34 s |
| RTX 2080 Ti (Linux) | 0.79 s | 0.27 s |
| RTX 3070 | 0.93 s | 0.42 s |
| RTX 2080 Ti (Windows) | 1.02 s | 0.23 s |

</details>


## Training a model that hears across the room

Ozen released its first Hebrew model for noisy rooms on 9 October 2026.
Starting with [ivrit.ai’s Hebrew model](https://huggingface.co/ivrit-ai/whisper-large-v3-turbo),
Ozen retrained the part that listens to speech, leaving the part that
writes the words unchanged. [GarageFarm.NET](https://www.garagefarm.net)
provided the GPU credit for [training](training/README.md).

The [listening test](training/build_exam.py) used 400 KAN broadcast clips
and 300 FLEURS recordings of people reading in Hebrew. Before conversion
for phones, the model’s word error rate was **20.1%** with room echoes,
household noise or a TV voice in the background and **13.3%** on clean audio.

Separate tests on 36 Hebrew sentences checked whether finished captions
kept quiet words at the ends of sentences. See the [Android emulator
results from 10 December 2026](docs/android-wer-fleurs.md#quiet-sentence-endings-2026-12-10)
and [iPhone simulator results from 11 December 2026](docs/iphone-wer-fleurs.md#quiet-sentence-endings-2026-12-11).
These small tests can catch changes in the app. They cannot predict
accuracy in your room, and [the reference text can contain errors](docs/hebrew-errors-2026-12.md).


## Building

Ozen was first developed without a Mac. You can still build and test its
portable Swift code on Linux. Choose the part you want to work on and
start each set of commands in the repository root.

### Swift core on Linux

On Linux, [Package.swift](Package.swift) builds only OzenKit and its tests.
The [CI workflow](.github/workflows/ci.yml) uses Swift 6.1.3.

```bash
swift build && swift test
```

### iPhone and iPad app

The full app uses iOS audio APIs, so run its tests in an iOS Simulator
on a Mac. Use Xcode 27.1 to match CI and [release builds](.github/workflows/release.yml).
Swift compilers before 6.4 omit the [iPhone Duo layout](App/Ozen/Views/FoldSplitReader.swift).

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
The [UI tests](.github/workflows/ui-screenshots.yml) use the `OzenUITests` scheme.

### Android app

Use JDK 21 and the Android SDK. [The app's build file](android/app/build.gradle.kts)
specifies SDK platform 37.2, NDK 30.0.16248370 and CMake 4.1.2.
The native build downloads whisper.cpp and uses the `patch` command to
apply Ozen's changes.

```bash
cd android
./gradlew :core:test :app:testDebugUnitTest :app:assembleDebug
```

Both test suites run on the JVM without an emulator. The debug APK is
`android/app/build/outputs/apk/debug/app-debug.apk` relative to the repository
root. For tests on a phone or emulator, see [CONTRIBUTING.md](CONTRIBUTING.md#check-your-change).


## Repo layout

When you change how captions or alerts work, update both the [Swift core](Sources/OzenKit/)
and the [Kotlin core](android/core/). Both test suites read examples from
[`Tests/Fixtures/`](Tests/Fixtures/), so you can check the same case on both platforms.

| What you want to work on | Where to start |
| --- | --- |
| iPhone and iPad | [`App/Ozen/`](App/Ozen/) contains the SwiftUI screens. [`Sources/OzenPlatform/`](Sources/OzenPlatform/) connects the app to Apple’s audio and speech frameworks and WhisperKit. |
| Lock Screen captions and Control Center | [`App/OzenWidget/`](App/OzenWidget/) contains the extension. [`App/Shared/`](App/Shared/) holds code it shares with the app. |
| Apple builds and tests | [`Package.swift`](Package.swift) defines the Swift libraries and [their tests](Tests/). The Swift core runs on Linux. XcodeGen reads [`project.yml`](project.yml) to create the app project with [app tests](App/OzenTests/) and [UI tests](App/OzenUITests/). |
| Android | [`android/app/`](android/app/) contains the screens, microphone, background service and whisper.cpp integration. Run [core tests](android/core/src/test/) on the JVM and [device tests](android/app/src/androidTest/) on a phone or emulator. |
| Translations | Edit Hebrew and English in the source code. Both apps use [`Translations.json`](Sources/OzenKit/Resources/Translations.json) for the other languages. |
| Home computer | [`server/`](server/) contains the Python server, pairing page and setup scripts. |
| Speech model | [`training/`](training/) contains tools to train and evaluate the model for speech heard across a room. |
| Checks and releases | [`scripts/ci-local.sh`](scripts/ci-local.sh) runs the portable checks. See the [model release scripts](scripts/model-release/) and [GitHub workflows](.github/workflows/) for automated checks and releases. |
| Documentation | [`docs/`](docs/) contains user guides, [original design notes](docs/superpowers/specs/) and [later design decisions](docs/design/). |

Read [CONTRIBUTING.md](CONTRIBUTING.md) before sending a change.
Report security problems privately as described in [SECURITY.md](SECURITY.md).


## Support Ozen

Ozen is free and will stay free, with no ads and nothing locked. Donating is
entirely optional: please never feel obligated, and only donate if you are in
a financial position where you can comfortably afford it. Using Ozen and
telling others about it already helps a lot.

How to donate:

1. Open your crypto wallet app and choose Send.
2. Pick the same coin as listed here. A coin sent to another coin's address is lost.
3. Scan the QR code with the wallet, or copy the address and paste it.
4. Before sending, check that the first and last few characters of the address match.

<table>
  <tr>
    <td align="center" valign="top" width="33%"><img src="docs/support/bitcoin.png" width="140" alt="Bitcoin QR code"><br><b>Bitcoin (BTC)</b></td>
    <td align="center" valign="top" width="33%"><img src="docs/support/ethereum.png" width="140" alt="Ethereum QR code"><br><b>Ethereum (ETH)</b><br><sub>plus USDC and USDT on the Ethereum network only</sub></td>
    <td align="center" valign="top" width="33%"><img src="docs/support/monero.png" width="140" alt="Monero QR code"><br><b>Monero (XMR)</b></td>
  </tr>
</table>

Bitcoin (BTC)

```
bc1qk5aym0mch042200s2wrc366r3hsxxmgc9nu7tm
```

Ethereum (ETH, plus USDC and USDT on the Ethereum network only)

```
0x0Ea2210fcB0BbF2C3202d9663dB762F1f51b1BBC
```

Monero (XMR)

```
46otohcpNKQfFi9F21ZHTcSiNVrLMw4yMS1SFM5hbDfu5LZCzLGkEZ2Vx4YD5kwK3nKUG6GjMf37z7i6sFQR2NEC1W9ubhb
```

The same addresses and codes are in the Android app under Settings, About,
Support Ozen. The iPhone app has no donation page, as the App Store doesn't
allow one outside its own payments.

## In the press

- [Breaking the Sound Barrier: How This Developer Made Accessible Conversations](https://xesktop.com/blog/breaking-the-sound-barrier-how-this-developer-made-accessible-conversations/),
  Xesktop blog, 16 October 2026: why Ozen exists, and how its Hebrew speech
  model was trained on Xesktop's GPU servers.

## Supporters

These companies gave or offered Ozen free plans or credits. Thank you.

- AI code reviews provided by [CodeAnt](https://codeant.ai)
- AI code reviews provided by [CodeRabbit](https://www.coderabbit.ai)
- Security scanning by [Snyk](https://snyk.io)
- Audio processing support from [LALAL.AI](https://www.lalal.ai)
- GPU training credits provided by [GarageFarm.NET](https://www.garagefarm.net)
- Voice AI credits from [Retell AI](https://www.retellai.com)
- Audio processing support from [Auphonic](https://auphonic.com)
- Database tooling support from [Prisma](https://www.prisma.io) (credit offered)
- GraphQL engine support from [Hasura](https://hasura.io) (credit offered)
- Package hosting support from [Cloudsmith](https://cloudsmith.com) (open-source plan under review)
- LLM observability support from [Langfuse](https://langfuse.com) (credit offered)

## License

GNU Affero General Public License v3.0 — see [LICENSE](LICENSE).

Ozen is free software, and every copy has to stay free: anyone who shares
the app, a changed version of it, or runs a changed home-computer server for
other people must pass on the full source code under the same license. Code
taken from an earlier version before 2026-09-28 was under MIT; everything from
then on is AGPL-3.0.

<p align="center"><img src="docs/assets/icon.png" width="44" alt=""><br>Made by Arbel.</p>
