# Where your words go

This page covers the audio, captions and settings Ozen uses, how long it
keeps them and [how to delete them](#how-to-delete-each-thing). It describes
[App Store version 0.4.4](https://apps.apple.com/app/id6821325968) and the
[GitHub release](https://github.com/arbelonson-source/ozen/releases/tag/v0.4.134)
of Ozen 0.4.6 (134) for iPhone and iPad and 0.4.134 for Android. Where the two differ, the text names the version.

## The short version

- The phone's own model makes captions locally. Ozen has no accounts,
  analytics or tracking.
- **Save conversations** starts on. Saved text and speaker details can
  go into [device backups or transfers](#saved-conversations).
- Cloud captions, your home computer and Apple's server fallback can
  receive live audio. All three are off by default.
- You choose whether to share a transcript, a diagnostics report or a
  sound clip. A [report](#the-diagnostics-report) can contain caption
  lines from problems you marked. Clips are shared separately.

## With the phone's own model

Once the model is ready you can caption offline. Ozen also uses the phone's
model to transcribe recordings and videos you open in the app. With saving
on, their text can appear in History under a title taken from the file name.
Deleting that text leaves the original recording alone.

Downloading a model requires internet access. Ozen's Hebrew models come
from GitHub. Other downloads come from Hugging Face, including Argmax's
WhisperKit models for Apple devices and ivrit.ai and whisper.cpp models
for Android. On Apple devices, the first load may also fetch a word list
and keep it for later. The download site can see your internet address.
The download sends no conversation audio or captions.

If you choose Apple's recognizer, Ozen requires on-device recognition
by default. **Allow processing on Apple's servers** (le'afsher ibud
be-shartei apel) in Settings lets it send audio to Apple when the device
cannot recognize the chosen language locally. If local recognition is
available, Ozen still uses it.

### Captions for sound from other apps on Android

On Android 10 or later, **Sound playing on this phone** asks for screen
sharing permission. Ozen takes only the audio. Calls and some apps block
capture. The same captioning choice applies as for your microphone. With
the phone's own model, audio stays on the phone. If you use cloud captions
or your home computer, that service or computer receives the audio from
the other app too. Stop captions to end capture.

### Speaking a reply on Android

Android builds 128 and 129 can use an online voice to read a reply
aloud. The speech service may send your text off the phone.

In builds 130 through 132, Ozen checks for an installed voice that the speech
service says can work offline. If Ozen can’t select one for your language,
the reply stays on screen and the speech service doesn’t receive the text.
The service controls how it processes any text it receives.

Use **Full screen, big letters** to show a reply without speaking it.

### What someone can see on a locked phone

In Settings, **Captions on the lock screen too** and **Alert on phone
when the screen is off** both start on. What appears depends on system
permissions and notification settings. A word alert can show the word
and part of the sentence, even with lock-screen captions off. Turn off
both options to keep those details off the lock screen.

## What Ozen keeps on the phone

| What | Where it lives | How long |
| --- | --- | --- |
| Saved conversations | Ozen's storage, including copies for search and previews | Until you delete them or automatic deletion runs |
| Settings, saved speakers' voice prints, names and alert words, word fixes | The current settings file in Ozen's storage | Until you change or delete them |
| Copy of damaged settings, which may contain names and voice prints | A separate file in Ozen's storage | Until you delete it or a later damaged file replaces it |
| The phone number of whoever set up the phone (build 132), if you add one | A separate file in Ozen's storage, outside backups | Until you clear it, or delete the app |
| Cloud keys and the home computer's pairing code | Apple Keychain or encrypted Android storage outside backups | Until you delete them |
| Up to three sounds heard while you were away | Sound type, time and an internal number in Ozen's storage | Up to 12 hours or until you return to the app |
| Sound from a marked problem | Short clips in Ozen's storage | The newest 5, subject to automatic deletion. From 0.4.5, a clip also goes when its conversation is deleted |
| The journal | One log file | About 500 lines, with older entries dropped first |
| Speech models | Ozen's storage | Until you delete the model |

### Saved conversations

Saved conversations include the words, speaker labels, times and time zone,
model or service, microphone, stars and title. The phone protects the files
after a restart until the first unlock.

**Save conversations** (shmirat shichot) in **History** (historia) controls
automatic saving to History. Turning it off leaves earlier conversations,
problem clips and [journal entries](#the-journal) in place.

From 0.4.5, turning saving off keeps that conversation as it was shown at
that moment. Later corrections from speech recognition can still appear on
screen but don’t change the saved copy. You can still correct a saved word,
star a line or rename a speaker.

In **Settings → Saved speakers**, [**Don't caption this person**](getting-started.md#when-someone-reads-the-captions-aloud)
is off by default. It filters live captions only. Ozen compares voices
on the phone and skips lines it matches to that person, including replies.
This can delay captions. A mistake can put their words on screen and in
History or hide someone else’s words. To show that person’s captions again,
turn the switch off. You can keep the saved voice.

The switch doesn’t mute the microphone. If you use a cloud service or a
home computer for captions, it still receives audio that can include this
person’s voice. Problem clips can include it too. Earlier conversations
stay unchanged. If you transcribe a recording, the person’s words can
appear in History and in text or subtitles you share.

**Automatic deletion** (mechika otomatit) in History defaults to **Never**.
You can choose a week, a month, 3 months or a year. Ozen keeps conversations
with starred lines or titles you give them and protects open conversations.
The same age limit applies separately to problem clips, even those from
a conversation with a star or a title. **Delete all**
removes even named, starred and current saved conversations, marked clips
and caption lines in the journal. Already visible captions can remain
on screen.

A title taken from a recording’s file name does not prevent automatic
deletion. Give the transcript your own title or star a line to keep it.

**iPhone and iPad.** If you back up to iCloud or a computer, the backup can
include conversations and settings, including names and voice prints.
Models, the journal and problem clips are excluded. Download the models again
after restoring.

**Android.** Ozen disables Android cloud backup. Phone-to-phone transfer
during setup may copy conversations, settings, voice prints, names, alert
words and word fixes. Ozen’s transfer rules exclude downloaded models,
the journal, clips, keys and pairing code. Download your models, enter
your keys and pair again on the new phone. Transfer behavior varies by
phone maker, so check before erasing the old phone.

If Android [build 129](https://github.com/arbelonson-source/ozen/releases/tag/v0.4.129)
closes at startup, update over your existing copy. Don’t uninstall Ozen or
clear its data. You could lose conversations, saved voices and settings.

Before sharing, check the text and file name. On Android, a long conversation
shared as a text file can include the title and the phone's date and time in
the file name. Deleting a conversation in Ozen cannot remove copies you
already shared.

### Recent sound

While captioning, Ozen holds up to 30 seconds of microphone sound in memory.
It uses this sound in two situations.

- **Catching up after a connection fails.** If cloud captions or a home
  computer drop out, a downloaded phone model can replay up to 20 seconds
  locally. If the cloud stops responding and the phone model is unavailable,
  a reachable, paired computer can take over. In that case the computer can
  receive the replay and live audio. Some of those seconds may already have
  reached the cloud service.
- **Marking a problem.** Choose **Mark a problem now** (lesamen be'aya achshav)
  in **Diagnostics** (avchun) or mark a line from its menu. Only when **Save
  conversations** is on can Ozen save the recent sound as a clip. It keeps
  up to 5 clips and drops the oldest first. You can share each clip separately.

### Voice prints

When you add a speaker, Ozen saves a list of numbers describing the voice
alongside the name you typed. It does not keep the enrollment recording.
If you import a recording, the original stays where you kept it. The
numbers are part of the settings, with the same backup and transfer rules
as conversations.

Deleting a saved speaker removes their voice prints from the current
settings. Earlier conversations can still show the name in History, search
results and exports. Delete any conversations you no longer want to keep.
Copies you already shared stay with their recipients.

If Ozen resets damaged settings, the old file can still hold names and
voice prints, including those of someone you later delete. To remove
that file, open **Settings → Saved speakers** and tap **Delete damaged
settings copy**, then **Delete**. This leaves your current settings and
saved speakers in place. The button appears only when Ozen finds a copy.

### The journal

The journal is a short list of what happened to the captions (started,
stopped, the microphone changed, an error). It stays out of backups, and
nothing sends it anywhere by itself.

Ozen checks **Save conversations** when you mark a problem. If it’s on,
the journal can keep up to four of the newest lines from the caption
screen, even a line that’s still changing. Marking an older line from its
menu can add it as a fifth line. Before 0.4.5, if you had turned saving
back on, the lines and any [sound clip](#recent-sound) could include
speech from when saving was off. From 0.4.5 they don’t. The clip holds
only sound heard since the current conversation began, and turning saving
on or off begins a new one. So do clearing the captions and a long pause.

With saving off at the time of the mark, Ozen adds technical details
without new caption lines or a clip. Earlier marks can still appear in
a [diagnostics report](#the-diagnostics-report).

### Sounds heard while you were away

While Ozen is off screen, it keeps up to three different sound alerts.
It keeps the latest alert of each kind and gives priority to more important
sounds, then to newer ones. Each record contains the kind of sound, the time
and an internal number. It contains no audio. Ozen clears these records when
you return and ignores records older than 12 hours. On screen, a new doorbell
can replace an earlier doorbell without clearing a missed smoke alarm.

### Cloud keys and the pairing code

On iPhone and iPad, Ozen stores each service's key and the home computer's
pairing code in the Keychain for this device only. Android encrypts them
using the Android Keystore and keeps them outside backups and phone-to-phone
transfers. On both platforms you need to enter your keys and pair again
on a new device.

The settings file can hold the home computer's address and certificate
fingerprint. The pairing code is stored separately.

From 0.4.3, whoever sets up the phone can add their own phone
number. If captions stop for something only they can fix, a button opens
the messages app with that number and a short text about the problem.
Nothing is sent until you send it. Ozen leaves the number out of
diagnostics reports and problem marks.

## How to delete each thing

| To delete | Where |
| --- | --- |
| One conversation | In **History** (historia), swipe on iPhone or iPad or press and hold on Android, then choose **Delete** (mechika). From 0.4.5 this also deletes sound clips from problems marked in it |
| Every conversation | **History** → **Delete all** (mechikat ha-kol). This also deletes marked clips and caption lines in the journal |
| Old conversations, automatically | **History**, then **Automatic deletion** (mechika otomatit). Choosing a shorter time asks first when it would delete something now |
| One saved speaker's voice prints | **Settings** (hagdarot) → **Saved speakers** (dovrim shmurim). On iPhone or iPad, swipe the name to reveal **Delete**. On Android, look beside or below the name. Tap **Delete**, then confirm with **Delete** |
| One marked-problem clip | **Settings** → **Diagnostics** (avchun). Swipe the clip on iPhone or iPad or press and hold on Android, then choose **Delete** |
| Caption lines in the journal | **Diagnostics** → **Delete the caption lines kept here** (mechikat shurot ha-ktuviyot she-nishmeru kan). It shows only when there are some |
| The phone number of whoever set up the phone (build 132) | **Settings** → **Your phone number** (mispar telefon le-kabalat hoda'ot). Clear the field |
| A cloud key | **Settings** → **Cloud transcription** (timlul ba-anan) → **Delete key** (mechikat ha-mafteach) |
| The home computer's pairing code | **Settings** → **Home computer** (ha-machshev ba-bayit) → **Delete code** (mechikat ha-kod) |
| A speech model | Stop captions. On iPhone or iPad, open **Settings** → **Model**, swipe the model and choose **Delete**. On Android, use **Delete** under **Speech model on the phone** in Settings |

From 0.4.3, if **Delete all** leaves marked clips on your phone, you can
retry it even when History is empty. Clear the search and any speaker filter
first. **Trying again also deletes any conversations saved since the first
attempt.** From 0.4.5, Ozen also tries again by itself, and your words are
deleted even if the phone can’t open the folder with the clips. In earlier
versions you can delete the clips one at a time in **Diagnostics**.

Deleting one conversation also asks Ozen to remove its caption lines
from the journal. In 0.4.1 and 0.4.2, if the phone cannot finish that step, the
lines can remain in Diagnostics after the conversation disappears from
History. Build 132 retries the cleanup if it fails. Check the text before
sharing a report. Before 0.4.5, delete any problem clip separately.

From 0.4.5, deleting one conversation, by hand or by its age, also
deletes the sound clips from problems marked in it. If the phone can’t
remove a clip, the words still go, History says **Deletion failed** and
Ozen tries again later. Clips saved by earlier versions don’t say which
conversation they came from. They stay until you delete them, use
**Delete all**, five newer clips replace them, or they pass the automatic
deletion limit.

The rest of the journal has no delete button. Deleting the app removes its
files, but Keychain items can remain on Apple devices. Delete the keys and
pairing code first.

## With a cloud service

Choose a service in Settings and enter your own key. Ozen checks the key
with the service without sending audio. During captioning, audio goes
directly to the service you chose. Ozen runs no relay. If you choose
OpenRouter, it passes the audio on to Google for Gemini.

The service can also receive spelling hints from **Names and special words**
and enabled alerts in **Important words**. An alert phrase can be sent even
if nobody has said it. If you put a phrase on both lists, switching off
the alert leaves it in **Names and special words**, so it can still be sent.

- Soniox, Speechmatics and AssemblyAI receive less audio during long quiet
  periods than in build 129, which streamed continuously. They can still
  receive sound just before and after speech. If the room stays quiet,
  Ozen sends a short sample from the microphone about every five seconds
  to keep the connection open. Background noise can keep audio streaming
  even when nobody speaks.
- Other services receive clips when Ozen detects speech. Clips can include
  surrounding sounds. Some services receive an unfinished sentence several
  times as it grows.

The provider's terms govern storage and review. For example, on Gemini's
free plan, human reviewers may see submitted material. Check
[what each service receives](cloud-services.md#what-happens-to-the-audio)
before choosing one.

If the key fails, credit runs out or the connection drops, a downloaded
model can take over. The status line shows the change. A connection failure
can also trigger [replay to a paired computer](#recent-sound).

## With the home computer

You choose the computer by scanning its QR code or entering its address
and pairing code in **Settings** → **Home computer** (ha-machshev ba-bayit).
Use **Test connection** (bdikat chibur) to check it. Keep the QR code and
pairing code private. Anyone who can reach the server and has the code can
use it.

- **At home**, the setup's encrypted Wi-Fi QR code includes the computer's
  certificate fingerprint. The phone checks that certificate on the encrypted
  connection (port 8766 by default) before sending the code or audio.
- **A typed home address or an older pairing**, from 0.4.5, also tries an
  encrypted connection first. The phone accepts the certificate it gets on
  that first connection and remembers it, so it can't check then that the
  computer is yours. Scanning the QR code can.
- **If no encrypted connection is available**, Ozen asks before it connects
  without one. If you refuse, it sends no sound or code. If you agree,
  someone on the network who can read the traffic could get the audio, names
  and code. Ozen remembers your yes for that address, also on other networks.
  Before 0.4.5, typed addresses and older pairings are unencrypted without a
  question. Ozen restricts plain connections to local and Tailscale addresses.
- **Away from home**, Tailscale Funnel makes a public `wss://` address.
  The encrypted connection ends at Funnel on your computer. The pairing
  code is still required. See the [home computer guide](home-computer.md)
  and [server setup instructions](../server/README.md).

When connecting, Ozen sends the pairing code, language, app and operating
system versions. For captions, it sends microphone audio and can include
the same spelling hints as cloud captions. The computer returns text.
It logs connection details such as network address, purpose, duration and
line count without saving the audio or words. A diagnostics report you
choose to send there is saved separately and may include marked lines.

## The diagnostics report

Ozen never sends a report automatically. In **Settings** (hagdarot) →
**Diagnostics** (avchun), check the journal before choosing how to share.

- **Send report** (shlichat ha-doch) opens the phone's share sheet. You pick
  where it goes, such as a messaging app.
- **Copy report** (ha'atakat ha-doch) puts the text on the clipboard. On an
  iPhone or iPad it stays on that device, and the clipboard drops it after ten
  minutes.
- **Send the report to the home computer** (shlichat ha-doch la-machshev
  ba-bayit) shows only when a home computer is set up. The computer saves it
  in its reports folder and keeps the newest 50.

**Check for words you marked.** A report from Diagnostics includes the
journal, which can contain caption lines from several problems. The
**Send to whoever helps you** button immediately after marking a problem
includes caption lines only from the most recent mark. You can
[delete the journal's caption lines](#how-to-delete-each-thing) before
creating a report.
From 0.4.5, reports leave out lines from deleted conversations, from
conversations closed when you turned saving off, and words said while
saving was off.

Reports contain technical details and recent events. Depending on the
device these include the app and system versions, device type, install
expiry, engine, model, language, audio levels and duration, speaker and
word counts, alert and history settings, display size, battery, storage,
memory, temperature, connection type and errors with saving, notifications
or lock-screen captions.

Microphone names and the home computer's address can reveal personal
names. A report can also show when a sound was heard, even if the match
was too weak for an alert. Reports can include up to 10 recent app exits
recorded by Android or up to 20 crash and performance entries Ozen stores
locally on Apple devices.

The report omits audio, full conversation files, voice prints, saved name
and alert lists, service keys and the pairing code. It can say whether a
code is saved. Sharing a clip takes a separate action.
