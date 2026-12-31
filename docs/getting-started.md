# Getting started with Ozen

For the person who will use Ozen, and anyone helping to set up the phone.

Get Ozen free from the [App Store](https://apps.apple.com/app/id6821325968)
for iPhone and iPad (iOS or iPadOS 17 or later), or follow
[Installing on Android](install.md#android) for 64-bit
Android 8 or later.

This guide covers App Store version 0.4.1 and
[GitHub build 130](https://github.com/arbelonson-source/ozen/releases/tag/v0.4.130).
Check **Settings → About → Version** in Ozen. On iPhone and iPad,
you’ll see `0.4.1 (130.15.1)` for the App Store release or `0.4.1 (130)`
for the GitHub download. Android shows `0.4.130`. If you installed
Ozen from an app store, update it there.

**Android build 129 (`0.4.129`) can close at startup.**
[Update Ozen over your existing copy](install.md#android). Do not
uninstall it or clear its data. You could lose saved conversations,
speakers and settings.

[Changes since build 129](#changes-since-build-129) include a setting
for [someone who reads the captions aloud](#when-someone-reads-the-captions-aloud).

After setup, go straight to [the caption screen](#the-caption-screen),
[screen reader settings](#with-a-screen-reader), [typing a reply](#typing-a-reply)
or [finding a conversation](#history).

## What Ozen does

Ozen turns speech into large captions for people who are deaf or hard of
hearing. In Settings, choose **Spoken language** for the conversation and
**App language** for the buttons and menus. Both lists offer twelve languages.
For example, you can keep English menus while reading Hebrew captions.

With a downloaded model, Ozen can caption offline. A home computer or a
cloud service is optional. See [where your words go](privacy.md) before
choosing one. Ozen saves conversations on the phone by default. You can
turn off **Save conversations** in [History](#history).

## The first launch

Connect to Wi-Fi before you start. Swipe between pages or tap **Next**
(ha-ba). **Skip** (dilug) ends the walkthrough, but may take you to the
language choice first if your menus and spoken language differ. On iPhone,
answer the permission questions on the microphone page before skipping.

On iPhone and iPad, there are six main pages. Two more screens let you
pick a speech model and set up name alerts. Counting these optional
screens, there are eight when you use a downloaded speech model and
seven when you choose another method. In that case page 5 is left out.

1. **See every word** shows a sample conversation. Tap **How it works** for tips
   about speaker names, alerts and replies. Tap **Start** to continue.
2. **Which size is comfortable to read?** Move the slider to preview the text.
3. **Which language do people around you speak?** Select the language of
   the conversation. Hebrew is selected initially. To change it later,
   open **Settings → Spoken language**.
4. **One-time setup** lets you choose how to write captions.
   If someone already paired a [home computer](home-computer.md), you can
   leave it selected.
5. **Choose the speech model** opens from the previous page. You can
   check the suggested download and [choose a model](#the-speech-model)
   that fits your phone. Tap **Done** to return to setup.
6. **The microphone** asks for permission to listen and explains
   notifications.
7. **Ready** shows your choices. Tap **Start** (hatchala) to finish or
   open the name alert screen first. Once Ozen is listening, ask someone
   nearby to say a short sentence. If words are missing, try moving the
   microphone closer.
8. **When you’re called** opens from the summary. You can
   [add your name](#your-name) for alerts, then tap **Done** to return.

On Android, the seven pages begin with **Ozen** and **How it works**.
**The speech model** comes directly after the language choice. There is
no **One-time setup** page. The microphone page has separate **Approve
the microphone** and **Approve notifications** buttons when permission
is needed. Name alerts come before the summary.

To repeat these steps, choose **Show the initial walkthrough again**
(lehatzig shuv et ha-hesber ha-rishoni) near the bottom of Settings.

### The speech model

On iPhone, choose **Accurate Hebrew (recommended)** (ivrit meduyeket,
mumlatz) to download a speech model. For another language, the option
is **Accurate (recommended)**.

**No download** (bli horada) uses Apple’s built-in recognition. Support
depends on your language and iOS version. For example, some iOS versions
cannot recognize Hebrew on the device. If you enable **Allow processing
on Apple’s servers**, Apple can process speech online when on-device
recognition is unavailable.

For a downloaded model, check the suggested model’s size and speed. Tap
**Test this phone** to check performance or **Keep the recommended model**
to continue. If space is tight, free the amount shown or choose a smaller
model. To change models later, use **Settings → Whisper → Model** on
iPhone or **Settings → Speech model on the phone** on Android.

Amharic captions are often wrong on both phones and home computers.
For Hindi, avoid Tiny, Base and Small. Even Turbo makes frequent
mistakes. A home computer may help with Hindi. For either language,
consider a [cloud service](cloud-services.md) that supports it.
Confirm important details with the speaker.

**While the model downloads**

- Keep Ozen open. The status button shows progress. Setup can take a few
  minutes. For example, Ozen Turbo Hebrew on iPhone is about 819 MB.
- If you see **Waiting for Wi-Fi to download the language model**, the
  download can start automatically when unmetered Wi-Fi is available.
  Tap the status button to approve mobile data instead. Check the size
  first because your carrier may charge for the download.
- On iPhone or Android 13 and later, if your phone supports offline
  recognition for this language, you may see **Captions now, with the
  phone’s built-in recognition**. You can start reading while you wait.
  Early captions may be less accurate. Ozen switches to your chosen model
  when it is ready. Otherwise, wait for the model to finish downloading.

**In development.** On Android, if you choose a different speech model,
Ozen can remember it’s waiting for Wi-Fi when you reopen the app. On
iPhone and iPad, turning off mobile data for downloads can stop a
download already using it.

### The microphone

Ozen needs the microphone to hear the conversation. On iPhone, tap **Next**
(ha-ba) and answer the permission question. On Android, tap **Approve the
microphone**. When you use the phone's own model, speech stays on the
phone. [Marking a problem](#starring-lines-and-naming-speakers) can save
a short audio clip.

If you declined, try **Approve the microphone** again on Android if it
appears. Otherwise, tap **Open phone settings** (ptichat hagdarot
ha-telefon), turn the microphone on for Ozen, and come back. On iPhone,
Ozen checks again when you return. You can also tap **No microphone
access** (ein gisha la-mikrofon) on the caption screen to open iOS Settings.

### Notifications

Notifications let Ozen tell you about a doorbell, an alarm or your name
when the phone is locked. After allowing microphone access, tap **Next**
on iPhone or **Approve notifications** on Android if offered. You can
still use captions if you decline. **Open phone settings** lets you
change your answer later.

### Speech recognition

The first time Ozen uses Apple’s built-in recognition, iOS may ask for
speech recognition permission. This is separate from microphone access.
If you declined, tap **No speech recognition permission** (ein ishur
le-zihuy dibur) on the caption screen to open iOS Settings.

### Your name

The screen called "When you're called" has a box, **Your name** (ha-shem
shelachem), and a button, **Add** (hosafa). Type the name as people say it,
in the letters the captions use. When the captions are in Hebrew, use Hebrew
letters. Tap **Add**. Ozen can mark the line and vibrate when it hears
the name. On iPad the screen edge flashes yellow instead. Recognition
can miss a name, especially if it is written in a different alphabet.
Use **Settings → Alerts → Important words** to add or remove words later.

## The caption screen

The latest words appear at the bottom. A line can change while someone
is speaking. A question mark flags a line Ozen is unsure about. Dots can
mark individual words. Even an unmarked line can be wrong, so check names,
times and amounts with the speaker.

**In development.** Tap the question mark to have the phone ask the
speaker to repeat the line. This works when a suitable voice is available.
You can still press and hold a line and choose **Ask them to repeat that**.

**In development.** If you’re setting up Ozen for someone else, enter
your own number in **Settings → Your phone number** on their device.
For some problems, such as a rejected home computer pairing code, the
caption screen offers **Text whoever set up the phone**. Tap it to open
a draft in the messaging app. Review the message and decide whether to
send it. Clear the field in Settings to remove the number.

Scroll up to reread without pausing the microphone. Tap **To the last
line** to catch up. If more words arrive, the button shows a count such
as **3 new lines**. If you lock the phone or switch apps for at least
15 seconds and two or more lines appear, tap **What was said meanwhile**
to jump to the first line you missed.

**Controls near the bottom**

- **Microphone** (mikrofon). Shows which microphone is in use, such as
  the phone's own, AirPods or a wired one. Tap it to choose another.
- **Pause captions** stops live captions. Tap **Continue captions** to
  resume or **Start captions** if they are off. Check the status nearby
  if the button offers help with a problem instead.
- **Say** (lehagid) opens [the reply screen](#typing-a-reply). If Ozen
  is speaking, the same control stops the voice.
- **Clear** (nikuy) starts a fresh screen. It is unavailable when the
  screen is empty. If saving is on, Ozen tries to keep the lines in
  History first. Read any warning about unsaved lines before clearing.
- **History** on Android opens [saved conversations](#history).
- **Settings** (hagdarot).

When you follow the newest line, the controls can slide away after a
few seconds. Touch the screen or tap the up arrow (**Show the buttons**)
to bring them back. They stay visible with VoiceOver or Switch Control
on iPhone and with TalkBack on Android. To keep them visible at all times,
including with Voice Control, turn off **Settings → Display → Hide the
buttons while captions are running**.

On iPhone you can also [use Siri or a shortcut](#the-lock-screen-siri-and-the-action-button)
to stop captions.

**If cloud captions stop**, check your connection and return to Ozen.
A problem with the cloud key or credit needs to be fixed in Settings.
See [Troubleshooting](troubleshooting.md) for the message on your screen.

### Text size

Spread two fingers on the captions to enlarge them or pinch to shrink
them. A label shows the size. In **Settings → Display**, move the
**Text size** slider (godel text) from 20 to 64 to preview a sentence.
Tap **Back to the usual size** to reset it. On iPhone the usual
size follows the phone’s text size until you set your own.

Try **Bold text** or change **Colors**. Choose **White on black**,
**Yellow on black** or **Black on white**. **Ocean** uses pale text on
deep blue. **Paper** uses dark text on warm cream. Choose **Match the
phone (light or dark)** to follow the phone’s light and dark modes.

### Numbers stand out

Times, quantities and phone numbers can appear in a heavier weight and
a second color. With **Yellow on black**, numbers are white and get a thin
white box when the line is finished.

Digits stand out in every language. Ozen also highlights number words
such as “platform three” in Hebrew, English, Spanish, Russian, French,
German, Portuguese, Ukrainian and Arabic. To change this, open
**Settings → Display** and use **Bold numbers (times, amounts, phone
numbers)** (hadgashat misparim).

### With a screen reader

With VoiceOver or TalkBack on, Ozen announces finished lines automatically.
It uses the caption language for speech and the app language for labels.
For example, you can hear Hebrew captions while navigating English menus.

- To read at your own pace, open **Settings → Display** and turn off
  **VoiceOver reads new lines aloud** or **TalkBack reads new lines aloud**.
  Alerts can still be announced. Doorbell, alarm and name alerts take
  priority over ordinary notices.
- To change microphones, find **Choose microphone**. To catch up after
  scrolling back, find **To the last line** or the count of new lines.

**In development.** On iPhone and iPad, use the VoiceOver rotor on the
live caption list. Choose **Starred lines** and swipe up or down to move
between lines you marked. To jump to the start of each speaker’s turn,
turn on **Settings → Display → Show speaker names** and choose
**Speaker turns** in the rotor.

### Typing a reply

Tap **Say**. Type what you want to say in the box, then tap **Play**
(hashma'a). The phone says it aloud. While it talks, the captions pause, so
the phone does not caption itself, and they come back by themselves. Tap
**Stop** (atzira) to cut it off.

Under the box are **Quick phrases** (mishpatim muchanim), ready sentences you
can tap to say at once. **Edit** (aricha) lets you add phrases or restore
the original ones. If the phone has no voice for the language, the screen
says so and where to add one. On an iPhone with iOS 26 or newer it is
Settings → Accessibility → Read & Speak → Voices. On older iOS it is
Settings → Accessibility → Spoken Content → Voices. On Android the screen
shows the note (for example "No voice for … is installed on this phone, so
these phrases can't be read aloud.") with an **Open phone settings** button,
which opens the phone's text-to-speech settings where it can.
Choose a voice for the language and download its offline data.
Android builds 128 and 129 can still use an [online voice](privacy.md#speaking-a-reply-on-android).
In build 130, Ozen skips voices that the speech service says need internet access.

**Full screen, big letters** (masach male be-otiyot gdolot) opens a pad that
fills the whole screen with huge letters. Hand the phone to the other
person so they can write to you. Tap **Flip** (hipuch) to turn the text
toward the person sitting opposite you, then **Back** to turn it around.
You can also **Clear** (nikuy) the text, **Speak** (hashma'a) it if a
voice is available, or **Close** (sgira) the pad.

### Starring lines and naming speakers

Press and hold a caption to open its menu.

- **Mark as important** (simun ke-chashuva) stars the line. Tap the same
  item again (it then says **Remove mark**, bitul ha-simun) to take the
  star off.
- **Ask them to repeat that** (levakesh she-yachzeru al ze) has the phone
  say that request aloud. It shows only when the phone can speak.
- **Who is speaking?** (mi medaber?) lets you type a name. Ozen uses
  the name when it recognizes that voice. If it has not identified the
  speaker yet, try again after the person has spoken a little longer.
- **Fix a word** (tikun mila) corrects a finished line. Turn on **Fix it
  every time** if you want Ozen to apply the correction to future matches.
- **Copy** (ha'atakah) copies the line. On iPhone and iPad, paste it
  on the same device within ten minutes.
- **In development.** Ozen asks Android to hide the preview when you
  copy a caption. The words are still on the clipboard.
- **Open the whole conversation, to share or search** appears when a
  saved conversation is available for that line.
- **Captions not good? Mark a problem** (ha-ktuviyot lo tovot? lesamen
  be'aya) saves details on the phone. With conversation saving on, these
  can include recent lines and up to 30 seconds of sound. With saving off,
  marking a problem saves neither lines nor audio. **Send to whoever helps
  you** opens the share sheet for the diagnostics report, which can include
  caption lines. You choose whether to share it. Sound clips are shared
  separately from **Settings → Diagnostics**. See [Troubleshooting](troubleshooting.md).

If two people speak without a pause, a short answer can stay on the
previous speaker’s line, especially if Ozen has not heard the new voice
before.

Speaker names can be turned on or off with **Show speaker names** (hatzagat
shemot ha-dovrim) in Settings, under Display.

### History

On iPhone or iPad, open **Settings** and tap **Previous conversations**
(shichot kodmot). On Android, tap **History** on the caption screen.

**Find a line**

1. If you remember who was speaking, tap their name above the list to
   filter conversations. Tap the name again to remove the filter.
2. Type words into **Search what was said**. Open a result to jump to
   the first matching line. **Next match** moves to the others.
3. In a conversation, tap a line under **Numbers mentioned** to see a
   time, amount or phone number in context. **Summary** shows how much
   each person spoke.
4. Clear the search to see **Starred lines** (shurot mesumanot) if you
   have starred any saved lines. Tap a line in the list to open the
   conversation at that point.

**Choose what to keep**

- Turn off **Save conversations** (shmirat shichot) to stop saving new
  conversations. Earlier ones stay until deleted. Saved conversations
  can be included in iCloud or computer backups on iPhone. Android cloud
  backup is off for Ozen.
- **Automatic deletion** starts at **Never**. If you set a time limit,
  Ozen keeps conversations with a starred line or a title you gave them
  using **Name this conversation**. A speaker’s name alone does not do this.
- **Delete all** (mechikat ha-kol) removes every saved conversation,
  including the current one and those you named or starred. It also
  tries to remove marked-problem audio and the caption lines kept in
  Diagnostics. You cannot undo it. Clear any search and speaker filter
  first. In 0.4.1, if History is empty and a clip remains, delete it in
  **Settings → Diagnostics → Sound from marked problems**.
- **In development.** If **Delete all** leaves a marked clip behind,
  you can [try again](privacy.md#how-to-delete-each-thing) even when
  History is empty. You can also use **Delete all** if none of the
  conversations open. This also deletes any new conversations.
- To remove just one conversation, open it and choose **Delete**. This
  leaves any sound clips you saved when marking a problem. You can
  [delete those clips separately](privacy.md#how-to-delete-each-thing)
  in **Settings → Diagnostics → Sound from marked problems**.

**Recordings and times**

With the search cleared, choose **Transcribe a recording** to pick an
audio or video file. The recording stays on the phone. Live captions
pause during transcription. If Ozen cannot read the end, or an error
stops transcription early on iPhone, History and the start of the
shared text warn that some words are missing.

Recording times show positions in the file. For live conversations,
History and shared text keep the date and time where the conversation
took place, even after travel. Older conversations without a saved time
zone use the phone's current one.

## The lock screen, Siri and the Action button

**Captions on the lock screen.** Ozen can show the latest lines in a
Live Activity on iPhone or a notification on Android. This is on by
default. Anyone looking at the locked phone may be able to read them.
For privacy, open **Settings → Display** and turn off **Captions on the
lock screen too** (ktuviyot gam be-masach ha-ne'ila).

If Live Activities are off for Ozen, its Settings page offers a button to
open the iPhone settings. If you see **Captions aren’t updating. Open
Ozen.**, the words may be out of date. The warning appears above the
lines so VoiceOver reads it first.

**Siri and Shortcuts.** Try “Hey Siri, start captions in Ozen” or “Hey
Siri, stop captions in Ozen”. Stopping saves the conversation in History
if saving is on. With “Hey Siri, say with Ozen”, Siri asks what to say.
You can use these commands in Hebrew or English, from the lock screen
or in Shortcuts automations. For examples, open **Settings → Siri and
shortcuts** (Siri ve-kitzurim).

**The Action button.** One of Ozen's shortcuts opens the big-letters pad
straight away, so someone can write to you when the captions cannot keep
up. On an iPhone with an Action button, the iPhone's own settings let you
give that button a shortcut. Pick the Ozen one for the big-letters pad.

**Control Center.** On iOS 18 or later, a **Start captions** button
(hatchalat ktuviyot) opens Ozen and starts listening in one press. To add
it, press and hold an empty spot in Control Center and search for Ozen. It
can also replace the flashlight or camera button at the bottom of the lock
screen.

<a name="changes-in-development"></a>

## Changes since build 129

<a name="in-the-source-after-build-129"></a>

### History and cloud captions

- **Long conversations.** On iPhone, the lines appear first, followed by
  the summary, numbers and remaining search results.
- **Subtitle files.** Open a saved conversation and choose **Share as
  subtitles (.srt)** to export a timed subtitle file. Check the text
  before sharing.
- **In development.** When you share subtitles for a recording from
  History, Ozen uses the end time saved for each line when available.
- **Cloud interruptions.** After a temporary outage, Ozen retries when
  the connection returns. Sound alerts can keep working if enabled. With
  alerts off and the screen locked, you may need to wake the phone on
  Android or reopen Ozen on iPhone. A rejected key or exhausted credit
  still needs attention in Settings.

### When someone reads the captions aloud

Open **Settings** and scroll to **Saved speakers**, or tap the list icon
(**Settings sections**) and choose **Saved speakers**. If the reader isn’t listed, choose
**Add speaker**. Captions and sound alerts pause while Ozen records the sample.
Enter a nickname and tap **Record and save (30 seconds)**.
Allow microphone access if asked. Once recording starts, have only the
reader speak naturally for the full 30 seconds.

**In development.** On iPhone and iPad, **Add from existing recordings**
also accepts voice messages saved as Ogg Opus files.

Under the reader’s name, turn on **Don't caption this person**. It’s off
by default for each person.

**In development.** If Ozen warns that it cannot recognize a hidden
voice, the reader’s words may still appear with the switch on. Choose
**Add speaker** and use the same name to record a new sample. Do the
same if the switch is dimmed or Ozen often misses the reader’s voice.
A second sample in the room where you use captions can help.

The switch filters live captions only. It can hide the reader’s own replies.
Earlier conversations stay as they were. Recordings can still contain
the reader’s voice, and **Transcribe a recording** can show their words.
**Show speaker names** is on by default and only controls the labels.

Ozen remembers the choice for all [voice prints](privacy.md#voice-prints)
under that name, including any you add later. If you saved the reader’s
voice under more than one name, turn on the switch for each name.
Merging names with different settings turns the switch off. Check it
again under the combined name.

Tap **Close** on iPhone or iPad, or use **Back** on Android. Ask
someone else to say a short sentence. Wait for the words to appear,
then have the reader say them aloud once. The first caption should
stay on screen without a second copy.

Live captions may take a few seconds longer while Ozen checks the voice.
It skips lines it recognizes as the reader’s. If the voice is unclear,
it may also skip a repeat of a recent caption. Ozen can still mistake
one voice for another and show the reader’s words or miss a reply.

To check the voice match, have the reader ask a new question and the
other person answer right away. Only the answer should appear. Check
for the same result if the phone takes over from a home computer.

Ozen matches voices on your device. If you use a cloud service or home
computer for captions, [it still receives the reader’s audio](privacy.md).

If the words start to repeat, tap **Pause captions** while the reader
speaks, then **Continue captions** when they finish. Tap the screen
first if the buttons are hidden. This also works on
[build 129](https://github.com/arbelonson-source/ozen/releases/tag/v0.4.129),
which has no reader switch.

Tap **Pause captions** before turning the switch off or deleting the voice.
Otherwise, Ozen may show words the reader spoke just before the change.

**In development.** Ozen tries to keep those earlier words hidden.
If you delete the voice while people are speaking, Ozen may also skip
other words it was still processing.

To caption the reader again and keep their saved voice, turn off
**Don't caption this person**. Return to captions, tap **Continue captions**
and ask them to say a new sentence.

To remove the voice, open **Settings → Saved speakers**. On iPhone or
iPad, swipe across the name to reveal **Delete**. On Android, tap the
delete button beside the name. Confirming removes every voice sample
under that name. To hide their words later, record their voice again
and turn the switch back on.

<a name="phone-redesign-preview"></a>

### Display and navigation

See the [Android gallery](../README.md#gallery) for examples of **Ocean**
and **Paper**.

**Reading and accessibility**

- Try the **Text size** slider on the first page of setup. The sample
  caption changes as you move it.
- In Settings, open **Settings sections** using the list icon at the top
  on iPhone or the bar at the bottom on Android. Choose **Display** to
  jump to text size and colors. Under **Colors**, a check mark shows
  your choice. At large text sizes the choices stack.
- A light moves across the listening symbol until the first caption
  appears. **Yellow on black** stops the moving light. So do **Increase
  Contrast** or **Reduce Transparency** on iPhone and higher system
  contrast on Android 14 or later. To stop the transitions too, turn on
  **Reduce Motion** on iPhone or turn off animations on Android.
- A thin bar beside an unfinished line shows which words can still change.
- On iPhone, **Hide keyboard** in **Say** keeps the draft reply and any
  new quick phrase you are editing.

**Finding and sharing a conversation**

- On iPhone, some sections fold at large text sizes. Tap **Saving
  conversations** in History or **Summary** and **Numbers mentioned**
  in an open conversation to expand them.
- Use **Previous match** to go back through results. If a search finds
  nothing, **Show all conversations** clears both the words and the
  speaker filter.
- On a narrow Android screen, look under **More** in a saved conversation
  for **Share as subtitles (.srt)**, **Name this conversation** and **Delete**.

## Where to go next

- [Cloud services](cloud-services.md) explains how to use your own key.
- [Home computer setup](home-computer.md) walks you through pairing.
- [Privacy](privacy.md) covers saved conversations, audio and sharing.
- [Troubleshooting](troubleshooting.md) explains the status messages and
  what to do if captions stop.
- [All features](features.md) and [build instructions](building.md).
