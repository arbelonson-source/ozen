# Helping someone who uses Ozen

For the family member who gets the phone call. Everything Ozen is doing is
written on the status button at the bottom of the caption screen, in the
app's language (Hebrew unless someone chose another in Settings → App
language). Find the words the person using Ozen reads to you below: each is
given in English, with how the Hebrew sounds in brackets.

## iPhone and Android

Both phones show the same status button and most of the same messages. This
page was first written for the iPhone, so some steps name iPhone places.
These parts are for the iPhone only: iPhone Storage, Settings → Whisper →
Model, Apple's engine, Live Activities and the lock screen captions, Focus
modes, Flash for Alerts, and the Control Center button. Where a step differs,
it gives both phones.

On Android, the same things are here:

- **The speech model:** Settings → **Speech model on the phone**. Each model
  shows its size, an accuracy score ("N out of 5"), whether it keeps up with
  this phone, and a **Delete** button once it is on the phone. Pick a smaller
  one if the phone is slow.
- **The way the captions are written:** Settings → **Transcription engine**
  (the phone's model, the home computer or a cloud service).
- **Space:** the phone's own Settings → Storage. Deleting a model you don't use
  frees room too.
- **Send the report:** Settings → Diagnostics → **Send report**, as on the
  iPhone.

## First: send the report

Settings → Diagnostics (avchun) → **Send report** (shlichat ha-doch). It
opens the share sheet, so it can go straight to WhatsApp. The report ends
with a timeline of what happened to the captions, with clock times
("microphone stopped delivering audio", "failed: …", "retry 1 in 1s",
"listening"), so "it stopped at lunch" can be read off it. Otherwise the app
never sends conversations anywhere; like any app's data they are in the
phone's own iCloud or computer backup when that is on.

Nothing in the report is what was said, with one exception. While saving
conversations is on, **Mark a problem now** (in the same screen) adds the last
few caption lines around the moment it was tapped, so the wrong words can be
seen, and keeps the last 30 seconds of sound on the phone, never in a backup;
the screen says so. With saving off it keeps neither. Diagnostics lists
these clips, and one is only sent if someone taps it and shares it.

To delete them: "Delete all saved conversations" deletes the clips and the
caption lines kept with each marked problem. Once saving is turned off there
is nothing to delete there, so Diagnostics has its own **Delete the caption
lines kept here** under the journal, which removes the lines kept before and
leaves the rest of the journal.

## What the status button says

When captions stop and you are away from Ozen, a notification "Captions
stopped" arrives. It now names the cause, then says to open Ozen. Examples:
"The microphone isn't responding. Open Ozen to continue.", "Transcription
stopped. Open Ozen to continue.", "Loading the model failed. Open Ozen to
continue." and, for a cloud service that is slow, "Cloud transcription isn't
available right now. Open Ozen to continue." The cause is the same one the
status button gives in the table below, so look it up there.

| The button says | What it means | What to do |
| --- | --- | --- |
| "Listening" (me'azina) | Captions are running. | Nothing. If no words appear, check the microphone (below). |
| "Listening · Cloud captions aren't available, so the phone carries on by itself" (me'azina · ha-timlul ba-anan lo zamin, mamshichim ba-zihuy she-ba-telefon) | Cloud captions lost their key, credit or internet, and a Whisper model already on the phone took over. Captions keep coming, a little less accurate. | Nothing urgent. After a lost connection or a cloud outage, captions go back to the cloud by themselves once it answers again (checked every minute, between sentences, and also as soon as the phone is back online; if it keeps dropping again soon after, less and less often, up to every 16 minutes). A key or credit problem needs fixing in Settings; the cloud is then tried again the next time captions start (after Stop, or reopening the app). A pause and resume stays on the phone's model. |
| "Listening · With the phone's built-in recognition until the model downloads over Wi-Fi" | The speech model is still to download and the phone is not on Wi-Fi (on Android, Wi-Fi without a data limit). The phone's built-in recognition writes the captions meanwhile, usually a little less accurately, with everything staying on the phone. | Nothing. Connect to Wi-Fi and the model downloads by itself; captions then move over to it. |
| "Listening · With the phone's built-in recognition while the model gets ready" | The model has downloaded and is being set up. The built-in recognition keeps the captions going until it is ready. | Nothing. Keep the app open and wait. |
| "Listening · The model is ready, captions continue with it" | The model took over from the built-in recognition. It shows for a few seconds. | Nothing. |
| "Listening · Over cellular data" (iPhone) or “Listening · Over mobile data” (Android) | Captions are coming from the cloud or the home computer, over a connection that costs data (mobile data) and not over Wi-Fi. The home computer uses about 120 MB an hour away from Wi-Fi; [Cloud services](cloud-services.md) gives each service's figure. | Nothing, unless the data plan is small: connect to Wi-Fi. |
| "Listening for sounds only" | Captions are off, but the phone still listens for the doorbell, alarms and the like. | Tap it to bring the captions back. |
| “Sound alerts are starting again” (Android) | Captions are off, and the microphone stopped. Until it is back, a doorbell or a smoke alarm is not heard. | Usually nothing: Ozen opens the microphone again by itself. If the line stays, check the microphone. |
| “Sound alerts aren’t working” (Android) | Captions are off, and the microphone sends only silence, or sounds can't be recognized right now. | Do not count on sound alerts meanwhile. Check that the microphone is connected and that no other app or phone setting blocks it. Ozen keeps trying. |
| “Sound alerts paused for a call or another app” (Android) | Captions are off, and a phone call or another app has the microphone. | Nothing. Sound alerts continue by themselves once the microphone is free. |
| "Transcription stopped" | The speech engine ended by itself. Ozen usually tries again on its own. | If the line stays, tap it to continue. If it keeps coming back, send the report (above). |
| "Paused" (mushhe) | Paused by a tap. | Tap it to continue. |
| "The phone is talking" (ha-telefon medaber) | The phone is saying a typed reply aloud; captions pause so they don't caption it. | Nothing. They continue by themselves when it finishes. Tapping it stops the phone talking. |
| "Captions are off" (ha-ktuviyot kvuyot) | Stopped (for example by Siri). | Tap it to start. |
| "Captions paused for a call or another app" (ha-ktuviyot mushhot biglal sicha o aplikatzia acheret) | A phone call or another app has the microphone (an app recording a voice message, for example). | Usually nothing: they come back once the call ends or the other app lets go of the microphone, and tapping it tries right away. If they stay paused after another app is done, tap it or open Ozen. If the other app (not a phone call) keeps the microphone for a minute while the phone is away from Ozen, a notification "Captions paused" (ha-ktuviyot mushhot) says that captions and sound alerts are paused; Ozen does not take the microphone back by itself, so open Ozen. If they don't come back after a call, a notification "Captions stopped" (ha-ktuviyot ne'etzru) arrives; open Ozen from it. |
| "Captions are paused while a recording is turned into text" | A recording or file is being turned into text, and the phone's speech model is busy with it. If sound alerts are on, they keep listening meanwhile (doorbell, alarm, baby crying). Under it: "They come back when it’s done". | Nothing. Captions come back by themselves when the text is ready, unless you stopped, started or paused them meanwhile. |
| "Captions and sound alerts are paused while a recording is turned into text" | The same, but sound alerts are on and the phone could not keep listening for sounds during it. | Nothing, but do not count on sound alerts until it ends: a doorbell or a smoke alarm may not be announced. Both come back when the text is ready. |
| "Downloading the language model · N%" (moridim et model ha-dibur · N%) | First-time download of the speech model. | Keep the app open (the screen stays on by itself) until it finishes. |
| "Waiting for Wi-Fi to download the language model" (mamtinim le-Wi-Fi kdei lehorid et model ha-dibur) | The model still has to download and the phone is on cellular data or Low Data Mode. | Connect to Wi-Fi and it starts by itself, or tap to download over cellular data. On Android the button adds “Downloads on its own on Wi-Fi without a data limit” (a phone hotspot does not count) and the tap offers the download over mobile data. Where the phone's built-in recognition works on the phone for your language, the tap also offers captions with it until the model is ready (see the "built-in recognition" lines above). |
| "Not enough free space on the phone" (ein maspik makom panuy ba-telefon) | Not enough room for the model. It says how much to free. | Free space (iPhone: Settings → General → iPhone Storage; on an iPad it is iPad Storage; Android: the phone's Settings → Storage, or Delete a model you don't use in Settings → Speech model on the phone), then open Ozen again and it starts by itself. Or tap to pick a smaller model. On an iPhone you can also switch to Apple's engine, which needs no download. |
| "Downloading the model failed" (horadat ha-model nichshela) | The download failed, usually a dead connection. | It retries by itself for about 20 minutes, less and less often. Check the internet, then tap to try again. |
| "Loading the model failed" (te'inat ha-model nichshela) | The model is on the phone but didn't load. | Tap to try again. If it keeps failing, pick a smaller model (iPhone: Settings → Whisper → Model; Android: Settings → Speech model on the phone). |
| "Setting the model up for this phone" (matimim et ha-model la-telefon ha-ze) | The first time a model loads on this phone, iOS prepares it for the phone's chip. It takes a few minutes, once per model and again after each iOS update (iOS throws the prepared copy away), and the very first model also needs the internet once. This is also what the home computer's backup does the first time it takes over. | Keep the app open and wait; it doesn't happen again for this model until iOS is next updated. |
| "Still loading the model" (ha-model adayin nit'an) | A model that loaded quickly before is taking long this time, usually because iOS threw away the copy it had prepared for the phone to free space, or the app was reinstalled, so it is being prepared again. | Keep the app open and wait; it can take a few minutes. |
| "Loading the model / almost ready" (to'anim et ha-model / kim'at muchanim) | Starting up. | Wait a few seconds. |
| "The microphone isn't responding" (ha-mikrofon lo megiv) | Audio stopped arriving (a Bluetooth microphone reconnecting, often). | It restarts by itself. If it keeps coming back, choose the microphone again with the microphone button at the bottom (bottom right in Hebrew, bottom left in English). |
| "No microphone found" (lo nimtza mikrofon) | No microphone is available at all. | Reconnect the microphone, then tap. |
| "No microphone access" (ein gisha la-mikrofon) | Microphone permission was turned off for Ozen. | Tap it: it opens iOS Settings. Turn Microphone on. |
| "No speech recognition permission" (ein ishur le-zihuy dibur) | Speech recognition permission is off (Apple's engine only). | Tap it: it opens iOS Settings. |
| "… isn't available in … on this device" (… lo zamin be-safa … ba-machshir ha-ze) | Apple's engine has no on-device support for the language being captioned (Hebrew, for example) on this iPhone. | Tap to switch to Whisper in Settings. |
| "Cloud transcription isn't set up" (ha-timlul ba-anan lo mugdar) | Cloud captions are chosen but there is no key for the chosen service, and no Whisper model is on the phone to take over. | Tap it: Settings opens. Paste a key from the chosen service's site and tap Save; [Cloud services](cloud-services.md#getting-a-key) says where each one keeps its keys. |
| "The service didn't accept this key. Check that you copied all of it." | The cloud service turned the key down, often because only part of it was copied. With no Whisper model on the phone this is the whole button; with one, the button says "Listening" with these words and the phone carries on by itself. Settings says the same when the key is saved. | Tap it: Settings opens. Copy the whole key again from the chosen service's site and tap Save. The cloud is tried again the next time captions start. |
| "Cloud transcription isn't available right now" | The cloud service did not answer in time: a slow or stuck connection, or the service itself having trouble. This is not a missing key. If a Whisper model is on the phone it takes over after the first time-out and hears the last seconds again, and the cloud is asked quietly meanwhile. Without a model, captions wait and the cloud is tried again. Captions go back to it once it answers. | Nothing, if the phone is carrying on by itself. Otherwise tap to try again, or check the connection. |
| "Cloud transcription's budget ran out" (nigmar ha-kredit le-timlul ba-anan) | The key used up its credit or its spending limit, and no Whisper model is on the phone to take over. | Add credit on the chosen service's site, or tap and switch back to Whisper. |
| "No internet connection" (ein chibur la-internet) | Cloud captions can't reach the internet, and no Whisper model is on the phone to take over. | Check Wi-Fi or cellular data. It retries by itself; or switch to Whisper, which works offline. |
| "Trying again on its own · Tap to try now" (menasim shuv otomatit · hakishu kedei lenasot achshav) | Something failed and a retry is already scheduled. | Wait a few seconds, or tap to retry now. |
| "The address or code is missing" | The home computer is chosen, but the phone has no address or no pairing code for it. The computer was never asked, so it may be fine. With a Whisper model on the phone the button says "Listening" with these words and the phone carries on by itself. | Tap it: Settings opens. Scan the QR code from "Ozen - pair a phone" in the computer's Start menu, or type the address and the code. Captions start once they are saved. Nothing is retried on a timer meanwhile; if sound alerts are on, they keep listening. |
| "The computer answered, but not as Ozen expected. Restart Ozen on the computer, or scan its QR code again." | The computer is on and awake, but it answered with an error or with something the phone does not understand. It is not off, so there is nothing to wake. | Restart Ozen on the computer, or scan the QR code again. The phone keeps trying by itself, and its own model carries on if the backup is downloaded; otherwise the status line says "Tap to add a backup on the phone". |
| "The computer answered, but the secure connection didn’t match, or something else is answering on that port. Check the port number in the home computer settings, or scan its QR code again." | The computer or something else answered, but not in the secure way the phone expects: the port number is wrong (another program answers on it), a plain address where a secure one is needed (or the other way round), or a certificate the phone does not trust. The computer may well be on, so there is nothing to wake. | Check the port number in Settings → Home computer, or scan the QR code again from "Ozen - pair a phone". The phone keeps trying by itself, and its own model carries on if the backup is downloaded. |
| "The home computer can't caption …" (the language's name is shown) | The model on the home computer does not know the language the phone is set to. Asking again would get the same answer, so the phone does not. With a Whisper model on the phone it carries on by itself, and the button says so. Without one, captions wait, and sound alerts, if on, keep listening. | Tap it: Settings opens. Pick another engine, or another language. [The home computer guide](home-computer.md#when-the-computer-cannot-caption-the-language) says more. |
| "The computer's pairing changed. Scan its QR code again." | The computer made a new certificate (for example its certificate file was deleted), so the saved code no longer matches. | Scan the QR code again from "Ozen - pair a phone" in the computer's Start menu. |
| "The home computer didn't accept the pairing code" | The code on the phone is not the one on the computer. | Scan the QR code again. |

## Sound alerts aren’t working

If sound alerts are on and the part of Ozen that recognizes sounds keeps
failing, a red banner at the top of the caption screen says "Sound alerts
aren’t working". It says the phone may miss a doorbell, an alarm or a baby
crying. It has no Close button: it goes away by itself once sound alerts
work again. Ozen keeps trying meanwhile. Both phones do this.

If the phone is away from Ozen (locked, or another app open) and this lasts
a minute, a notification with the same words arrives. What to do:

- Open Ozen and leave it open for a little while.
- If the banner stays, restart the phone, then open Ozen.
- Check whether another app is using the microphone (a recorder, a call
  app, a voice assistant). Close it, and open Ozen.
- Until the banner is gone, do not count on sound alerts: a doorbell or a
  smoke alarm may not be announced.

Captions are not affected by this banner. A different notice,
"Captions paused" (a minute after another app took the microphone), is
described in the status button table above.

## The home computer (Settings → Home computer → Test connection)

| It says | What it means | What to do |
| --- | --- | --- |
| "Connected" with a time in ms | The computer answered and took the code. | Nothing. |
| "No answer from the computer" | The phone can't reach it: it is off, asleep, not on the internet, got a new address on a new network, or (at home) Windows treats the Wi-Fi as a public network. On an iPhone the message also says to check that Ozen is allowed under Settings › Privacy & Security › Local Network. | Wake or turn on the computer. If it moved to a new network, scan its QR code again. At home, see "When the phone can't reach it" in `server/README.md`. Captions carry on from the phone's own model meanwhile if its backup is downloaded (Settings → Home computer → "Download a backup to the phone"); without it they wait for the computer and start again by themselves within about 15 seconds of it answering (sound alerts keep listening meanwhile), and the status line says "Tap to add a backup on the phone"; a backup that finishes downloading during the wait takes over by itself. With Ozen out of sight or the screen off, the phone asks less often after two minutes, up to every five minutes, and asks at once when it joins a network or Ozen is back on screen. On Android, after about ten minutes of that it no longer stays awake just to ask, so with the screen off and sound alerts off it asks the next time the phone wakes. On an iPhone with sound alerts off, iOS may pause Ozen once it is out of sight, and then it asks again only when Ozen is opened. The first time the backup takes over, and again after an iOS update, the phone spends a few minutes setting the model up ("Setting the model up for this phone"); the very first time it also needs the internet once. |
| "The computer answered but didn't accept the code" | The code on the phone isn't the one in `C:\ozen\pairing-code` (setup was run on a new computer, or the code was typed wrong). | Scan the QR code again from "Ozen - pair a phone" in the computer's Start menu. |
| "The computer's pairing changed. Scan its QR code again." | The computer's certificate is no longer the one the phone saved. | Scan the QR code again. |
| "The computer answered, but not as Ozen expected. Restart Ozen on the computer, or scan its QR code again." | The computer is there, but replied with an error or with something the phone does not understand. Before, the test said "No answer" here, which sent people to check a computer that was on. | Restart Ozen on the computer, or scan the QR code again. |
| "The computer answered, but the secure connection didn’t match, or something else is answering on that port. Check the port number in the home computer settings, or scan its QR code again." | The computer, or something else on that port, answered, but not in the secure way the phone expects (a wrong port number, a plain address where a secure one is needed, or a certificate the phone does not trust). Before, the test said "No answer" here. | Check the port number, or scan the QR code again. |
| "The home computer can't caption …" (the language's name is shown) | The computer's model does not know the language the phone is set to. | Pick another language or another engine, or see [the home computer guide](home-computer.md#when-the-computer-cannot-caption-the-language). |
| "The address or code is missing" | One of the two is empty. | Fill in both. |
| "Your home computer’s Ozen is out of date. Download the setup again and run it." | The computer runs an older Ozen than this phone app needs. It is shown on the main screen and in Settings → Home computer. Captions keep working, but newer features are missing. | Download the setup file again from the [newest release](https://github.com/arbelonson-source/ozen/releases/latest) and run it. See [Keeping it updated](home-computer.md#keeping-it-updated). The phone doesn't need to be paired again. |

## Sound alerts at night

Both phones have a checklist for this, **Alerts through the night**
(hatra'ot be-mahalach ha-layla). On an iPhone it is in Settings → Alerts →
Sounds at home, once Sounds at home is on; on Android it is in Settings →
Alerts, once "Alert on phone when the screen is off" (hatra'a ba-telefon
kshe-ha-masach kavuy) is on. It lists each step and, where the phone lets
Ozen check, whether it is done; its buttons open the right page of the
phone's settings. Go through every step, and finish with the checklist's
test: lock the phone and wait for the sample alert.

The two lists are not the same:

- **iPhone:** Notifications; Sleep and Do Not Disturb; Light (Flash for
  Alerts); Vibration; Charging and keeping Ozen open; Try it. For
  **Vibration**, go to iPhone Settings → Sounds & Haptics → Haptics and
  choose **Play in Silent Mode**, so the phone vibrates in Silent Mode too.
  For **Charging and keeping Ozen open**, keep the phone charging, near you,
  and leave Ozen open: swiping it away in the app switcher stops alerts.
- **Android:** a notices step if Ozen's notifications are off in the phone's
  settings; Sounds at home; Battery (and the phone maker's own battery
  manager, where there is one); Urgent sounds in Do Not Disturb; **Silent
  mode and charging**; the test. For **Silent mode and charging**: on silent
  the alerts don't vibrate either, unless they come through Do Not Disturb,
  so keep the phone on vibrate, charging and near you.

On an iPhone, a locked phone in Sleep or Do Not Disturb holds back Ozen's
notifications, including a smoke detector or siren: Ozen can't mark them
urgent enough to break through (that needs an Apple permission a free
account doesn't get). Add Ozen to each Focus's allowed apps: iPhone Settings
→ Focus → (Sleep, Do Not Disturb, …) → Apps → Allow Notifications From →
Add → Ozen. The Sounds at home screen says the same.

On Android, a phone that starts listening for sounds only shows a card on
the caption screen, titled Before you sleep, if
something that could stop alerts through the night is wrong: battery saving,
Do Not Disturb, Ozen's notifications turned off, or Emergency alerts turned
off, silent or without vibration. Each problem is named in the same words as
the checklist, with a button to the right page of the phone's settings
(the battery list, the phone's settings, or the Emergency settings) and **OK**.
Listening starts anyway. After **OK** the same problem is not shown again on
later starts; a new one brings the card back. The caption screen and the
checklist also say "Emergency alerts are muted" when the Emergency alerts
are off or silent, and "Emergency alerts won’t buzz" when their sound is on
but vibration is off in the phone's settings: "vibration is off for them in
the phone's settings. Tap to fix." For someone asleep the buzz is the alarm,
so turn vibration back on for Ozen's Emergency alerts. Sound off with
vibration on is fine on purpose.

On Android, two things stop alerts at night. Battery saving can stop Ozen
while the phone sleeps: the checklist's battery step opens the list where
Ozen is set to Don't optimize (from Android 15: Allow background usage →
Unrestricted). And Do Not Disturb lets Ozen's Emergency alerts through only
once Override Do Not Disturb is on for them: that step opens the page with
the switch. Some phone makers add their own battery manager; the checklist
says where to look on the common ones.

## Things that are working as intended

- **A caption line ends with "…".** The rest of that sentence was never
  captioned: captions were paused or stopped while someone was talking, the
  microphone stopped working, or the connection to the home computer or the
  cloud ended mid-sentence. The words before the "…" are as they were heard;
  whatever was said after them is missing, so it is worth asking again. (In
  the History list, the saved-conversation card and notifications, a "…"
  only means the text was shortened to fit.)

  After the home computer or a cloud service drops out, and only if the
  phone has its own speech model (for the home computer, the downloaded
  backup), that model hears the last seconds again (up to about 20 seconds,
  since the last finished line), so the sentence is less likely to be
  lost. Without a model, nothing is replayed. Once that replay shows
  words, a half-written line that began inside the replayed audio is
  replaced by the replayed line, on the screen and in History, so the same
  words do not show twice. If the replay has no words, the cut-off line
  stays: words already read are never taken away.
- **A card on the empty caption screen offers "much more accurate Hebrew
  with a different model".** The phone was set up when the small, fast
  model was the default, and that one gets most Hebrew words wrong. Tapping
  the card switches to the recommended model and downloads it once, over
  Wi-Fi (the status button shows the download); captions come back by
  themselves when it has arrived. "Not now" (the x) puts the card away for
  three days, then for longer each time; the model can also be picked in
  Settings → Whisper → Model (on Android, Settings → Speech model on the phone).
- **The buttons at the bottom disappeared.** While captions run and follow
  the newest line, they slide away after a few seconds so they don't cover
  it. Touch the screen, or the small arrow at the bottom, to bring them back.
  With VoiceOver or Switch Control on, they stay. Apps can't tell when Voice
  Control is on, so with Voice Control, turn the setting below off.
  To keep them always: Settings → Display → "Hide the buttons while
  captions are running" (hastarat ha-kaftorim) off.
- **The orange microphone dot stays on while captions are stopped.** When
  captions can't run for now (the home computer is off or asleep, the
  cloud is out of reach) and are waiting to try again, the microphone stays
  on for sound alerts alone, so a doorbell or smoke alarm still alerts. The
  same holds, when sound alerts are on, when the wait is for something only
  a person can fix: no home
  computer address saved, a plain `ws://` address the phone refuses, or a
  home computer that can't caption the chosen language. Nothing is retried
  on a timer then, and saving an address starts captions again.
  Nothing is captioned or sent anywhere meanwhile. Stopping captions turns
  the microphone off.
- **The app is in English (or Hebrew) and should be the other.** Settings →
  App language. "Same as the phone" follows the iPhone's own language.
  Ozen's own words change at once; the few buttons the iPhone draws itself
  inside Ozen (Delete on a swipe, Cancel beside the search field) follow
  the next time Ozen is opened.
- **All settings went back to the start.** The settings file couldn't be
  read. The damaged file is kept next to it as `ozen-settings.damaged.json`;
  send the diagnostics report and say so.

- **A screen reader says something when Save is tapped.** In Settings →
  Home computer, **Save address** and **Save code** are announced, and focus
  stays on the field: "Computer address saved", or "Computer address
  removed" when the field was emptied, and "Pairing code saved on the
  phone". If the address has a caution under it, the announcement carries it
  too: "Outside the home network, use the address that starts with wss://",
  "That address doesn’t look right", or "The link to the computer isn’t
  encrypted on the home Wi‑Fi. To encrypt it, scan the code from the
  computer again." On Android, the notices and warnings in Settings (a key
  or code that was not saved, notifications that are off) are read out when
  they appear.
- **A long conversation shared from Android has a file name.** Over about
  50,000 characters, a conversation is shared as a text file. It is named
  after the conversation's title (or "Conversation from Ozen") and the
  phone's date and time, and starred lines as "Starred lines from Ozen" with
  the date and time, so two shares can be told apart. Characters a file
  system does not allow become "_", hidden direction marks are dropped, and a
  very long title is shortened so the time always stays.
- **Speaker numbers start again from 1.** After a long quiet stretch (a new
  conversation), or when the screen is cleared, unnamed voices are numbered
  from "Speaker 1" (dover 1) again, so a phone left listening all week
  doesn't end up at speaker 140. Lines already on screen keep their labels.
  In a room that never goes quiet (a television left on), once there are
  more than twelve unnamed voices the one heard longest ago is forgotten,
  so it gets a new number if it speaks again.
  To have someone always called by name, press and hold one of their
  lines, choose "Who is speaking?" (mi medaber?) and type the name.
- **A line across the captions: "Said while the app wasn’t on the screen · 12 lines"
  (ne'emar k'she-ha-aplikatzia lo hayta al ha-masach).** Captions kept coming while
  the phone was locked or another app was open for 15 seconds or more; the
  line shows where the ones not yet seen begin (when there are at least
  two). The button at the top, "What was said
  meanwhile" (ma she-ne'emar beinta'yim), scrolls up to it.
- **Captions on the lock screen.** The newest lines show there while
  captions run, and stay (saying "Captions paused for a call", "Captions
  starting" while the app brings them back by itself, or "Captions
  stopped") when something interrupts them. That warning shows above the
  lines, so it is the first thing read, with VoiceOver too, even at large
  text sizes; under such a note a line
  said more than a minute ago is left off. After a minute with nothing
  said, only the newest line stays, with "said N minutes ago" (ne'emar
  lifnei N dakot) under it; after a quarter of an hour it gives way to
  "Listening" (me'azina). With the caption text size at 34 or more, or the
  phone's own text at one of the larger accessibility sizes (iOS Settings →
  Accessibility → Display & Text Size → Larger Text), the lock screen's
  lines are larger too, and show fewer words of the line before the newest. Settings → Display (tetzuga) → "Captions on the lock screen
  too" (ktuviyot gam be-masach ha-ne'ila) turns them off.

  If none appear: iOS Settings → Ozen → Live Activities must be on (when it
  is off, Ozen's own Settings shows a red note under the switch with a
  button that opens that page), and captions have to be started, or the app
  opened once, with the phone unlocked: iOS only lets an app put one on the
  lock screen from the front. They also end by themselves after eight
  hours; opening the app brings them back. The diagnostics report's "lock
  screen" line says whether the setting is on, whether iOS allows them,
  whether they are showing, and why iOS last refused one.
- **Adding the start button to Control Center or the lock screen.** On iOS
  18 or later: open Control Center, press and hold an empty spot, tap "Add
  a Control" and search for Ozen. For the lock screen: press and hold the
  lock screen, tap Customize, then Lock Screen, remove the flashlight or
  camera button and add Ozen's in its place. The button opens the app,
  so the phone asks for Face ID or the code first.
- **The screen turned off while listening.** After fifteen minutes with
  nothing said, the phone locks as usual to save the battery. Captions and
  doorbell or alarm alerts keep running; unlock to read. On a charger the
  screen stays on: keep a phone or tablet that captions all day plugged in.
  Both need "Screen doesn't turn off while listening" to be on in Settings;
  it is on unless it was turned off.
- **An empty screen with a card about "The conversation from … minutes ago"
  (ha-sicha mi-lifnei … dakot).** iOS closed the
  app in the background mid-conversation. The card opens what was said. If
  it keeps happening, look in the report for "iOS low on memory (app using
  … MB)" and at the "Memory" (zikaron) row in Diagnostics: the speech model is most of
  that, so pick a smaller one in Settings → Whisper → Model (the
  recommended one rather than a 3 GB one), or switch to Apple's engine. On
  Android the place is Settings → Speech model on the phone, where each model
  has a Delete button and an accuracy score.
- **Some words are in a different color.** Numbers (a time, how many pills,
  a phone number), written in digits or spoken as words (when the captions are
  in Hebrew, English, Spanish, Russian, French, German, Portuguese, Ukrainian or
  Arabic: "three pills at ten thirty"), stand out so they aren't missed: yellow among white text,
  white among yellow text, dark blue on a white background. On yellow-on-black the
  numbers stay white, and on a finished line each has a thin white box around it
  (not while the line is still being written). Settings → Display (tetzuga) →
  "Bold numbers" (hadgashat misparim) turns it off.
- **Amharic captions are mostly wrong, or Hindi is poor on the
  phone.** This is known. The models that run on the phone can't write
  Amharic well yet, and the home computer can't be trusted with it either, so Ozen doesn't hand Amharic captions to the phone's models when a cloud service or the home
  computer drops out: captions pause and try again instead of showing
  nonsense. Use a cloud service that takes Amharic (see
  [Cloud services](cloud-services.md)) and check anything important with the
  person speaking. Hindi is also weak on the phone: Tiny and Base
  can't write it, Small writes it badly, with most words wrong, and even
  Turbo, the best of them, gets many words wrong. On the phone, Turbo is the
  only model worth trying. The app suggests the home computer or a cloud
  service. Neither was measured on Hindi, but the home computer's model got
  fewer words wrong than the phone in a test on a computer, though still many.
- **Cloud captions stopped because the internet dropped or the service
  didn't answer.** The phone keeps trying by itself, and the captions come
  back by themselves when the service answers again. If sound alerts are on, they keep working
  meanwhile, so a doorbell or smoke alarm still alerts, and nothing needs to be
  tapped. With sound alerts off it can take longer: on Android, after about
  ten minutes with the screen off, the phone no longer stays awake just to
  ask, so the captions come back the next time the phone wakes. On an iPhone,
  iOS may pause Ozen once it is out of sight, and it asks again when Ozen is
  opened. A problem with the cloud key or the credit is different: the person
  has to fix it in Settings, because trying again would not help.
- **A line takes a few seconds to settle, and captions look paused
  meanwhile (Android).** After someone stops talking, the phone reads the
  finished line again to get it right, and no other caption is written until
  that is done. With Ozen Hebrew and Base this now comes sooner than it did.
  The larger models take a little longer, because they take more care to get
  more words right. If the wait is too long for the person, pick another
  model in Settings → **Speech model on the phone**, or use the home
  computer.
- **Two people talk one after the other.** When one person answers or
  interrupts with no pause, Ozen usually ends the first line at their last
  words and starts a new line for the new voice. It does not always manage
  it: a short answer, above all from someone it has not heard yet, can stay
  on the other person's line under their name. One stray sound in the middle
  doesn't split a line.
- **The screen reader is silent for a moment, or reads a banner late.** A
  doorbell, alarm or name alert is read out first. Notes and banners wait
  until it has finished, and then are read one after the other. Each new
  caption line is read out only while **VoiceOver reads new lines aloud** (on
  Android, **TalkBack reads new lines aloud**) is on, in Settings under
  Display. It is read in its own language: a Hebrew line in a Hebrew
  voice, an Arabic one in an Arabic voice, and so on. If a line sounds wrong,
  check that the phone has a voice for that language (see "The phone can't
  read a typed reply aloud" below).
- **One person gets two speaker numbers, or two people share one.** Voices
  are told apart by how they sound, which is rough: expect a wrong label now
  and then, more often in a noisy room. Settings → Behavior (hitnahagut) →
  "Speaker separation sensitivity" (regishut hafradat dovrim) adjusts it:
  toward "More merging" (me'ached yoter) if the same person keeps getting a
  new number, toward "More separating" (mafrid yoter) if two people are
  joined. Very old versions of Ozen put everyone under one label (and a
  saved voice's name on everybody's lines); updating fixes that, and saved
  voices keep working.
- **Hearing aids or AirPods are connected, but the phone's microphone is
  used.** The report's `input:` line says which one records and, after
  `chosen:`, the one picked and whether it is recording. On purpose: a
  microphone on the user's own ear hears their own voice best and everyone
  else's worst. It is used only when it is picked with the microphone button
  at the bottom (bottom right in Hebrew, bottom left in English), or when no
  other microphone is there. Once picked it stays the choice: after a phone
  call, or when a hearing aid reconnects slowly, Ozen asks for it again by
  itself.
- **People further away aren't captioned, or lines stop mid-sentence.**
  The report's `levels:` line says how loud the microphone hears the room
  (quiet / middle / loud, in dBFS) and `speech:` how much of it counted as
  someone talking; the same numbers are in Diagnostics as "Sound levels"
  (ramot kol) and "Sounded like speech" (nishma ke-dibur). Speech needs to
  reach about -60 dBFS: if "loud" stays below that through a conversation,
  the phone is too far from the people talking, or an external microphone
  helps. Very old versions of Ozen ignored anything under -44 dBFS, which in
  practice was most conversation more than a meter away. `floor:` is the
  room's background noise as the phone has learned it, and `margin:` how
  far above it speech must be: about 6 dB when the noise is steady (a fan,
  an air conditioner), up to 8 dB when it swings. Talking only a few dB
  above a loud `floor:` is where words get lost; moving the phone closer
  to the people than to the noise helps most.
- **Nonsense lines, or a saved voice that stops being recognized, with one
  microphone only.** The report's `damaged:` count (next to `stalls:`) is
  how many pieces of audio arrived broken. Ozen replaces them with silence,
  so a few after a Bluetooth microphone reconnects do no harm; a number
  that keeps climbing means that microphone, or its connection, is failing.
  Try the phone's own microphone to confirm.
- **The phone can't read a typed reply aloud ("No voice … is installed").**
  The phone has no voice for that language. On an iPhone with iOS 26 or
  newer, add one in Settings → Accessibility → Read & Speak → Voices; on
  older iOS, in Settings → Accessibility → Spoken Content → Voices (for
  Hebrew, choose Hebrew in that list). On Android, tap **Open phone
  settings** under the note: it opens the phone's text-to-speech settings
  where it can, and that is where a voice is installed or a speech engine
  chosen. If the note says the phone's media volume is at zero, turn it up.
- **A small question mark next to a line.** The engine wasn't sure it heard
  that line right. Holding the line offers to ask the speaker to repeat it.
  On many lines, the phone is on a weaker model such as Small, which
  mishears far more often than the recommended "Ozen Turbo Hebrew".
- **No phone notifications when the screen is off.** In Settings → Alerts (hatra'ot),
  "Alert on phone when the screen is off" has to be on; under it, a red
  warning shows if notifications are blocked for Ozen in iOS, with a button
  to fix it. If there's no warning, tap "Test that an alert arrives when the phone is locked" (bdika she-hatra'a magi'a k'she-ha-telefon na'ul)
  and lock the phone: a sample doorbell alert arrives within 10 seconds. If
  it doesn't, a Focus mode or Scheduled Summary in iOS is holding it back.
  If the test arrives but real alerts don't, check "Quiet hours" (sha'ot
  sheket) just below: during those hours only urgent sounds like a siren
  send a notification (the test ignores quiet hours).
- **The doorbell rang and no alert came at all.** First the report's
  `alerts:` line: `sounds false` means sound alerts are off, `from critical`
  means only alarms and sirens alert, `fainter` counts sounds set to alert
  when fainter, and `muted` counts sounds switched off one by one (Settings → Alerts → Sounds at home (tzlilim ba-bayit)). Then its
  `sounds heard below the alert level:` line, or Diagnostics → "Sounds heard
  too faint to alert" (tzlilim she-nishme'u chalashim midai bishvil hatra'a). A
  doorbell listed there was heard, but under the 60% sureness an alert
  needs: the phone is too far from the door, so keep it closer or in the
  same room, or under that doorbell in Settings → Alerts → Sounds at home tap
  "Alert on a fainter sound too" (lehatri'a gam al tzlil chalash yoter).
  If that brings false alarms, the same button undoes it. Not listed at all means the sound classifier didn't recognize
  it as a doorbell (some electronic chimes don't sound like one to it).
- **The doorbell notification comes, but goes unnoticed.** On Android, Ozen
  can blink the camera light itself: Settings → Alerts → Sounds at home →
  “Flash the camera light” (the row says “This phone has no camera light”
  on a phone without one). “Try it”, which shows once the switch is on, blinks the light briefly. The
  light blinks only while Ozen is listening and the phone is locked or Ozen
  isn't on the screen: about 10 seconds, long flashes for an emergency and
  two short ones for the door (in quiet hours, only emergencies). It works
  best with the phone face down. If the phone's own Accessibility settings
  also flash for every notification, one of the two is enough. On an
  iPhone, with the phone face down or across the room, go to iOS Settings → Accessibility →
  Audio & Visual, turn on Flash for Alerts and choose LED Flash (on iOS 17
  and 18 the switch there is LED Flash for Alerts): the camera light then
  blinks for every notification, Ozen's included. With the app open, sirens and the
  doorbell already flash the edge of the screen.
- **Alerts don't vibrate.** With the app open each kind vibrates its own
  way: long buzzes for an alarm or siren, a double knock for the door or a
  baby, three quick taps for the user's own name. Settings → Alerts →
  Sounds at home (tzlilim ba-bayit) → "How each alert feels" (ha-retet shel
  kol hatra'a) plays each one, to learn them together. If nothing vibrates
  at all, iOS Settings → Accessibility → Touch → Vibration has been turned
  off, which silences every app. If every alert gives the same plain buzz,
  Diagnostics shows "Alert vibration: Failed, using standard vibration instead" (retet le-hatra'ot: nichshal, ve-lachen mishtamshim be-retet ragil) and the report says why.
- **A banner "Saving on the phone failed" (ha-shmira ba-telefon nichshela), or History says the last save failed.**
  The phone is out of storage, so new conversations and settings changes
  aren't being kept, though captions still work. Free some space (iPhone: Settings →
  General → iPhone Storage; on an iPad it is iPad Storage; Android: the phone's Settings → Storage) and saving resumes by itself; the banner comes
  back only if it fails again.
- **A saved recording says "This transcript stops before the end of the
  recording, so some text is missing."** The end of the recording could not
  be read (the file was damaged, or ended before its header said), or on
  iPhone the work stopped on a problem, so the text stops early. It shows on the conversation in History, and shared or exported
  text from History starts with the same sentence, so whoever gets it knows.
  Try the recording again, or get a complete copy of it.
- **A model in the model list is grayed out and can't be picked.** It says
  "Not enough room on the phone" (ein maspik makom ba-telefon): its
  download wouldn't fit, and picking it would only stop the captions that
  work now. Free space and it can be picked; a model already on the phone,
  or half downloaded, can always be picked.
- **Picking a model asks "Download … and switch to it?"** (lehorid et ha-model … ve-la'avor
  elav). Captions are running and that model isn't on the phone yet:
  captions stop until it has downloaded and loaded, so it asks first.
- **A search in History finds nothing, though the conversation is
  remembered.** Every word typed has to appear in it somewhere, so fewer
  words find more: "doctor" (rofe) rather than "what the doctor said about
  the pills". Parts of words count ("rofe" also finds "la-rofe", "to the
  doctor", and "ha-rofe", "the doctor", finds both), a word finds its
  plural and the other way round ("trufa", medicine, finds "trufot",
  medicines), and a speaker's name or the conversation's own name can be
  searched too. A conversation that captioned a word wrongly can only be
  found by what is actually written; the day headings (Today, Yesterday, a
  weekday) are the other way in.
- **A long conversation opened from a search.** The lines show at once and
  the view jumps to the first match. The summary, the numbers and the other
  matches (for the highlights and the next-match button) appear a moment later, so
  they may be missing for a second or two on a very long conversation.
- **"Earlier lines were saved. Tap to read them" (shurot mukdamot yoter
  nishmeru) at the top of the captions.** The caption screen keeps the
  newest 300 lines; tapping the note opens the saved conversation where the
  screen cut off. With saving off, or failing, it reads "Earlier lines are
  no longer shown" (shurot mukdamot yoter kvar lo mutzagot) instead.

## When a hand-installed copy stops opening

This is only for a copy installed by hand with a free Apple ID; the App
Store version never expires. Such a copy stops opening after seven days.
Two days before, the caption screen says when ("Ozen will stop opening
tomorrow at 07:24" (Ozen tafsik lehipatach machar be-sha'a 07:24)), and a
notification repeats it the day before; Settings → About (odot) and
Diagnostics show the exact date under "Install valid until" (ha-hatkana tkefa ad).
See [Refreshing](sideloading-from-linux.md#refreshing) for how to refresh it.
