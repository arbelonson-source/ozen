# Everything Ozen does

[Quick start](getting-started.md) · [Install Ozen](install.md) · [Troubleshooting](troubleshooting.md)

Twelve languages are available for live captions. You can change the
text from 20 to 64 points, name voices you know and use a microphone
near the speaker. Choose a topic for the steps and limits.

- [Captions](#captions)
- [Voices and microphones](#voices-and-microphones)
- [Alerts](#alerts)
- [Lock screen and coming back](#lock-screen-and-coming-back)
- [Talking back](#talking-back)
- [History](#history)
- [Privacy, the home computer and the cloud](#privacy-the-home-computer-and-the-cloud)
- [Reliability](#reliability)
- [Setup and help](#setup-and-help)

This guide covers [App Store version 0.4.4](https://apps.apple.com/app/id6821325968)
and [GitHub build 134](https://github.com/arbelonson-source/ozen/releases/tag/v0.4.134)
(0.4.6 on iPhone and iPad, 0.4.134 on Android).
If you installed Android build 129 from GitHub,
[update Ozen in place](install.md#android).
Uninstalling it or clearing its data can erase conversations, saved voices
and settings.

## Captions

**Follow a conversation**

- Words appear as people speak. The last line can change as Ozen hears
  more. A question mark flags a line the model is unsure about, and
  dots can mark individual words. Check important details with the speaker
  even when nothing is marked.
- From 0.4.3, tap the question mark to ask for a repeat aloud
  when the phone has a suitable voice. From 0.4.6, the word **Unclear**
  takes the place of the question mark.
- Scroll up to reread without pausing. Tap **To the last line** to catch
  up. As people keep talking, that button shows a count like **3 new
  lines**. Ozen normally keeps the newest 300 lines on screen. For older
  lines, open [History](getting-started.md#history) if saving is on.
- A thin bar marks the unfinished line while its words can still change.
- Turn on **Show speaker names** to see who starts each turn.
- Turn on **Screen doesn’t turn off while listening** to keep the screen
  awake. On battery the phone locks as usual after a quarter hour with
  nothing said, but on a charger it stays on.
- With VoiceOver or TalkBack, Ozen can read each finished line aloud in
  its language. Turn off **VoiceOver reads new lines aloud** or **TalkBack
  reads new lines aloud** in Settings to silence those readings. Alerts
  still come through.
- From 0.4.3, the [VoiceOver rotor](getting-started.md#with-a-screen-reader)
  can jump between **Starred lines** and, with **Show speaker names** on,
  between **Speaker turns**.

**Adjust the text**

- **Text size 20 to 64 points.** Spread two fingers to enlarge captions
  or pinch to shrink them. In **Settings → Display**, preview the size and
  try **Bold text**. To jump to **Display**, open **Settings sections**
  from the list icon at the top on iPhone or the bottom bar on Android.
- Under **Colors**, choose white or yellow on black, black on white, or
  **Match the phone (light or dark)**. [Preview Ocean and Paper](../README.md#gallery).
  **Ocean** uses pale text on deep blue and **Paper** uses dark text on
  warm cream. The choices stack at large text sizes.
- From 0.4.6, **High-contrast buttons** gives buttons stronger outlines.
  Ozen also uses them when the phone’s own contrast setting is on.
  **A color for each speaker** is off until you turn it on.
- From 0.4.6, correcting a word or number that appears twice in a line
  changes only the one you tapped. If Ozen hears the line differently
  afterwards, it may drop the correction to show the newest words.
- **Bold numbers** makes times, quantities and phone numbers stand out.
  With **Yellow on black**, white boxes surround numbers in finished lines.
  [See which languages also highlight numbers written as words](getting-started.md#numbers-stand-out).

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
  Ozen [packages the model](../scripts/model-release/) for
  [WhisperKit](https://github.com/argmaxinc/argmax-oss-swift) on iPhone
  and whisper.cpp on Android. Apple also offers on-device speech
  recognition for some languages and iOS versions.
- To use a home computer or cloud service, first check
  [where your words go](privacy.md).

## Voices and microphones

**Choose a microphone.** Put the phone near the person speaking or connect a wired or USB Audio microphone. Tap the microphone button on the captions screen and choose an input. While Ozen is listening, ask the person to speak and watch **Input level**. If a device is missing, reconnect it and tap **Refresh**.

A Bluetooth headset or hearing aid picks up sound near your ear. Ozen prefers a built-in, wired or remote microphone when available, unless you choose the headset or hearing aid. Ozen tries to resume after calls and switch back when your preferred microphone reconnects. If the phone refuses a switch, check the warning in the microphone list.

**Name a speaker.** Ozen numbers unfamiliar voices from 1 in each conversation. It can mistake one person for several, especially across a room. Press and hold a finished caption and choose **Who is speaking?** to give a voice a name.

Under **Settings → Saved speakers**, tap **Add speaker** to record 30 seconds. Captions and sound alerts pause during each recording. Try three or four samples under the same name in different rooms. Ozen keeps a separate voiceprint on the phone for each recording and discards the sample audio. It uses the closest matching voice, so a similar voice can still get the wrong name. Renaming a speaker updates saved conversations too.

In [three recorded English meetings](https://github.com/arbelonson-source/ozen/pull/1184) from the AMI corpus, the Android app assigned 93.7% of the 1.5-second speech samples to the right person. It showed five to seven voices in each meeting of four people. Results can differ with other speakers, languages and microphones.

**Does someone read the captions aloud?** In **Settings → Saved speakers**, turn on **Don't caption this person** under the reader’s name. It’s off by default. Ozen tries to skip live captions for that voice, including replies. It can delay captions, miss a match or skip someone else’s words. If you use a home computer or cloud service for captions, it still receives the reader’s audio. [Set up a reader’s voice or pause captions](getting-started.md#when-someone-reads-the-captions-aloud).

**Help with spelling.** Add names, places or medicines under **Settings → Names and special words**. Put important entries first. On the phone, Whisper can use only the beginning of a long list. To correct a finished caption, press and hold it, choose **Fix a word** and enter the correction. Turn on **Fix it every time** to reuse it. Ozen can remember up to 100 corrections.

**If captions lag**, Ozen may offer a lighter model when you stop captioning. Choose **Switch** or **Not now**.

[WeSpeaker CAM++](https://huggingface.co/Wespeaker/wespeaker-voxceleb-campplus-LM) distinguishes voices on the phone. [Silero VAD](https://github.com/snakers4/silero-vad) helps filter out sounds without speech before Whisper runs. The iPhone uses [FluidAudio’s Core ML conversion](https://huggingface.co/FluidInference/silero-vad-coreml) (MIT).

## Alerts

**Never rely on Ozen in an emergency.** It can miss sounds or give false
alerts. It isn’t a certified alarm. Keep your smoke alarms in place and
official emergency alerts turned on.

- **Important words.** Add your name under **Settings → Alerts → Important
  words**. Ozen recognizes common Hebrew prefixes, so “ve-le-Ruti” can
  match “Ruti.” Every matching line stays highlighted. With Ozen open,
  each word triggers a vibration at most once every 15 seconds. You’ll feel
  three quick taps for your name.
- From 0.4.3, a border marks lines with important words in **Ocean** and
  **Paper**, and name alerts work better after commas and three dots.
- **Sounds at home.** Both apps can alert you to a doorbell, a knock,
  a baby crying or a smoke alarm. The iPhone list also includes
  a civil-defense siren and about 45 more sounds. You can mute individual
  sounds. Alarms take priority over other banners. The screen edges flash
  repeatedly for alarms. They signal the doorbell and a crying baby twice.
  On iPhone, Reduce Motion replaces the flashes with a steady glow.
- From 0.4.3, if Ozen flags an ordinary siren and an air raid
  siren at the same time, **Air raid siren** takes priority on both phones.
- From 0.4.6, a danger alert you missed shows when Ozen heard it. With
  sound alerts on, [Alerts through the night](troubleshooting.md#sound-alerts-at-night)
  also names any danger sound you switched off.
- **Carbon monoxide alarms.** Both apps listen for a repeating pattern
  of four short beeps. Ozen cannot detect the gas itself.
- **Camera light.** On supported phones, turn on **Flash the camera light**
  in **Settings → Alerts → Sounds at home**. On iPhone, this switch works
  only when the phone is unlocked and Ozen is on screen. On Android, the
  light can flash for critical sounds while Ozen is in the background.
- **Lock screen.** Allow notifications, start the test in
  [Alerts through the night](troubleshooting.md#sound-alerts-at-night)
  and lock your phone. Wait for the sample alert. This tests notification
  delivery only. In the background, Ozen normally limits notifications
  to one every 30 seconds per sound or word. Critical alerts can repeat sooner.
  Focus, Do Not Disturb and battery restrictions can block alerts. A call
  can interrupt listening.
- On Android, an emergency alert can vibrate on
  silent with the screen off if [your settings allow it](troubleshooting.md#sound-alerts-at-night).
  Ozen can miss an alarm. Never rely on it in place of a real alarm.
- **Battery warnings** at 20% and 10% suggest plugging in your phone
  while Ozen is listening on battery power.

## Lock screen and coming back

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

## Talking back

- **Speak a reply.** Tap **Say**, type a reply and tap **Play**, or tap a quick phrase like “Could you say that again?” Captions pause during speech and resume automatically. Replay your last reply or save it as a quick phrase. Speech needs an installed voice for that language.
- **Show a reply.** Choose **Full screen, big letters**. Tap **Flip** so someone across the table can read it, or hand them the phone to type back.
- **On iPhone**, try “Start captions in Ozen”, “Stop captions in Ozen” or “Say with Ozen” with Siri. “Write to me in Ozen” opens big letters. You can assign that shortcut to the Action button. On iOS 18 or later, add **Start captions** to Control Center or the Lock Screen.
- Playback buttons adapt to larger text above the keyboard. On iPhone, **Hide keyboard** keeps your reply and new phrase drafts.

## History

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
- From 0.4.3, you can retry **Delete all** if a marked sound clip
  remains, even with an empty History. This deletes new conversations too.
- **Transcribe a recording.** Share a voice note or video with Ozen, or
  tap **Transcribe a recording** in History. The recording stays on your
  phone. Live captions pause during transcription and usually resume
  automatically. The screen tells you if sound alerts also pause.
  Share the timed transcript as
  text or subtitles (`.srt`). History and shared text warn if Ozen
  couldn't read the end of the recording.

Search results highlight the preview without repeating a matching title.
If nothing matches, **Show all conversations** clears both the words and
the speaker filter. To export a saved conversation, open it and choose
**Share as subtitles (.srt)**.

From 0.4.3, History puts the Hebrew name you typed before
shorter forms of that name. When you export subtitles for a recording, History
uses each line’s saved end time when available.

## Privacy, the home computer and the cloud

**On your phone.** Download a model for offline captions. Ozen has no
accounts, tracking or analytics. Home and cloud captions are off by default.
If Hebrew is unavailable locally, Apple’s recognizer can send audio to Apple
only with **Allow processing on Apple’s servers** turned on.

**Save conversations** is on by default in [History](getting-started.md#history).
Turning it off leaves earlier conversations intact. On iPhone and iPad,
iCloud or computer backups can include transcripts, settings, names and
voice prints. They exclude problem clips,
the diagnostics journal and downloaded models. Ozen disables Android cloud
backup, but phone-to-phone transfers may copy saved conversations and settings.

Diagnostics go out only when you send them. Reports may include caption
lines from problems you marked. Sharing audio clips takes a separate tap.
See [Where your words go](privacy.md).

**Your home computer.** On Windows, run `Ozen-Home-Setup.cmd` from the
latest release. For Windows or Linux with NVIDIA graphics, see
[Home computer requirements](home-computer-requirements.md) and
[setup and pairing](../server/README.md).

Scan the computer’s QR code to encrypt audio, names and the pairing code
over Wi-Fi. From 0.4.5, a typed address or an older pairing also tries an
encrypted connection first, and Ozen asks before it connects without one.
In earlier versions those connections are unencrypted. Away from home, Tailscale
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
Check [service fees and audio policies](cloud-services.md).

Ozen stores keys and pairing codes in the Apple Keychain or encrypted
Android storage, outside backups.

**If the connection drops**, a downloaded model can take over. It also
covers invalid keys or exhausted credit. Without a model, a paired computer
can cover a cloud outage. Otherwise captions may pause.
Prepare in **Settings → Home computer → Download a backup to the phone**.

If your home computer goes offline and you have no backup, captions wait.
With Ozen on screen, captions normally resume within about 15 seconds of
it answering. Sound alerts can keep listening while you wait.

Background checks slow down to save battery. With Ozen out of sight or
the screen off, the phone asks less often after two minutes, up to every
five minutes, and asks at once when it joins a network or Ozen is back on
screen.
After about ten minutes, Android stops keeping the phone awake just to
check. With sound alerts off, Android may wait until the phone wakes and
iOS may wait until you reopen Ozen.

## Reliability

- **If captions stop**, check the [status button](troubleshooting.md#what-the-status-button-says).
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
  can caption during the first download for some languages, excluding Hebrew.
- **Sideloaded iPhone and iPad installs** signed with a free Apple ID
  usually expire after seven days. If Ozen can read the expiry date, it
  warns during the last two days and can schedule a daytime notification
  at least 24 hours before expiry.
  [Refresh the install](sideloading-from-linux.md#refreshing)
  before it expires. App Store installs have no weekly deadline.

## Setup and help

**First launch.** [Setup](getting-started.md) asks which language people
around you speak, explains any model download and asks for microphone access.
On **When you’re called**, add a name or nickname to get an alert when
someone says it.

**Twelve interface languages.** In Settings, choose **App language** and **Spoken language**
separately. You can keep the menus in English while reading Hebrew captions.
Hebrew and Arabic menus read right to left. Each caption follows its own text.

Both lists include Hebrew, English, Arabic, Russian, Amharic, French, Spanish,
Ukrainian, German, Portuguese, Simplified Chinese and Hindi.
[Translation checks](../scripts/check-translations.py) cover all twelve.

Amharic captions are often wrong on phones and home computers. Phone models
also struggle with Hindi. Check important details with the speaker.

**If captions stop**, open **Settings → Diagnostics** and check the timeline
for microphone interruptions or retries. Use **Copy report** or **Send report**
to [get help](troubleshooting.md). If conversation saving was on when
you tapped **Mark a problem now**, the report can include nearby caption
lines. Audio clips are shared separately.
