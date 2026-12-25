<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/banner-dark.svg">
  <img alt="Ozen: live captions for conversation, for people with hearing loss" src="docs/assets/banner-light.svg" width="100%">
</picture>

<p align="center"><strong>On the phone, private, and built to be read all evening.</strong></p>

<p align="center">
  <a href="https://github.com/arbelonson-source/ozen/actions/workflows/ci.yml"><img alt="CI" src="https://img.shields.io/github/actions/workflow/status/arbelonson-source/ozen/ci.yml?branch=master&label=CI&logo=github"></a>
  <a href="https://github.com/arbelonson-source/ozen/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/arbelonson-source/ozen?label=release&color=orange"></a>
  <a href="LICENSE"><img alt="License: AGPL-3.0" src="https://img.shields.io/badge/license-AGPL--3.0-blue"></a>
  <img alt="iOS 17 or later" src="https://img.shields.io/badge/iOS-17%2B-lightgrey?logo=apple">
  <img alt="Android 8 or later" src="https://img.shields.io/badge/Android-8%2B-lightgrey?logo=android">
</p>
<p align="center">
  <img alt="Swift 6" src="https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white">
  <img alt="Over 5,000 tests" src="https://img.shields.io/badge/tests-5%2C000%2B-brightgreen">
  <img alt="12 interface languages" src="https://img.shields.io/badge/languages-12-informational">
  <img alt="No tracking, no account" src="https://img.shields.io/badge/tracking-none-success">
  <img alt="Works with VoiceOver" src="https://img.shields.io/badge/VoiceOver-ready-8A2BE2?logo=apple">
  <img alt="Works offline once the model is on the phone" src="https://img.shields.io/badge/works-offline-success">
  <a href="#training-a-model-that-hears-across-the-room"><img alt="Noise-trained model: shipped" src="https://img.shields.io/badge/noise--trained%20model-shipped-success"></a>
</p>

Ozen (the word means "ear") turns what the people around you say into
large, steady captions on your phone, as they speak. It was built for one
grandmother with hearing loss, who found the transcription apps she tried
either unreliable with external microphones or too shallow to trust.

<p align="center">
  <img src="docs/assets/hero.png" width="720" alt="Three phones showing Ozen: captions on a light background, the same conversation on black with a phrase she asked to hear about highlighted in yellow, and a typed reply in very large letters">
</p>

- **Captions that hold still.** Words settle in place instead of jumping
  around, and a name shows who is talking.
- **Private by design.** No account and no company server: nothing leaves
  the phone unless you choose to send it.
- **Alerts she won't miss.** The doorbell, a smoke alarm or her own name
  makes the phone buzz, even in a pocket; alarms flash the whole screen.
- **Talk back.** Type a reply and the phone says it out loud, or shows it
  in huge letters.
- **Faster with a home computer.** Optionally, a PC with a graphics card
  writes the captions, faster and more accurately than the phone.

**Website:** [ozen.live](https://ozen.live), in English and Hebrew.

**Get it:** iPhone and iPad (iOS 17 or newer): free from the
[App Store](https://apps.apple.com/app/id6821325968). Android: each
[release](https://github.com/arbelonson-source/ozen/releases/latest) has
`Ozen.apk`, because Ozen is not in Google Play; see
[Installing on Android](#installing-on-android). Releases also carry an
unsigned `Ozen.ipa` for people who would rather install it themselves; see
[Installing on a phone without a Mac](#installing-on-a-phone-without-a-mac).

> [!NOTE]
> **The Android app is new and still a little buggy.** It is in its first
> round of fixes: on some phones text can overlap or sit out of place, and
> those are being found and fixed now. It passes its tests on an emulator,
> but nobody has used it on a real phone yet. If something looks wrong,
> please [open an issue](https://github.com/arbelonson-source/ozen/issues).

**Guides:** [Getting started](docs/getting-started.md) ·
[Where your words go](docs/privacy.md) ·
[Cloud captions: which service?](docs/cloud-services.md) ·
[Captions from a computer at home](docs/home-computer.md) ·
[Helping someone who uses Ozen](docs/troubleshooting.md)

## How it works

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/how-it-works-dark.svg">
  <img alt="How Ozen works: a microphone (the phone's own, AirPods, a USB-C or wired mic) feeds the phone, which skips sounds with no voice, writes the words with a speech model on the phone and tells voices apart, then shows big, steady captions with who is speaking, a buzz for her name and a flash for the smoke alarm. A home computer (faster and more accurate) and cloud captions (with your own key) are optional. Nothing leaves the phone unless you choose to send it." src="docs/assets/how-it-works-light.svg" width="100%">
</picture>

## Gallery

<table>
  <tr>
    <td align="center" width="33%"><img src="docs/gallery/captions.png" width="240" alt="The caption screen: large white captions on black, each line labeled with who said it; a line holding a phrase she asked to be told about is highlighted in yellow"><br><sub>Live captions, with who said each line. A phrase she asked to hear about lights up.</sub></td>
    <td align="center" width="33%"><img src="docs/gallery/captions-light.png" width="240" alt="The same conversation in dark text on a light background"><br><sub>A light theme for daytime reading.</sub></td>
    <td align="center" width="33%"><img src="docs/gallery/reply.png" width="240" alt="The reply screen: a typed sentence with a Play button and a list of quick phrases such as Could you say that again?"><br><sub>Type a reply and the phone says it aloud. Common phrases are one tap away.</sub></td>
  </tr>
  <tr>
    <td align="center"><img src="docs/gallery/big-letters.png" width="240" alt="The typed reply filling the screen in very large white letters, with Clear, Flip, Speak and Close buttons"><br><sub>Or show it full screen, in letters anyone across the table can read.</sub></td>
    <td align="center"><img src="docs/gallery/settings.png" width="240" alt="Settings: a text size slider with a live preview sentence, colors, and plain switches such as Show speaker names"><br><sub>Settings in plain words, with a live preview of the text size.</sub></td>
    <td align="center"><img src="docs/gallery/history.png" width="240" alt="History: saved conversations listed by time with their first line, a Starred lines entry, and a switch to stop saving"><br><sub>Past conversations are saved on the phone, and can be deleted any time.</sub></td>
  </tr>
</table>

<sub>Shown in English, the sample conversation too, so it reads here. Ozen is
built around Hebrew speech and can caption any of its twelve interface
languages instead, chosen on first launch or in Settings.</sub>

## Why this exists

Existing apps had three concrete problems: inconsistent handling of
external microphones (no way to choose the microphone, a USB-C clip-on
microphone didn't work at all, AirPods worked but not reliably), live
transcription treated as a minor feature rather than the point of the app,
and no real speaker detection. Ozen exists to fix specifically those three
things, for Hebrew conversation, on the phone by default.

## What it does

<table>
  <tr>
    <td width="33%" valign="top"><img src="docs/assets/icons/captions.svg" width="44" alt=""><br><b>Live, steady captions</b><br>Words appear as they're said and settle in place once they're stable.</td>
    <td width="33%" valign="top"><img src="docs/assets/icons/text.svg" width="44" alt=""><br><b>Made for reading all evening</b><br>Text from 20 to 64 points, three color schemes, and numbers that stand out.</td>
    <td width="33%" valign="top"><img src="docs/assets/icons/people.svg" width="44" alt=""><br><b>Who said what</b><br>Voices are told apart on the phone, and named once you record them.</td>
  </tr>
  <tr>
    <td width="33%" valign="top"><img src="docs/assets/icons/mic.svg" width="44" alt=""><br><b>Any microphone</b><br>The phone's own, Bluetooth, wired or USB-C, picked up again when it reconnects.</td>
    <td width="33%" valign="top"><img src="docs/assets/icons/bell.svg" width="44" alt=""><br><b>Sounds she can't hear</b><br>Her name, the doorbell or a smoke alarm buzz the phone; alarms flash the screen.</td>
    <td width="33%" valign="top"><img src="docs/assets/icons/lock.svg" width="44" alt=""><br><b>On the lock screen</b><br>The newest two lines, readable without unlocking the phone.</td>
  </tr>
  <tr>
    <td width="33%" valign="top"><img src="docs/assets/icons/reply.svg" width="44" alt=""><br><b>Replies, aloud or huge</b><br>Type a reply and the phone says it aloud, or shows it in huge letters.</td>
    <td width="33%" valign="top"><img src="docs/assets/icons/star.svg" width="44" alt=""><br><b>History and stars</b><br>Saved, searchable conversations, with the important lines starred.</td>
    <td width="33%" valign="top"><img src="docs/assets/icons/shield.svg" width="44" alt=""><br><b>Stays on the phone</b><br>No account and no company server: nothing leaves the phone unless you choose to send it.</td>
  </tr>
  <tr>
    <td width="33%" valign="top"><img src="docs/assets/icons/recover.svg" width="44" alt=""><br><b>Recovers by itself</b><br>A dropped recognizer, a failed audio session or a stalled download is retried, and the status line says so.</td>
    <td width="33%" valign="top"><img src="docs/assets/icons/computer.svg" width="44" alt=""><br><b>Home computer, optional</b><br>A PC with an NVIDIA card can write the captions instead, paired with a QR code.</td>
    <td width="33%" valign="top"><img src="docs/assets/icons/globe.svg" width="44" alt=""><br><b>Twelve languages</b><br>Buttons and settings follow the phone's language or the one picked in Settings. The captions are of the language people around you speak, Hebrew unless you pick another.</td>
  </tr>
</table>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/accuracy-dark.svg">
  <img alt="Words written wrong, lower is better, on the same 30 recorded university lecture clips, measured before the phone's 8-bit compression: ivrit.ai Turbo (what the recommended model builds on) 6.6%, OpenAI Turbo 9.7%, OpenAI Small 27%." src="docs/assets/accuracy-light.svg" width="100%">
</picture>

### Everything it does

Open a section for the details.

<details>
<summary><img src="docs/assets/icons/captions.svg" width="24" align="absmiddle" alt=""> <b>Captions</b>: live text that holds still, the speech models, the display</summary>

- **Live captions, not batch transcription.** Partial text updates
  continuously as speech happens; text only locks in (stops changing) once
  it's actually stable.
- **A Whisper trained on Hebrew, then on the room.** The recommended
  model starts from
  [ivrit.ai's](https://huggingface.co/ivrit-ai/whisper-large-v3-turbo)
  continued training of Whisper large-v3-turbo on about 5,000 hours of
  Hebrew (Apache-2.0). On 90 Hebrew test clips that model got 6.6% of
  words wrong on lecture speech and 21% on read sentences, against 9.7%
  and 31% for OpenAI's Turbo and 27% and 48% for Small, all measured
  before conversion. Ozen then trained its listening half further on
  Hebrew played through real rooms, in household noise and beside a
  talking TV (October 2026). On 700 test sentences heard that way it
  gets 20.1% of words wrong where ivrit.ai's gets 23.1%; on clean speech
  13.3% against 13.1%, and on lectures, read sentences and WhatsApp
  voice notes the two are within half a point (also measured before
  conversion). It is converted to WhisperKit's format and compressed to
  8 bits (819 MB); compressed the same way, ivrit.ai's model wrote the
  same words as the full one on five clips checked on a Mac, apart from
  "gigahertz" written as one word instead of two and one verb form. Nobody
  publishes these in WhisperKit's format, so it is downloaded from the
  releases of the public `ozen-models` repository (`scripts/model-release/`)
  and compiled on the phone.
- **Two swappable on-device engines, plus the cloud** — [WhisperKit](https://github.com/argmaxinc/argmax-oss-swift)
  (Whisper via CoreML) and Apple's own on-device Speech framework — picked
  in Settings, since which one is actually better for Hebrew on a given
  device is an open, testable question rather than an assumption.
- **Whisper model manager**: eleven models from 76 MB to 3 GB with honest
  Hebrew-quality and speed ratings, download progress, disk usage, and
  delete. "Ozen Turbo Hebrew" is the recommended pick and what a fresh
  install gets; a phone set up when Small or OpenAI's Turbo was the
  default is offered the switch on the caption screen, one tap and one
  download. A phone already on ivrit.ai's Turbo keeps it until someone
  switches in the list: the new model is better only in noise and the same
  up close, too small a gain to interrupt the captions for.
- **Display built for reading all evening**:
  - Text size 20 to 64 points (pinch the captions to change it),
    white-on-black, yellow-on-black or black-on-white, or following the
    phone's own light/dark setting, and bold.
  - Speaker names on or off (shown once at the start of each person's
    turn, like a chat).
  - A small question mark on lines the engine itself was unsure of, so she
    knows when to ask again. With ivrit.ai's models that is one or two
    lines in a hundred, and in tests 50 of 52 marked lines had a word
    wrong. Ozen's noise-trained model is a little surer of itself, so its
    lines get the mark a little sooner: of 3,500 test lines, near and far,
    it marked 282 (ivrit.ai's, 297) and 278 of them had a word wrong.
  - Numbers (the time of an appointment, how many pills, a phone number)
    in a heavier weight and a second color, whether written in digits or
    in words ("and six" (u-ve-shesh), "three pills" (shlosha kadurim),
    "twice" (pa'amayim), "once a day" (pa'am be-yom), "in two weeks"
    (be'od shvu'ayim)). Number words are marked when the captions are in
    Hebrew, English, Spanish, Russian, French, German, Portuguese, Ukrainian or
    Arabic ("three pills at ten thirty"). On yellow-on-black they stay
    white; once a line is finished, each gets a thin white box.
  - Long stretches of speech broken into short paragraphs at sentence
    ends.
  - The screen stays awake while listening (and locks as usual after a
    quarter hour with nothing said, while captions and alerts carry on; on a
    charger it stays on).
  - Auto-scroll that stops when you scroll up to re-read, with a "To the
    last line" (la-shura ha-achrona) pill that turns into a count of the
    lines said meanwhile, like "3 new lines".
  - The screen keeps the newest 300 lines (while you read back, the lines
    above you stay put, up to 600); above them a note opens the saved
    conversation at the last line that scrolled away.
  - With VoiceOver on, each finished line is read out or sent to a braille
    display by itself, once (again only if a slow engine then corrects its
    words), with the speaker's name when the speaker changes and, on a
    line with the question mark, "May not have been heard correctly"
    first. Doorbell, alarm and name alerts are read out the moment they
    happen, and so are captions stopping because of a problem and coming
    back after one, saving failing and a microphone disconnecting.
- **Keeps its cool.** Whisper refreshes the in-progress line less often
  when the phone runs hot or Low Power Mode is on, instead of throttling
  and falling behind; the careful end-of-sentence pass is never skipped.

</details>

<details>
<summary><img src="docs/assets/icons/mic.svg" width="24" align="absmiddle" alt=""> <b>Voices and microphones</b>: any microphone, who is speaking, the names to listen for</summary>

- **Explicit microphone selection**, including external Bluetooth/wired/
  USB-C inputs, with automatic recovery when a preferred input reconnects
  mid-conversation.
- **Speaker detection**, always on, with optional voice enrollment so a
  person's turns are labeled by name. Several 30-second recordings of one
  person, made in different places and saved under the same name, work
  better than one long one: on 16 Hebrew speakers in groups of four, three
  short separate recordings named the right person 84% of the time against
  64% for one 30-second recording, and past about a minute of recording,
  length alone stopped helping. Unnamed voices are numbered from
  1 in each conversation, so a phone listening all week doesn't reach
  "speaker 140". Voices are told apart by [WeSpeaker CAM++](https://huggingface.co/Wespeaker/wespeaker-voxceleb-campplus-LM),
  a small (7.3M-parameter) neural speaker-embedding model run entirely
  on-device via CoreML. Lines with no voice in them (a pot put down,
  a running tap) are skipped before Whisper sees them, using
  [Silero VAD](https://github.com/snakers4/silero-vad) in the CoreML
  conversion by [FluidAudio](https://huggingface.co/FluidInference/silero-vad-coreml) (MIT). On a LibriSpeech clustering test it separates a
  simulated four-person table correctly 96.8% of the time, against 45.8%
  for the classic MFCC print it replaced. A conversation is harder: on 18
  put together from 16 Hebrew speakers' recordings, two to four people
  each, the app's own speaker code labeled who said a sentence right 79%
  of the time up close and 64% from across a room, and up close it showed
  more voices than there were (two people came out as three to six).
- **Saved speakers can be renamed**, and the new name follows onto lines
  already on screen, into the names list and into every saved
  conversation, so fixing a misspelled name also fixes last week's
  conversations and a search for the new name finds them.
- **Names and words list.** Family names, the doctor, the medicines.
  Every engine is primed with the list (Apple's recognizer via
  contextual strings, Whisper via a decoder prompt, the home computer and
  each cloud service in its own way; on a long list,
  Whisper on the phone gets only the start of it, about 20 first names or
  a dozen full names and medicines, so put the important ones
  first), edits apply from the next sentence, and Whisper output that is
  just the list read back is dropped.
- **Fix a word.** Press and hold a finished caption line, tap Fix a
  word, tap the words that came out wrong (or type them) and write how
  they should be written: the line changes on screen and in the saved
  conversation. With Fix it every time on, the fix is kept and applied
  to every later caption, up to 100 fixes, listed and deletable next to
  the names and words list. A Hebrew prefix letter stays on the fixed
  word, joined by a maqaf before Latin letters or a number, and a word
  the model was unsure of keeps its mark.
- **A lighter model when the phone can't keep up.** Ozen times its own
  speech model while it captions (passes on a hot or power-saving phone
  don't count). If the phone keeps falling behind, a card under the
  stopped captions offers a lighter model that fits on the phone.
  Nothing changes until Switch is tapped; Not now hides it.
- **Robust audio**: a live level meter per microphone, automatic recovery
  from phone-call interruptions and route changes (AirPods in/out, USB mic
  unplugged), Whisper-hallucination filtering on silence, no model runs on
  pure silence at all. A glitching microphone's broken samples are turned
  into silence before anything hears them, so one bad moment can't leave
  the speech detector deaf or a voice print unmatchable, and the
  diagnostics report counts them.

</details>

<details>
<summary><img src="docs/assets/icons/bell.svg" width="24" align="absmiddle" alt=""> <b>Alerts</b>: her name, the doorbell, a smoke alarm, the battery</summary>

- **Keyword alerts.** Her name, or any word she picks, buzzes the phone
  and highlights the line, matching through Hebrew's attached prefixes
  ("ve-le-Ruti" still matches "Ruti"), without firing a short name on the
  everyday word it hides in ("Li" stays quiet on "sheli", mine; "Ben" on
  "lavan", white; "Sarah" on "kshera", kosher; "Leah" on "mele'ah", full),
  nor on a word still being said ("Tal" stays quiet on "ha-tel..." until it
  turns out to be "ha-telefon", the phone). In French and Italian a name after
  l', d' or dell' still matches ("d'Olga"), in German a name with an s
  ("Annes Haus") does, and in Amharic a name with either of its two
  short endings (the object ending and "also") does. The suggested "medicine" and "doctor" also match
  "the medicines" and a woman doctor. Said over and over at the table, it
  buzzes at most once every 15 seconds, while every line it's in stays
  highlighted.
- **Sound alerts.** Doorbell, knocking, a baby crying, a smoke alarm, a
  civil-defense siren and about 45 more, recognized on the phone by
  Apple's sound classifier and shown as a banner, with per-sound muting.
  Sirens and alarms flash the edge of the whole screen for a few seconds,
  the doorbell and a crying baby twice, so they're caught from the corner
  of the eye (slower than any seizure risk, and a steady glow with Reduce
  Motion on). The phone vibrates differently for each, so they can be told
  apart in a pocket: long buzzes for an alarm, a double knock for the door,
  three quick taps for her name. The banner and flash also show over
  whatever screen is open, such as the keyboard for typing a reply. A
  lesser sound heard meanwhile (a kettle during a smoke alarm) still buzzes
  but doesn't take the alarm's banner or flash away. While captions wait to
  try again (the home computer asleep, the cloud out of reach, a model
  download being retried or waiting for Wi-Fi or for room on the phone)
  the microphone stays on for sound alerts alone,
  so a smoke alarm at night isn't missed because the computer was off.
- **Alerts reach her with the screen off.** With the phone in a pocket or
  locked, a sound alert or her name becomes a phone notification (once per
  30 seconds per sound or word), so the doorbell isn't missed just because
  nobody was looking at the app. If captions stop there and nothing will
  bring them back (a call ends but iOS keeps the microphone, or recovery
  gave up), the app first tries to take the microphone back by itself, and
  otherwise sends one notification saying so, removed again once captions
  are back. (iOS may suspend a locked app for the length of a call; then
  this runs whenever iOS next lets the app run.) The same notification
  says when the home computer stops answering, since waking it is what
  brings captions back.
- **Battery warnings** at 20% and 10% while captions run, because hours of
  listening drain the phone and nobody following a conversation watches
  the battery icon. With the phone in a pocket they arrive as a
  notification, since a phone that switches off takes the alerts with it.
  They also come while captions wait to come back with the microphone on
  for sound alerts.

</details>

<details>
<summary><img src="docs/assets/icons/lock.svg" width="24" align="absmiddle" alt=""> <b>Lock screen and coming back</b>: the lock screen, what she missed, nothing lost</summary>

- **Captions on the lock screen.** While captions run, the newest two
  lines show on the lock screen as a Live Activity (with the Dynamic
  Island, the newest words show beside the camera while she is in another
  app, and the two lines when it is held open), each saying who is talking when
  speaker names are on and the voice is known, so the last sentence can
  be read without unlocking the phone. A call or a failure keeps it there
  and says why the lines stopped; if iOS closes the app it says the lines
  aren't updating rather than showing an old sentence as new, and after a
  quiet minute it says how long ago the last line was said. A line from
  before five quiet minutes never sits above a new one. Settings can
  turn it off, since anyone looking at the phone can read it.
- **Picks up where she stopped reading.** Captions carry on with the phone
  locked or another app open; coming back, a line across the captions marks
  where the ones she missed begin, with how many there are, and a button at
  the top jumps up to it ("What was said meanwhile" (ma she-ne'emar
  beinta'yim)). Being away less than 15 seconds, or missing a single line,
  doesn't move the mark.
  After five minutes or more with nothing said, the time the talking
  started again is drawn between the lines, so an old sentence isn't read
  as the one just before.
- **Bottom buttons that get out of the way**: while captions follow the
  newest line on their own, the buttons slide away after a few seconds so
  they never cover it; a touch brings them back.
- **Nothing lost when iOS closes the app.** A speech model is one of the
  biggest things in a phone's memory, so iOS may end the app in the
  background mid-conversation. Coming back, the empty screen offers the
  conversation if it was still going in the last 20 minutes, one tap
  away. When iOS warns it is short of memory and captions are off, the
  app lets go of the loaded model first, so it is less likely to be the
  app iOS ends.

</details>

<details>
<summary><img src="docs/assets/icons/reply.svg" width="24" align="absmiddle" alt=""> <b>Talking back</b>: typed replies said aloud or shown huge, Siri, Control Center</summary>

- **Type to speak.** The other half of a conversation: type a reply, or
  tap one of the ready-made phrases ("Wait, I didn't catch that" (rega, lo
  hevanti), "Could you say that again?" (efshar lachzor al ze?), "Please speak
  closer to the phone" (dabru karov yoter la-telefon, be-vakasha), which helps the
  captions most), and the phone
  says it aloud, in the voice of the language it is written in (Hebrew
  letters get a Hebrew voice). The last typed sentence stays under the field, to say
  again when it wasn't caught or keep as a ready-made phrase in one tap.
  Captions pause while the phone
  talks, so it doesn't caption itself, and come back on their own. A
  full-screen pad in huge letters lets someone type to her where captions
  can't keep up, or turns what she typed upside down for the person facing
  her to read. Siri opens it straight away with "kitvu li be-Ozen" ("write to me in Ozen") in Hebrew or "Big text in Ozen" in English, and so can the Action button.
- **Siri and Shortcuts.** "Hey Siri, start captions in Ozen" (hey Siri,
  hatchel ktuviyot be-Ozen), "Stop captions" (atzor ktuviyot),
  and, to have the phone say something aloud, "tagid be-Ozen" in Hebrew or "Say with Ozen" in English; Siri then asks what to say.
  Each also in the feminine (hatchili, itzri, tagidi).
- **A start button in Control Center** (iOS 18): "Start captions" (hatchalat
  ktuviyot) opens Ozen and starts listening in one press. It can also
  replace the flashlight or camera button at the bottom of the lock screen.

</details>

<details>
<summary><img src="docs/assets/icons/star.svg" width="24" align="absmiddle" alt=""> <b>History</b>: saved, searchable conversations and starred lines</summary>

- **Conversation history.** Conversations are saved as they happen,
  searchable (every word typed has to be in the conversation, in any order
  and on any line, and opening a result jumps to where they were said),
  shareable as text (a long one opens with its lines that had
  numbers in them, and a line with the question mark says "May not have
  been heard correctly"), can be given a name ("Visit to the doctor" (bikur etzel
  harofe)), list who took part, and open with a summary: length, how much
  each person said, speaking pace, longest turn, and every line with a
  time, an amount or a phone number in it, each a tap from where it was
  said. Phone numbers in captions stay on one line and are a tap from a
  call: Israeli ones, including the 1-700 and 1-800 numbers health funds and
  pharmacies give out, and ones with a country code or in the North American
  form ("+1 415 555 2671", "(415) 555-2671"). Star
  numbers such as *2700 stay text: iOS won't dial them from a link. A
  number is only linked when it has the right length for its prefix, so
  a date, an hour or a digit said next to it is never dialed with it.
  Holding a line copies just that line, to paste a phone number or
  an address somewhere else.
  Each conversation keeps the time zone it happened in, so times and days
  stay right in History and in shared text after travelling. (Recordings
  turned into text show positions in the file instead.)
  The list is grouped under "Today" (hayom), "Yesterday" (etmol), the
  weekday for the past week, and the date before that.
  The list reads a small summary per conversation, so it opens quickly
  even after months of daily use, and autosaving never stutters the
  captions. Old conversations can delete themselves after a week, a
  month, three months or a year (off by default); starred or named ones
  are always kept, and a change that would delete something asks first.
  If the phone fills up and saving starts failing, the caption screen says
  so, instead of conversations quietly going unsaved.
- **Turn a recording into text.** A voice note (WhatsApp's too), a
  recorded lecture or the sound of a video: share it to Ozen from another
  app, or tap "Transcribe a recording" in History. Ozen reads it a little
  at a time, so an hour-long lecture fits, cuts it at the pauses, and
  writes each stretch with the most accurate model already on the phone
  for the recording's language, even one too slow for live captions (or
  offers the download if there is none). The screen shows how far it has
  got, and it can be stopped. The text comes out as timed lines, saved to
  History under the file's name, and can be shared as text or as
  subtitles (.srt). Live captions and a recording can't use the model at
  the same time: Ozen asks to stop the captions first, and they come back
  by themselves when the recording is done, unless you stopped, started or
  paused them meanwhile. With sound alerts on, the phone
  keeps listening for sounds meanwhile (the screen says "Captions are paused
  while a recording is turned into text", and "Captions and sound alerts are
  paused while a recording is turned into text" when it cannot listen). If
  the end of a recording could not be read (or, on iPhone, the text stopped
  on a problem), History and text shared from it say
  "This transcript stops before the end of the recording, so some text is
  missing." The recording never leaves the phone.
- **Star what matters.** Hold a caption line to mark it as important
  (what the doctor said about the pills), copy it, or say who is talking.
  Stars are saved with the conversation, counted in the history list,
  marked in shared text, and one button steps through them later. One
  list gathers every starred line from every conversation, with the
  question mark on any the engine was unsure of, and can be shared as
  text. A search result opens at the lines it found,
  highlighted.

</details>

<details>
<summary><img src="docs/assets/icons/shield.svg" width="24" align="absmiddle" alt=""> <b>Privacy, the home computer and the cloud</b>: what leaves the phone, and only when you choose</summary>

- **Nothing leaves the phone unless you choose to send it.** No account,
  no company server. The exceptions are all explicit and off by default:
  your own home computer, cloud captions above, and a switch to let
  Apple's recognizer use Apple's servers when iOS has no on-device Hebrew
  model. Saved conversations and settings (names, voice prints) are part
  of the phone's own iCloud or computer backup when that is on, like any
  app's; the sound clips, the diagnostics journal and the models are kept
  out of it.
- **Your own computer as the recognizer (optional).** A Windows or Linux
  PC with an NVIDIA graphics card, at home, writes the captions instead
  of the phone: the phone sends its microphone to the PC and gets the
  words back, on the home Wi‑Fi or from anywhere with internet (through
  an encrypted `wss://` address). The PC runs the full-size Hebrew Whisper (ivrit.ai's large-v3,
  1.55 billion parameters, 16-bit) with beam search for each finished
  sentence, and the faster Turbo for the live words: 8.3% of words wrong
  on Hebrew conversation, against 8.9% for the phone's model, and 22%
  against 25% when the speaker sits across the room. Words appear about
  0.2 s after they are said; a finished sentence settles about 0.9 s after
  the speaker stops (on an RTX 2080 Ti). Setup is one double-click
  (`Ozen-Home-Setup.cmd` from the latest release) and pairing is a QR
  code (Android takes the same link, or the address and code typed in); away from Wi‑Fi it uses about 120 MB of mobile data an hour; if the PC can't be reached, the phone's own model carries on,
  once it has been downloaded as a backup (Settings → Home computer →
  "Download a backup to the phone"; without it captions wait for the PC,
  start again within about 15 seconds of it answering, and the status line
  offers the backup; sound alerts keep listening meanwhile; with Ozen out
  of sight or the screen off, the phone asks less often after two
  minutes, up to every five minutes, and asks at once when it joins a
  network or Ozen is back on screen; on an iPhone with sound alerts off,
  iOS may pause Ozen once it is out of sight, and then it asks again
  only when Ozen is opened).
  See [Home computer requirements](#home-computer-requirements) and
  `server/README.md`.
- **Optional cloud captions** for when the phone's models are too slow or
  lose track of several people talking: what is said goes to the cloud
  speech service chosen in Settings, [Soniox](https://soniox.com) (which
  writes the words as they are said, over one open connection),
  [Deepgram](https://deepgram.com), [OpenAI](https://openai.com),
  [Groq](https://groq.com), [ElevenLabs](https://elevenlabs.io),
  [Google Gemini](https://ai.google.dev),
  [Speechmatics](https://www.speechmatics.com),
  [AssemblyAI](https://www.assemblyai.com) (both also write as the words
  are said), or a Google model through
  [OpenRouter](https://openrouter.ai), with your own
  key pasted into Settings (stored only in the phone's Keychain, one per
  service), together with the names and important words lists so it can
  spell them. Which one? Soniox: the most accurate of the cloud services on
  ivrit.ai's public Hebrew leaderboard, and the cheapest, about 12 cents for
  every hour the captions run. To try the cloud for free, Deepgram: second
  best on that test, and a new account gets $200 of free credit with no
  card. Prices, languages, privacy and how to get each key:
  [docs/cloud-services.md](docs/cloud-services.md).
  Through OpenRouter, on twelve Hebrew test
  recordings its more accurate Gemini model got 24% of words wrong (the
  faster, cheaper one 29%) against 39% for OpenAI's Whisper large-v3 turbo
  and 60% for Whisper small, and puts each change of speaker on its own line. The
  phone's Hebrew-trained model was not in that test; on 60 other read
  recordings it made a third fewer mistakes than OpenAI's turbo (21%
  against 31%), so the cloud is no longer clearly the more accurate
  choice. Except on the services that keep one connection open
  (Soniox, Speechmatics, AssemblyAI), a sentence is sent again every few
  seconds while it is said; through OpenRouter the faster model costs about
  15 cents per hour of speech, the more accurate about twice that, and
  unbroken talk like the news up to about one and a half times as much,
  because a long sentence goes in pieces of a few seconds; off Wi-Fi that
  is a few hundred MB of mobile data an hour, up to about 500 MB. If the key
  stops working, the credit runs out or the internet goes, a Whisper
  model already on the phone takes over and the status line says so;
  captions don't stop for a billing problem.

</details>

<details>
<summary><img src="docs/assets/icons/recover.svg" width="24" align="absmiddle" alt=""> <b>Reliability</b>: recovery, downloads, the status line, the seven-day install</summary>

- **Recovers by itself.** A recognizer that drops out mid-conversation,
  an audio session that fails, or a model download that hit a dead Wi-Fi
  is retried automatically with growing delays, and the status line says
  so. Failures only a person can fix (a denied permission) never are.
  Retries wait out a phone call instead of burning attempts during it.
  A microphone that silently stops delivering audio (a Bluetooth hearing
  aid reconnecting, say) is noticed within seconds and restarted, instead
  of the screen saying "listening" over captions that never come.
- **A status control that always says what's happening** — asking for the
  microphone, downloading the model (with a percentage and the time left
  at its current pace), loading it,
  listening, paused, or exactly what failed and what to do about it
  (retry, open Settings, switch engine). First-launch model download is the
  slowest thing the app ever does and is never silent.
- **Downloads that can't get stuck.** A cut-off model download is told
  apart from a whole model and simply continues from where it stopped,
  instead of failing to load on every launch.
- **Downloads that don't eat the data plan.** On cellular or in Low Data
  Mode a model waits for Wi-Fi, says how big it is, and starts by itself
  when Wi-Fi arrives. "Download now" asks first; a setting allows it
  always. Meanwhile, where the phone's own recognizer (Apple's on the
  iPhone, Android's from Android 13) works on the phone alone for the
  spoken language, it can caption until the model is ready, which then
  takes over by itself at a pause in the speech.
- **Downloads that fit.** Free space is checked before a model download
  starts, with room left for the first load. A phone that's too full says
  how much to free (or to pick a smaller model), is never retried on a
  timer, and starts the download by itself when she comes back to the app
  with enough room. The model list marks the models that won't fit, and
  they can't be picked over the one that works. Switching to a model that
  still has to download while captions run asks first, since captions
  stop until it arrives.
- **Warns before the install runs out.** Installed with a free Apple ID,
  the app stops opening after seven days without a word. It reads its own
  provisioning profile, says on the caption screen two days ahead when that
  will happen ("Ozen will stop opening tomorrow at 07:24" (Ozen tafsik
  lehipatach machar be-sha'a 07:24)), and sends a reminder
  notification the day before, in daytime.

</details>

<details>
<summary><img src="docs/assets/icons/help.svg" width="24" align="absmiddle" alt=""> <b>Setup and help</b>: the first launch, twelve languages, diagnostics</summary>

- **First-launch walkthrough** in large type that explains the engines and
  the one-time model download before it happens, asks for the
  microphone with a reason, and asks for her name (with "Grandma" (savta) one tap
  away), so the name alert works from the first conversation instead of
  waiting for someone to find it in Settings. A phone set up before that
  page existed gets the same question as a card on the empty caption
  screen, until a word is added or it's turned down.
- **Twelve interface languages** (Hebrew, English, Arabic, Russian,
  Amharic, French, Spanish, Ukrainian, German, Portuguese, Simplified
  Chinese, Hindi), following the phone's language or a choice in Settings.
  Every piece of text is written as `tr(hebrew, english)`, with every other
  language drawn from a translation table keyed by the English text
  (`scripts/check-translations.py` checks both); Hebrew and Arabic read
  right to left, and each caption line reads the way its own words do.
- **The spoken language**, chosen in the first-launch walkthrough and in
  Settings apart from the interface language, from the same twelve. Hebrew
  keeps Ozen's Hebrew-trained model; the other eleven use the general
  Whisper Turbo model from its public page on Hugging Face (on Android,
  whisper.cpp's version, downloaded the first time captions start), and a
  home computer loads the general model while such a phone is connected.
  The suggested alert names are offered as said in the spoken language, and
  a lone English "you" is kept when the model is sure of it. Amharic
  captions are weak, as the general model handles it poorly, on the phone and
  on a home computer alike; a cloud service that takes Amharic may do better.
- **Diagnostics screen** with every pipeline counter (audio chunks, tokens,
  caption lag, restarts, speaker clusters), free space, memory use, a
  timeline of the last failures, retries, microphone stalls, phone calls
  and low-memory warnings with clock times, and one-tap copy of all of it
  for asking for help.

</details>

## Training a model that hears across the room

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/training-dark.svg">
  <img alt="Shipped 9 October 2026: Ozen's own speech model hears better from across a room and through noise, and the models will keep improving over time. It was trained on 265,000 hand-checked Hebrew clips heard through 60,000 simulated rooms; a new version ships only when it beats the current one on a fixed exam; $1.99 an hour on a rented RTX PRO 6000, paid from donated GPU credit." src="docs/assets/training-light.svg" width="100%">
</picture>

Ozen's own version of the speech model, trained to hear better from
across a room and through household noise, shipped on 9 October 2026 and
is the recommended model: on 700 test sentences heard across a room, in
household noise or beside a TV it gets 20.1% of words wrong, against 23.1%
for ivrit.ai's Turbo it was trained from, and clean speech is level (13.3%
against 13.1%). The models will keep improving over time. Each new version
sits the same fixed listening exam and replaces the current one only when
it does better. Training ran on a rented RTX PRO 6000 at $1.99 an hour,
paid from free GPU credit GarageFarm gave the project. The scripts are in
`training/`.

## Home computer requirements

Only for the optional home computer; the phone works on its own.

| | Minimum | Recommended |
|---|---|---|
| Graphics card | NVIDIA GTX 16-series or RTX 20-series or newer, 6 GB (e.g. RTX 2060) | NVIDIA with 8 GB or more (e.g. RTX 3060 12 GB, 4060, 2080 Ti) |
| What runs | The fast Turbo model for everything | Turbo for live words plus the full large-v3 for finished sentences (more accurate, most of all from across the room) |
| Disk | 7 GB free | 12 GB free |
| System | Windows 10/11 or Linux, with the normal NVIDIA driver | same |
| Connection | The phone reaches it on the same Wi‑Fi, or from anywhere through the free Tailscale Funnel the setup offers | same |

Older NVIDIA cards (GTX 10-series and earlier) have enough memory but lack
the fast 16-bit arithmetic the server uses, and AMD, Intel and Apple
graphics aren't supported. Memory in use is about 6.5 GB with both
models: 1.6 GB for Turbo and 3.1 GB for large-v3 at 16 bits, the rest the
work space of five-way beam search over 30-second windows and NVIDIA's
libraries. The Windows setup checks the card and the free space before
it downloads anything, and adds the full model on a card with 8 GB or
more. On Linux `server/setup.sh` makes the same two checks (and
`--service` starts it at boot), but the full model is added by hand (see
`server/README.md`).

Measured on rented cards (2026-09-27, the server's exact work on the same
100 Hebrew sentences: the full model with beam 5 for each finished
sentence, Turbo for live words; every card wrote the same text):

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/home-speed-dark.svg">
  <img alt="Home computer speed by graphics card, seconds per finished sentence and per live pass on the same 100 sentences: RTX 4090 0.33 and 0.12; RTX 3090 0.52 and 0.22; RTX 4060 Ti 0.69 and 0.27; RTX 3060 12 GB 0.77 and 0.34; RTX 2080 Ti (Linux) 0.79 and 0.27; RTX 3070 0.93 and 0.42; RTX 2080 Ti (Windows) 1.02 and 0.23." src="docs/assets/home-speed-light.svg" width="100%">
</picture>

<details>
<summary>The same numbers as a table</summary>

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

The two 2080 Ti rows are different computers, so the gap between them is a
hint that Windows adds overhead to beam search, not a clean measurement.

A faster card shortens only the final pass: words already appear about
0.2 s after they're said, and a sentence counts as finished after a 0.7 s
pause whatever the card. Beam search wider than 5 measured no more
accurate (beam 20: same 8.3% word error, 1.5 s per sentence instead of
0.9 s); Settings → Home computer → "Speed or accuracy" trades a little
accuracy for about 0.15 s at beam 1.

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

How to send a change: [CONTRIBUTING.md](CONTRIBUTING.md). Security problems:
[SECURITY.md](SECURITY.md).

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

## Installing on Android

Each release has `Ozen.apk`, built by `.github/workflows/release.yml` and
signed with Ozen's own key, for Android 8 or later on a phone with a 64-bit
processor:

1. On the phone, open the [latest release](https://github.com/arbelonson-source/ozen/releases/latest)
   and tap `Ozen.apk` to download it.
2. Open the downloaded file. Android asks whether to allow installing apps
   from the browser or the Files app; allow it, then tap Install.
3. Open Ozen. The walkthrough asks which language the people around you
   speak, then tests how fast the phone is and suggests a speech model.
   The first time captions start, Ozen downloads that model (574 MB for
   the recommended one; on a slower phone the walkthrough may suggest
   Small, about 190 MB, or Base, about 60 MB), over Wi-Fi unless
   "Download models on cellular data too" is on in Settings, and shows how
   far it has got; after that it works without the internet.

A newer `Ozen.apk` installs over the old one and keeps the conversations,
names and settings. The Hebrew model is Ozen's own, the same one the
iPhone uses, converted for whisper.cpp (a release of
[ozen-models](https://github.com/arbelonson-source/ozen-models/releases));
the other languages use whisper.cpp's general Turbo model from Hugging
Face.

## Installing on a phone without a Mac

Most people should get Ozen from the [App Store](https://apps.apple.com/app/id6821325968) instead. This is the
way to install it yourself.

`.github/workflows/release.yml` builds an unsigned `Ozen.ipa` on GitHub's
macOS runners and attaches it to a release. Signing and installing it with
a free Apple ID from a Linux machine is documented step by step, including
the three things that were broken along the way, in
[docs/sideloading-from-linux.md](docs/sideloading-from-linux.md).

**On iOS or iPadOS 26 and later, install with
[Impactor](https://github.com/claration/Impactor), not AltServer.** A build
signed by AltServer-Linux installs without an error but never opens: the
system rejects its signature before the app starts (`AMFI: code signature
validation failed` in the device log), so it looks like the app crashes on
launch and leaves no crash report. Confirmed on iPadOS 27 on 2026-09-27.

When she calls with a problem, [docs/troubleshooting.md](docs/troubleshooting.md)
says what every status message means and what to do about it, and how to
get the diagnostics report sent over.

## Status

The whole pipeline — permission, session, input listing, engine
preparation with progress, capture, tokens → segments, speaker clustering,
engine hot-swap, pause/resume, automatic recovery, every failure path —
lives in `OzenKit` as `CaptionPipeline` and is unit tested on Linux
against fakes, along with the alert matching, history, statistics,
vocabulary, model-download, recovery, battery, notification and layout
logic (over 1,900 tests). The platform layer (WhisperKit/Speech engines, real
audio capture, the speaker embedder) and the app's view model are built
and tested on CI's iOS Simulator, with the view model driven end to end by
the same fakes (about 220 more; the Simulator run repeats the portable
ones too).
The app has been installed and run on a real iPhone 15 Pro Max (iOS 18)
and an iPad (iPadOS 27). Actual Hebrew
transcription quality, external-mic behavior and speaker separation in a
real room are being verified by hand — see the design doc's [checklist](docs/superpowers/specs/2026-09-13-ozen-live-captions-design.md#testing-strategy).
Ozen's own version of the speech model, trained to hear across a noisy
room, has been the recommended model since 9 October 2026; see
[Training](#training-a-model-that-hears-across-the-room).

The Android version, a full Kotlin rewrite started on 10 October 2026,
ships in every release since build 119 as `Ozen.apk` (see
[Installing on Android](#installing-on-android)). The portable core and
the caption pipeline are ported (about 2,500 tests on the JVM), and
whisper.cpp runs on the phone with the same Hebrew model as the iPhone,
or with its general Turbo model for the other spoken languages, either
downloaded the first time captions start. The walkthrough, captions,
History, Settings, Diagnostics and typing a reply for the phone to say
are checked by about 400 tests on an Android emulator, with sound alerts
recognized by Google's [YAMNet](https://github.com/tensorflow/models/tree/master/research/audioset/yamnet)
(Apache 2.0) and speaker names from the same WeSpeaker CAM++ model as the
iPhone, both run on the phone with LiteRT. It has not been used on a real
phone yet, so expect rough edges; a Bluetooth headset's microphone
probably isn't picked up yet (nothing starts the headset's call audio). The plan and how far it has got are in
[docs/design/2026-10-10-android.md](docs/design/2026-10-10-android.md).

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
