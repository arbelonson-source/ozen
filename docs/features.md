# Everything Ozen does

The full list behind the [README](../README.md), by area. It describes the
code on the main branch. The latest released version is 0.4.0 (build 129);
what has landed since is in [the next version](#in-the-next-version) below
and in the [0.4.1 notes](release-notes/0.4.1.md). Most of the numbers here
are measured; the pages that show how are linked from
[How well it works](../README.md#how-well-it-works).

- [Captions](#captions)
- [Voices and microphones](#voices-and-microphones)
- [Alerts](#alerts)
- [Lock screen and coming back](#lock-screen-and-coming-back)
- [Talking back](#talking-back)
- [History](#history)
- [Privacy, the home computer and the cloud](#privacy-the-home-computer-and-the-cloud)
- [Reliability](#reliability)
- [Setup and help](#setup-and-help)
- [In the next version](#in-the-next-version)

At a glance: live captions that hold still; text from 20 to 64 points in
three colour schemes; who said what; any microphone; sounds and names that
buzz the phone; typed replies said aloud or shown huge; saved conversations;
captions that stay on the phone; an optional home computer. The newest two lines
stay readable on the lock screen. Twelve languages.

## Captions

_Live text that holds still, the speech models, the display._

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
  - A small question mark on lines the engine itself was unsure of, so you
    know when to ask again. With ivrit.ai's models that is one or two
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
    quarter hour with nothing said, while captions and alerts carry on).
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

## Voices and microphones

_Any microphone, who is speaking, the names to listen for._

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

## Alerts

_Your name, the doorbell, a smoke alarm, the battery._

- **Keyword alerts.** Your name, or any word you pick, buzzes the phone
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
  three quick taps for your name. The banner and flash also show over
  whatever screen is open, such as the keyboard for typing a reply. A
  lesser sound heard meanwhile (a kettle during a smoke alarm) still buzzes
  but doesn't take the alarm's banner or flash away. While captions wait to
  try again (the home computer asleep, the cloud out of reach, a model
  download being retried or waiting for Wi-Fi or for room on the phone)
  the microphone stays on for sound alerts alone,
  so a smoke alarm at night isn't missed because the computer was off.
- **Alerts reach you with the screen off.** With the phone in a pocket or
  locked, a sound alert or your name becomes a phone notification (once per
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

## Lock screen and coming back

_The lock screen, what you missed, nothing lost._

- **Captions on the lock screen.** While captions run, the newest two
  lines show on the lock screen as a Live Activity (with the Dynamic
  Island, the newest words show beside the camera while you are in another
  app, and the two lines when it is held open), each saying who is talking when
  speaker names are on and the voice is known, so the last sentence can
  be read without unlocking the phone. A call or a failure keeps it there
  and says why the lines stopped; if iOS closes the app it says the lines
  aren't updating rather than showing an old sentence as new, and after a
  quiet minute it says how long ago the last line was said. A line from
  before five quiet minutes never sits above a new one. Settings can
  turn it off, since anyone looking at the phone can read it.
- **Picks up where you stopped reading.** Captions carry on with the phone
  locked or another app open; coming back, a line across the captions marks
  where the ones you missed begin, with how many there are, and a button at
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

## Talking back

_Typed replies said aloud or shown huge, Siri, Control Center._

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
  full-screen pad in huge letters lets someone type to you where captions
  can't keep up, or turns what you typed upside down for the person facing
  you to read. Siri opens it straight away with "kitvu li be-Ozen" ("write to me in Ozen") in Hebrew or "Big text in Ozen" in English, and so can the Action button.
- **Siri and Shortcuts.** "Hey Siri, start captions in Ozen" (hey Siri,
  hatchel ktuviyot be-Ozen), "Stop captions" (atzor ktuviyot),
  and, to have the phone say something aloud, "tagid be-Ozen" in Hebrew or "Say with Ozen" in English; Siri then asks what to say.
  Each also in the feminine (hatchili, itzri, tagidi).
- **A start button in Control Center** (iOS 18): "Start captions" (hatchalat
  ktuviyot) opens Ozen and starts listening in one press. It can also
  replace the flashlight or camera button at the bottom of the lock screen.

## History

_Saved, searchable conversations and starred lines._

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

## Privacy, the home computer and the cloud

_What leaves the phone, and only when you choose._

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
  See [Home computer requirements](home-computer-requirements.md) and
  [`server/README.md`](../server/README.md).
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
  [the cloud services guide](cloud-services.md).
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

## Reliability

_Recovery, downloads, the status line, the seven-day install._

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
  timer, and starts the download by itself when you come back to the app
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

## Setup and help

_The first launch, twelve languages, diagnostics._

- **First-launch walkthrough** in large type that explains the engines and
  the one-time model download before it happens, asks for the
  microphone with a reason, and asks for your name (with "Grandma" (savta) one tap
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

## In the next version

These have landed on the main branch since 0.4.0 (build 129, 3 December
2026) and are not in the store apps yet. The store text for them is in
[the 0.4.1 notes](release-notes/0.4.1.md).

- **First captions while the model downloads.** Where the phone's built-in
  recognition works on the phone alone for the spoken language (iPhone, and
  Android 13 and newer), captions start at once with it and the speech model
  takes over at a pause when it is ready. On Android 12 and older, and for a
  language the phone cannot do offline, a small starter model (Base) writes
  the first captions instead. Stopping the captions, or turning the mobile
  data switch off, also stops the download that was started for them.
- **Carbon monoxide alarms.** Both phones listen for four short beeps, a
  pause, and again, and raise the same urgent alert as for a smoke alarm. It
  was tested only on made-up alarm sounds and can miss an alarm under
  background noise, so it must never replace a real alarm.
- **Smoke alarms heard more often.** Alarms that run a little fast, low
  pitched alarms and buzzers whose pitch shifts are heard; three-beep alarms
  under TV or talk are caught more often, though not all of them. Every night
  the same real alarm recordings and everyday sounds are replayed through both
  phones' detectors, and the check fails if a heard alarm is newly missed or
  an everyday sound newly sets off the alert
  ([the measurements](sound-alerts-measurement.md)).
- **Names in Hebrew and Arabic match every common spelling.** Final and
  non-final letters, pointed letters, quotation marks and the Arabic hamza
  and wasla forms match in name alerts and in History search, on both phones.
  A short name still does not match a longer one (Dan and Danny).
- **Keyboard on iPad and iPhone.** With a keyboard connected the caption bar
  stays on screen, and Esc closes Settings and a saved conversation.
- **Colours checked.** One shared table checks the contrast of every caption,
  speaker and banner colour pair on both phones, and the light theme's screen
  flash uses deeper shades.
- **Subtitles.** A saved conversation can be shared as subtitles (.srt) on
  both phones.
- **Camera light (iPhone).** A switch, off by default, blinks the camera
  light for emergency sounds and your name while Ozen is open.
- **Better speaker names.** A line that appears late keeps the person who
  said it, and a line split between speakers keeps each voice with its words.
- **Screen readers.** VoiceOver and TalkBack read each caption line in its
  own language, and announcements wait until a safety alert has finished.
- **Cloud captions come back** by themselves when the internet returns.
- **Home computer.** Ozen says when the home computer is out of date and
  says plainly what is wrong (a wrong pairing code, a port in use). Guessing
  the pairing code is slowed without locking out the real phone, and at most
  16 phones can use one computer at once.
- **Translations.** A check on every change makes sure every text exists in
  all twelve languages, and a separate meaning check found and fixed
  strings that said the wrong thing.
