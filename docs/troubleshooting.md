# Helping someone who uses Ozen

If you’re helping someone over the phone, ask them to read the status
button on the captions screen. Find the message in the
[status table](#what-the-status-button-says) below. The words in brackets
give the pronunciation of common Hebrew messages.

After a call, give captions a few seconds to come back. If they stay paused,
end the call or close the app using the microphone, then tap the status button in Ozen.

From 0.4.3, if you entered your number in **Settings → Your phone
number** on their device, ask them to look for **Text whoever set up the
phone**. It appears for some problems, such as running out of cloud
credit. It opens a draft in their messaging app. They choose whether to send it.

## iPhone and Android

These steps cover [App Store version 0.4.4](https://apps.apple.com/app/id6821325968)
and the [GitHub release](https://github.com/arbelonson-source/ozen/releases/tag/v0.4.134)
for iPhone and iPad **0.4.6 (134)** and Android **0.4.134**.
Open Settings **in Ozen** unless a step says
to open the phone’s settings. For a new installation, see
[the first launch](getting-started.md#the-first-launch).

- **Android closes as soon as you open it.** The update fixes a startup
  crash in [build 129](https://github.com/arbelonson-source/ozen/releases/tag/v0.4.129).
  **Do not uninstall Ozen or clear its storage.** You could lose saved
  conversations, voices and settings. If you installed from GitHub,
  [install the new `Ozen.apk` over your existing copy](install.md#android).
  If you installed from a store, check that store for an update.
- **Wrong language.** In Settings, **App language** changes the menus.
  **Spoken language** is the language people are speaking. You can read the
  menus in English while captioning Hebrew.
- **No words appear.** Check the status button first. If it says
  **Listening**, tap the microphone button. Ask someone to speak and watch
  **Input level**. If it stays still, try the phone’s built-in microphone.
- **Change how speech is recognized.** Open **Settings → Transcription
  engine**. Choose the phone’s model, a paired computer or a cloud service.
  On iPhone, Apple’s recognition is another option. If on-device Hebrew
  is unavailable, **Allow processing on Apple’s servers** lets the
  iPhone send speech to Apple.
- **Change the phone’s model.** On iPhone, choose Whisper as the
  engine to see **Settings → Whisper → Model**. On Android, open
  **Settings → Speech model on the phone**.
  Compare the download size and whether the model can keep up with your
  phone. To free space, delete an unused model or open the phone’s storage
  settings. On iPhone and iPad, look under **General**.
- **Repeat setup.** Under **Settings → Maintenance**, choose **Show
  the initial walkthrough again**. Captions pause until it ends.

## First: send the report

Open Settings → **Diagnostics** (avchun) and look at the events near the
time the problem started. For example, “microphone stopped delivering
audio” followed by “retry 1 in 1s” and “listening” means Ozen restarted
listening. If you need help, use **Copy report** to review the text or
**Send report** (shlichat ha-doch) to choose how and with whom to share it.

**Check the report before sharing.** It can show device and microphone
names, the home computer’s address and caption lines from problems marked
earlier. It leaves out service keys, the pairing code and audio.
Sending a report is separate from using a [cloud service](cloud-services.md)
or [home computer](home-computer.md) for captions.

- **Mark a problem now** in Diagnostics puts a note in the journal. With
  **History → Save conversations** on, it can include the last four caption
  lines. Choosing **Captions not good? Mark a problem** from a line’s
  menu can also include that line if it’s older.
- While captioning, Ozen keeps the last 30 seconds of sound in memory,
  or less if you just started. Marking a problem with saving on can
  save that sound as a separate clip. Before 0.4.5, if you turned saving
  back on before marking, both the lines and the clip could include speech
  from when saving was off. From 0.4.5 they don’t, and reports also leave
  out lines from deleted conversations. With saving off when you mark the problem, Ozen
  adds neither new caption lines nor a clip.
- **Sound from marked problems** holds up to five clips, excluded from
  backups. Tap one to share it separately. To delete one, swipe it on
  iPhone or press and hold it on Android and choose **Delete**.
- Turning off saving leaves earlier data in place. In Diagnostics, **Delete
  the caption lines kept here** removes marked text from the journal and
  keeps the other events. **History → Delete all** also removes clips and
  marked lines, along with **all saved conversations**.

iCloud or computer backups can include saved conversations and settings.
Ozen disables Android cloud backup, but a phone-to-phone transfer can copy
those files. See [where your words go](privacy.md).

## What the status button says

If notifications are allowed, **Captions stopped** can appear while the
phone is locked or another app is open. Open Ozen to see the cause and
what to do next. If a message says **Listening**, captions are still
running. Check the second line to see which engine is handling them.

| The button says | What it means | What to do |
| --- | --- | --- |
| "Listening" (me'azina) | Captions are running. | Nothing. If no words appear, check the microphone (below). |
| "Listening · Cloud captions aren't available, so the phone carries on by itself" (me'azina · ha-timlul ba-anan lo zamin, mamshichim ba-zihuy she-ba-telefon) | A model already on the phone took over. | After a temporary outage the connection is checked every minute, between sentences. If it keeps dropping, the checks become less frequent, up to every 16 minutes. For a key, language or credit problem, correct the settings and stop and start captions. Pausing and resuming keeps the backup. |
| “Listening · Can’t reach the cloud, so the home computer carries on” | The cloud is unreachable and the phone has no usable model. A paired computer is processing the audio. | Ozen keeps checking the cloud. To change where speech goes, open **Settings → Transcription engine**. |
| "Listening · With the phone's built-in recognition until the model downloads over Wi-Fi" | You chose temporary on-device captions while waiting for the download. | Connect to unmetered Wi-Fi and turn off Low Data Mode if needed. The model downloads automatically. |
| "Listening · With the phone's built-in recognition while the model gets ready" | The model has downloaded and is being set up. The built-in recognition keeps the captions going until it is ready. | Nothing. Keep the app open and wait. |
| "Listening · The model is ready, captions continue with it" | The model took over from the built-in recognition. It shows for a few seconds. | Nothing. |
| "Listening · Over cellular data" (iPhone) or “Listening · Over mobile data” (Android) | The cloud service or home computer is using a connection that may count against your data plan. | Allow about 120 MB per hour for the home computer. Switch to Wi-Fi or a downloaded phone model to limit usage. See [cloud data use](cloud-services.md) and [the home computer guide](home-computer.md). |
| "Listening for sounds only" | Captions are off, but the phone still listens for the doorbell, alarms and the like. | Tap it to bring the captions back. |
| “Sound alerts are starting again” | The microphone stopped. Ozen cannot hear a doorbell or smoke alarm until it comes back. | Ozen retries up to seven times over about ten minutes. If the microphone stays off, alerts stop. On iPhone with Ozen 0.4.3, **Try again** retries immediately and leaves captions off. |
| “Sound alerts aren’t working” (Android) | Captions are off, and the microphone sends only silence, or sounds can't be recognized right now. | Do not count on sound alerts meanwhile. Check that the microphone is connected and that no other app or phone setting blocks it. Ozen keeps trying. |
| “Sound alerts paused for a call or another app” | A phone call or another app has the microphone. | Ozen tries to resume sound alerts when the microphone is free. On iPhone with Ozen 0.4.3, tap **Try again** if the message stays after the call. |
| "Transcription stopped" | The speech engine ended by itself. Ozen usually tries again on its own. | If the line stays, tap it to continue. If it keeps coming back, send the report (above). |
| "Paused" (mushhe) | Paused by a tap. | Tap it to continue. |
| “Waiting for your approval to connect to the home computer without encryption.” | The computer didn’t offer an encrypted connection. | Best: update Ozen on the computer and scan its QR code. Approve only on a network you trust. |
| “The connection isn’t encrypted. Scan the QR code again or update Ozen on the computer.” | Someone chose not to connect without encryption. | Scan the QR code, or update Ozen on the computer. |
| "The phone is talking" (ha-telefon medaber) | Captions pause while the phone reads a reply aloud. | Wait for captions to resume or tap to stop the voice. |
| "Captions are off" (ha-ktuviyot kvuyot) | Stopped (for example by Siri). | Tap it to start. |
| "Captions paused for a call or another app" (ha-ktuviyot mushhot biglal sicha o aplikatzia acheret) | Another app is using the microphone. | Wait for the call or recording to end. If captions stay paused, open Ozen and tap to retry. A **Captions paused** notification can appear after a minute away from Ozen if another app keeps the microphone. Open Ozen to resume captions and sound alerts. |
| "Captions are paused while a recording is turned into text" | The phone’s model is busy transcribing a file. | Wait for the transcript. Captions usually resume when it finishes unless you paused or stopped them. |
| "Captions and sound alerts are paused while a recording is turned into text" | Ozen cannot keep listening for sounds during this transcription. | Use another way to notice important sounds until listening resumes. |
| "Downloading the language model · N%" (moridim et model ha-dibur · N%) | First-time download of the speech model. | Keep the app open (the screen stays on by itself) until it finishes. |
| "Waiting for Wi-Fi to download the language model" (mamtinim le-Wi-Fi kdei lehorid et model ha-dibur) | The model needs a download. Low Data Mode or a metered network can prevent it from starting. | Connect to unmetered Wi-Fi or tap the status button and approve **Download now** if you want to use mobile data. On iPhone and Android 13 or later, the phone can also offer temporary captions if built-in recognition supports the language offline. |
| "Not enough free space on the phone" (ein maspik makom panuy ba-telefon) | The message says how much space the download needs. | Free that much space and reopen Ozen, or tap to choose a smaller model. If you use Apple’s recognition instead, check whether it supports your language on the phone. |
| "Downloading the model failed" (horadat ha-model nichshela) | The download was interrupted or could not finish. | It retries by itself for about 20 minutes, less and less often. Check the connection and tap to retry sooner. |
| “The speech model on this phone was damaged, so Ozen removed it and will download it again.” | Ozen could not use the model files. | Connect to Wi-Fi and tap to download again if prompted. |
| “The language model isn’t on this phone yet” (Android) | The selected model is missing. | Tap to open Settings and select an available model. |
| “This phone doesn’t have enough memory for this model” (Android) | The phone cannot run a model this large. | Tap to choose a lighter model. Freeing storage alone cannot increase the phone’s working memory. |
| "Loading the model failed" (te'inat ha-model nichshela) | The model is on the phone but did not load. | Tap to retry. If it keeps failing, [choose a smaller model](#iphone-and-android). |
| "Setting the model up for this phone" (matimim et ha-model la-telefon ha-ze) | The phone is preparing the model. On iPhone, this can take several minutes after installation or an iOS update, including when a backup first takes over. | Keep Ozen open. First setup can require an internet connection. |
| "Still loading the model" (ha-model adayin nit'an) | Loading is taking longer than usual. On iPhone, iOS may have removed the prepared copy to free up space. | Keep Ozen open for a few minutes. |
| "Loading the model / almost ready" (to'anim et ha-model / kim'at muchanim) | The engine is starting. | Wait a few seconds. |
| "The microphone isn't responding" (ha-mikrofon lo megiv) | Ozen stopped receiving audio, sometimes while a microphone reconnects. | Wait for a restart or tap to retry. If it recurs, tap the microphone button, choose the built-in microphone and check **Input level** while someone speaks. |
| "No microphone found" (lo nimtza mikrofon) | The phone reports no available input. | Reconnect the microphone, choose **Refresh** in the microphone list and tap the status button to retry. |
| "No microphone access" (ein gisha la-mikrofon) | Ozen lacks microphone permission. | Tap the status button. On iPhone, enable **Microphone** in Settings. On Android, allow access if the permission prompt appears again. If Android opens the app’s settings instead, choose **Permissions → Microphone** and allow access. If access is already granted, Ozen tries to start listening. |
| "No speech recognition permission" (ein ishur le-zihuy dibur) | Apple’s speech recognition permission is off. | Tap to open the iPhone’s settings and allow **Speech Recognition**. Microphone access is a separate permission. |
| "… isn't available in … on this device" (… lo zamin be-safa … ba-machshir ha-ze) | This phone cannot use the selected recognizer for the spoken language. | Tap to choose another engine. For offline captions, use a downloaded model that supports the language. |
| “This service can’t caption this language” | The chosen cloud service cannot process the spoken language. | Choose another service or engine in Settings. A supported phone model may cover in the meantime. |
| "Cloud transcription isn't set up" (ha-timlul ba-anan lo mugdar) | The chosen service needs a key. | Tap to open Settings. Follow [Getting a key](cloud-services.md#getting-a-key), paste the key for that service and choose **Save**. |
| "The service didn't accept this key. Check that you copied all of it." | The service rejected the key. If a phone model takes over, the message appears under **Listening**. | Copy the whole key for the chosen service again. Save it and restart captions. |
| "Cloud transcription isn't available right now" | The connection or service timed out. | Check the connection or tap to retry. A downloaded model can take over. If there is no usable model, Ozen can try a paired home computer. Without either, captions wait while Ozen retries. |
| "Cloud transcription's budget ran out" (nigmar ha-kredit le-timlul ba-anan) | The key used up its credit or its spending limit, and no Whisper model is on the phone to take over. | Add credit on the chosen service's site, or tap and switch back to Whisper. |
| "No internet connection" (ein chibur la-internet) | The cloud service is unreachable. | Check Wi-Fi or mobile data. A downloaded phone model works offline. If the local network still works, a paired home computer may also cover. |
| "Trying again on its own · Tap to try now" (menasim shuv otomatit · hakishu kedei lenasot achshav) | Something failed and a retry is already scheduled. | Wait a few seconds, or tap to retry now. |
| "The address or code is missing" | The phone lacks the address or pairing code for the home computer. | Tap to open Settings. Scan the QR code from your own computer or enter both values. On Windows, open **Ozen - pair a phone** from Start. |
| "The computer answered, but not as Ozen expected. Restart Ozen on the computer, or scan its QR code again." | The computer replied with an error or a message Ozen could not read. | Restart Ozen on the computer or scan its QR code again. |
| "The computer answered, but the secure connection didn’t match, or something else is answering on that port. Check the port number in the home computer settings, or scan its QR code again." | Another program may be answering, the port may be wrong or the certificate may be untrusted. | Check the address and port in **Settings → Home computer** or scan the QR code on your own computer again. |
| "The home computer can't caption …" | Its model cannot caption the spoken language. Automatic retries will not fix this. | Choose another engine or check **Spoken language**. See [the home computer guide](home-computer.md#when-the-computer-cannot-caption-the-language). |
| "The computer's pairing changed. Scan its QR code again." | The computer’s certificate no longer matches the saved pairing. | Verify that it is your computer before scanning its QR code again. |
| "The home computer didn't accept the pairing code" | The code on the phone is not the one on the computer. | Scan the QR code again. |

**Messages added since build 129**

- **No sound from the microphone** on iPhone means the input is sending
  silence. Check the microphone’s mute switch, then retry or choose another
  microphone.
- **Speech recognition is blocked on this phone** on iPhone can require a
  change in Screen Time or help from the person who manages the device.
- **Can’t make a secure connection** can mean the network requires sign-in
  or blocks the cloud service. Check the network and retry.
- **With a small starter model** means captions can run while the chosen
  model downloads for some languages. This option excludes Hebrew.

## Sound alerts aren’t working

If sound recognition repeatedly fails on either phone, a banner says
**Sound alerts aren’t working**. Captions can still work. The warning
stays until Ozen’s retries succeed. If the phone is locked or another
app is open, the same warning can arrive as a notification after a minute.

- Open Ozen and leave it open for a little while.
- If the banner stays, restart the phone, then open Ozen.
- Check whether another app is using the microphone (a recorder, a call
  app, a voice assistant). Close it, and open Ozen.
- Until the warning clears, use another way to notice important sounds.
  Ozen may miss a doorbell, a baby crying or a smoke alarm.

**A smoke or carbon monoxide alarm went unnoticed.** Ozen can miss
either alarm. It listens for a repeating pattern of four short beeps
for carbon monoxide. Ozen’s carbon monoxide detection was
[tested only with simulated alarms](sound-alerts-measurement.md).
Background noise can mask the beeps. Never rely on Ozen in place of a
real alarm.

If the notice says **Captions paused**, see the
[status table](#what-the-status-button-says).

## The home computer (Settings → Home computer → Test connection)

The **Home computer** section appears when you select it under
**Settings → Transcription engine**. Use **Test connection** to check the
address and pairing before relying on the computer.

| It says | What it means | What to do |
| --- | --- | --- |
| "Connected" with a time in ms | The computer answered and took the code. | Nothing. |
| "No answer from the computer" | The computer may be asleep, unreachable or on a different network. | Wake it and check both connections. On iPhone, enable Ozen under **Settings → Privacy & Security → Local Network**. If the computer changed networks, scan its QR code again. For Windows network settings, see [When the phone can’t reach it](../server/README.md#when-the-phone-cant-reach-it). |
| "The computer answered but didn't accept the code" | The code on the phone isn't the one in `C:\ozen\pairing-code` (setup was run on a new computer, or the code was typed wrong). | Scan the QR code again from "Ozen - pair a phone" in the computer's Start menu. |
| "The computer's pairing changed. Scan its QR code again." | The computer's certificate is no longer the one the phone saved. | Scan the QR code again. |
| "The computer answered, but not as Ozen expected. Restart Ozen on the computer, or scan its QR code again." | Ozen received an error or an unfamiliar reply. | Restart Ozen on the computer or scan its QR code again. |
| "The computer answered, but the secure connection didn’t match, or something else is answering on that port. Check the port number in the home computer settings, or scan its QR code again." | The address, port or certificate may be wrong. | Check the port number and address or scan the QR code from your own computer again. |
| "The home computer can't caption …" (the language's name is shown) | The computer's model does not know the language the phone is set to. | Pick another language or another engine, or see [the home computer guide](home-computer.md#when-the-computer-cannot-caption-the-language). |
| "The address or code is missing" | One of the two is empty. | Fill in both. |

**If the computer is offline**, a downloaded backup can take over.
Choose **Settings → Home computer → Download a backup to the phone**
while you have a connection. Allow time for the first setup on iPhone.
Without a backup, captions wait for the computer. With Ozen on screen,
they normally resume within about 15 seconds of it answering. Sound
alerts can keep listening if enabled.

**Background retries** slow down on both phones. In build 129 this
applied only to Android. With Ozen out of sight or the screen off, the
phone asks less often after two minutes, up to every five minutes, and
asks at once when it joins a network or Ozen is back on screen. On Android,
after about ten minutes of that it no longer stays awake just to ask.
With the screen and sound alerts off, Android can wait until the phone
wakes. On iPhone, iOS may suspend Ozen until you open it again.

**Other messages about the home computer**

- **The home computer is busy with other phones.** Ozen tries again
  automatically. Leave Ozen open or switch to a phone model while you wait.
- **Your home computer’s Ozen is out of date. Download the setup again and
  run it.** Captions can still work. The v0.4.129 server reports no
  version, so reinstalling that release won’t clear this warning.
  Check the [newest release](https://github.com/arbelonson-source/ozen/releases/latest)
  and follow [Keeping it updated](home-computer.md#keeping-it-updated).
- **The phone couldn’t open its saved pairing code** on Android means Ozen
  could not read the stored code. Restart the phone if this keeps happening.

## Sound alerts at night

Ozen can miss an alarm. Never rely on it in place of a real alarm.
Run **Alerts through the night** (hatra’ot be-mahalach ha-layla) before bed.
Start the sample alert and lock the phone while you wait. The checklist
can open the phone’s settings and shows which steps Ozen can verify.

- **iPhone.** Open **Settings → Alerts → Sounds at home** and enable
  sound alerts. Open the checklist. Review notifications, Sleep and Do
  Not Disturb, flash and vibration. Under the phone’s **Sounds & Haptics →
  Haptics**, enable vibration in Silent Mode. Keep the phone charging
  nearby and leave Ozen running. Swiping it away stops alerts.
- **Android.** Open **Settings → Alerts**. Enable **Alert on phone when
  the screen is off** (hatra’a ba-telefon kshe-ha-masach kavuy) to reveal
  the checklist. Review notifications, Sounds at home, battery use and
  urgent sounds in Do Not Disturb. Keep the phone charging nearby on
  vibrate. Silent mode can suppress vibration too.

To listen without captions, turn on **Sound alerts** under **Settings →
Alerts → Sounds at home**. Choose **Sound alerts only, without captions**
and check that the status reads **Listening for sounds only**.

From 0.4.3, some caption errors on both phones also say
**Sound alerts stopped**. On iPhone and iPad, you can switch to sound
alerts alone while captions are starting or after they fail. **Alerts through
the night** also warns when notifications are quiet.

On iPhone, you can see banners while the phone is unlocked even if
notifications are hidden on the Lock Screen. In the phone’s notification
settings for Ozen, check **Lock Screen** if alerts are missing when the
phone is locked or appear only in Notification Center. Check **Sounds**
if they arrive quietly.

Sleep or Do Not Disturb can hold back iPhone alerts, including alarms.
In the phone’s **Settings → Focus**, open each Focus you use at night.
Under **Apps → Allow Notifications From**, add Ozen and test again.

On Android, **Before you sleep** can appear when you start listening for
sounds only.

From build 132, you may also see
this warning while listening for sounds only if you switch to silent or turn off **Alert on phone when
the screen is off**. If Ozen can’t check silent mode, check whether the phone is set to vibrate or
ring. **Close** dismisses the warning without changing any phone settings.
Listening continues.

- **Emergency alerts are muted** can mean notifications are blocked, the
  channel is disabled or its settings make the alerts silent.
- **Emergency alerts won’t buzz** means sound is on and vibration is off.
  Follow the link to Ozen’s Emergency alerts in the phone settings to
  turn vibration back on. Vibration alone can work if you prefer it.

On silent, Android can still vibrate for an emergency
alert with the screen off. Leave **Alert on phone when the screen is off**
on. Allow notifications and vibration for emergency alerts in the phone’s
settings. Check that the emergency alerts themselves aren’t muted
and that Do Not Disturb allows them through. Vibration can still fail.

Battery saving can stop Ozen while an Android phone sleeps. The battery
step in the checklist opens the relevant settings. Look for **Don’t
optimize** or **Allow background usage → Unrestricted**. Some manufacturers
also have a separate battery manager. If you use Do Not Disturb, check
**Override Do Not Disturb** for Ozen’s Emergency alerts. Test again with
the screen locked. A test notification checks delivery. Try the
actual doorbell separately to check recognition.

## Things that are working as intended

- **A caption line ends with "…".** The rest of that sentence was never
  captioned by the engine that was listening. Captions may have paused,
  the microphone may have failed or a connection may have dropped.
  Ask the person to repeat any missing words. In a History preview or
  notification, “…” can simply mean the text was shortened to fit.

  When a backup takes over after a connection failure, Ozen can replay up
  to about 20 seconds of recent speech to recover an unfinished sentence.
  The backup can be the phone’s model or, during a cloud outage, a paired
  home computer. In the latter case the computer receives that audio.
  A recovered line can replace the incomplete line on screen and in
  History. Without a working backup, some words may be lost.
- **The screen offers “Much more accurate Hebrew with a different
  model”.** The current model may be less suited to the spoken language.
  Accept to download the suggested model. **Not now** hides the offer
  for three days, then for longer each time. You can also change the
  model in [Settings](#iphone-and-android).
- **The buttons at the bottom disappeared.** While captions follow the
  newest line, the buttons can hide after a few seconds. Touch the screen
  to bring them back. To keep them visible, open Settings → Display
  and turn off **Hide the buttons while captions are running** (hastarat ha-kaftorim).
  They stay visible with VoiceOver, Switch Control or TalkBack. If you
  use Voice Control on iPhone, turn off automatic hiding yourself.
- **The microphone indicator stays on without captions.** Check for
  **Listening for sounds only**. When captions are waiting for a connection
  or setup, sound alerts can keep listening for a doorbell or alarm. In
  sounds-only mode Ozen processes sounds on the phone. Tap the status
  button to resume captions. Tap again while it says **Listening** to
  pause captions.
- **The app is in the wrong language.** Open **Settings → App language**.
  **Same as the phone** follows the system language. Ozen’s text changes
  immediately. On iPhone, system buttons such as Delete may change the
  next time Ozen opens.
- **“Saved settings can’t be read right now.”** Ozen uses temporary
  defaults and protects the original settings. After restarting an iPhone,
  unlock it first. Changes made while the file is unavailable stay in
  memory while Ozen is open. A later change can save them once the file
  is readable again.
- From 0.4.3, if you see **Settings were reset**, Ozen moved
  a damaged settings file aside. Check saved voices and alerts before
  starting a conversation. In **Settings → Saved speakers**, add any
  missing voices again and check **Don't caption this person** under
  each name you used for the reader.
  The copy (`ozen-settings.damaged.json`) can contain names and voice
  data. Keep it private. To remove it, tap **Delete damaged settings
  copy** in **Saved speakers**, then **Delete**. This leaves your
  current settings in place.

- **A screen reader announces a saved address or code.** In **Settings →
  Home computer**, **Save address** announces whether the address was
  saved or removed. **Save code** announces whether the pairing code was
  saved. If Ozen warns about an unencrypted connection on home Wi-Fi,
  scan the computer’s QR code again. Away from home use the secure
  `wss://` address. Android also reads out notices about blocked
  notifications and keys or codes that could not be saved.
- **A long conversation shared from Android has a file name.** Over about
  50,000 characters, a conversation is shared as a text file. It is named
  after the conversation's title (or "Conversation from Ozen") and the
  phone's date and time, and starred lines as "Starred lines from Ozen" with
  the date and time, so two shares can be told apart. Characters a file
  system does not allow become "_", hidden direction marks are dropped, and a
  very long title is shortened so the time always stays.
- **Speaker numbers start again from 1.** A new conversation or clearing
  the screen restarts the numbering. Earlier lines keep their labels.
  When there are more than twelve unnamed voices, Ozen stops tracking
  the one heard longest ago. It may get a new number next time.
- **Ozen keeps captioning what someone reads aloud.** Tap the screen
  to reveal the buttons, then tap **Pause captions** to break the loop.
  Tap **Continue captions** when the reader finishes. Hiding speaker
  names only removes the labels.

  To keep listening, [set up the reader’s voice](getting-started.md#when-someone-reads-the-captions-aloud)
  in **Settings → Saved speakers**. Turn on **Don't caption this person**
  under each name you used for the reader. The switch is off by default
  and absent in build 129.
  It filters live captions only. Recordings can still include the reader,
  and a cloud service or home computer used for captions can still receive
  their audio.
- **Replies go missing or captions appear late.** Tap **Pause captions**
  before you turn off **Don't caption this person** or delete the voice.
  Otherwise, words Ozen is still processing may appear. Tap **Continue captions**
  to listen again. Checking voices can take a few seconds.
  Ozen can skip the reader’s replies, confuse voices or show words the
  reader said.
- **A familiar person has a number instead of a name.** Check
  **Settings → Display → Show speaker names**. Press and hold a live
  caption and choose **Who is speaking?** (mi medaber?) to name the voice.
  In **Settings → Saved speakers**, choose **Add speaker** to record a
  30-second sample. Use the same name for three or four samples from
  different rooms. If a voice says **Saved by an older version and not
  recognized**, record it again under the same name. Ozen keeps a numeric
  voiceprint and discards the sample audio.
- **The reader’s words still appear with “Don't caption this person” on.**
  From 0.4.3, check for a warning under the name in **Settings →
  Saved speakers**. If Ozen cannot recognize the voice, choose **Add speaker**
  and record the reader again under the same name. Then check the switch and
  [try a short exchange](getting-started.md#when-someone-reads-the-captions-aloud).
- **A rename asks to merge speakers.** That name already belongs to a
  saved speaker. Confirm only if both names describe the same person.
  Renaming updates earlier saved conversations as well. If the two names
  have different settings for **Don't caption this person**, merging
  turns the switch off. Check it under the combined name.
- **Catching up.** "Said while the app wasn’t on the screen · 12 lines"
  (ne’emar k’she-ha-aplikatzia lo hayta al ha-masach) marks the first
  unseen line. It appears if you were away for 15 seconds or more and
  missed at least two lines. Tap "What was said meanwhile · 12 lines"
  (ma she-ne’emar beinta’yim) to jump there. The count varies.
- **Captions show while the phone is locked.** Anyone looking at the
  phone may be able to read them. On either phone, turn off **Settings →
  Display → Captions on the lock screen too** to hide them.

  After a minute with nothing said, only the newest line stays, with its
  age below it. If captions are running, after a quarter of an hour it gives
  way to "Listening" (me’azina). With the caption text size at 34 or more,
  the lock screen uses larger text too.

  **iPhone.** If you want lock screen captions and see none, open Ozen
  while the phone is unlocked. Check the Live Activities switch in the
  phone’s settings for Ozen. Ozen’s Display settings link there when the
  feature is blocked. A Live Activity ends after eight hours. Opening Ozen
  can start another. The report’s `lock screen` entry records the last
  refusal.

  **Android.** Captions appear in the listening notification. Allow
  notifications for Ozen and check the phone’s lock screen notification
  settings. Expand the notification to see more of a long line.
- **Adding a start button to Control Center or the lock screen.**
  On iOS 18 or later, press and hold an empty area of Control Center,
  tap **Add a Control** and search for Ozen. To put it on the lock screen,
  press and hold the lock screen and choose **Customize → Lock Screen**.
  Replace a bottom control with Ozen. Starting from the locked phone
  requires unlocking it.
- **The screen turned off while listening.** After fifteen minutes with
  nothing said, the phone locks as usual on battery. Unlock to read and
  check the status. On a charger the screen stays on through long pauses
  if **Screen doesn’t turn off while listening** is on in Settings.
- **A saved conversation appears after an interruption.** A card says
  “The conversation from … minutes ago was saved” (ha-sicha mi-lifnei …
  dakot). Tap the card to read what Ozen saved. If it keeps happening,
  check **Diagnostics → Memory** and the event log for a low-memory
  warning. Try a smaller [speech model](#iphone-and-android).
- **The captions are hard to see.** In **Settings → Display → Colors**,
  try **Ocean** for pale text on deep blue or **Paper** for dark text
  on cream.
- **Some words have a different color or a box.** Times, quantities
  and phone numbers stand out in captions. Ozen can also recognize
  [numbers written as words](getting-started.md#numbers-stand-out),
  including in Hindi, Chinese and Amharic. With yellow text on black,
  numbers are white and gain a white outline once a line is finished.
  To turn highlighting off, open Settings → Display and turn off
  **Bold numbers (times, amounts, phone numbers)** (hadgashat misparim).
- **Arabic captions contain many mistakes.** If you use Base, try a
  larger [phone model](#iphone-and-android). On iPhone and iPad, the
  same applies to Tiny.
- **Amharic or Hindi captions contain many mistakes.** First check
  **Settings → Spoken language**. Amharic can be unreliable on the phone
  and home computer. For Hindi, the smaller phone models can miss most of
  the words. If available, try Turbo for Hindi or a [cloud service](cloud-services.md)
  that supports the language. Check important details with the speaker.
- **Cloud captions stopped.** If the connection drops, Ozen can switch
  to a backup or wait for the service to return. Without a backup,
  retries can slow down while the screen is off. Open Ozen after
  reconnecting. A rejected key or exhausted credit needs attention in
  Settings. See the [status table](#what-the-status-button-says).
- **A line takes a few seconds to settle on Android.** The phone checks
  the final wording after someone stops talking. If this regularly delays
  captions, compare smaller models under **Settings → Speech model on the
  phone**. If Ozen offers a lighter model when you stop captioning, choose
  **Switch** to accept or **Not now** to keep your current model.
- **Two people speak without a pause.** Ozen tries to give each voice
  its own line. A short answer or an unfamiliar voice can stay on the
  previous speaker’s line. A single stray sound should not split a turn.
- **The screen reader pauses or reads a notice late.** Doorbell, alarm
  and name alerts take priority. To hear finished caption lines, open
  **Settings → Display** and turn on **VoiceOver reads new lines aloud**
  on iPhone or **TalkBack reads new lines aloud** on Android. If the
  pronunciation sounds wrong, check that the phone has a voice for
  the caption language.
- **One person gets two speaker numbers, or two people share one.**
  Move the microphone closer to the speakers. In Settings → **Behavior**
  (hitnahagut), adjust **Speaker separation sensitivity** (regishut
  hafradat dovrim). Try **More merging** (me’ached yoter) if one person
  keeps getting new numbers. Try **More separating** (mafrid yoter) if
  different people share one label. Check who spoke before relying on
  the name, especially when voices overlap.
- **A Bluetooth headset or hearing aid is connected but the phone’s
  microphone is in use.** A microphone near your ear can miss the person
  across the table. Ozen prefers a built-in, wired or remote microphone
  when available, unless you choose the headset or hearing aid. Connect
  the device, tap the microphone button, choose **Refresh** if necessary
  and select it. For USB-C, use a microphone that supports USB Audio.

  While Ozen is listening, ask the speaker to talk and watch **Input
  level**. Check for a warning if the phone keeps using a different input.
  If the selected microphone repeatedly stops sending audio, Ozen can
  try the phone’s own microphone. It tries your preferred microphone
  again when it reconnects.
  On iPhone and iPad with Ozen 0.4.3, if an external microphone goes
  silent, unplug it. Captions can restart when another microphone is ready.
  In the report, `input:` shows Ozen’s selected input. Under `chosen:`,
  `-` means no preference, `away` means the device is missing and
  `here, not recording` means it is available but not selected.
- **Captions follow a video instead of the room on Android.** Open the
  microphone list and select **This phone’s microphone**. On Android 10
  or later, **Sound playing on this phone** uses Android’s screen-sharing
  prompt to capture audio only. Calls and some apps block it. If a video
  gives no captions, play it and check **Input level**. Stopping captions
  ends this choice. If you use cloud captions or your home computer,
  [that service or computer also receives the audio](privacy.md#captions-for-sound-from-other-apps-on-android).
- **People farther away aren’t captioned, or lines stop mid-sentence.**
  Put the microphone closer to the speaker and farther from the noise.
  In Diagnostics, **Sound levels (dBFS)** (ramot kol) shows quiet, middle and
  loud readings in dBFS. **Sounded like speech** (nishma ke-dibur) shows
  what fraction Ozen classified as speech. In the report, look for
  `levels:` and `speech:`. If even the loud reading stays below about
  -60 dBFS during speech, try an external microphone. The report’s
  `floor:` estimates background noise. Speech needs to rise above it by
  the `margin:`, about 6 dB when the noise is steady and up to 8 dB when
  it swings.
- **Only one microphone produces broken captions or misses familiar
  voices.** Check `damaged:` beside `stalls:` in the report. Ozen
  replaces invalid audio samples with silence. If the count keeps
  climbing, reconnect the device and compare it with the phone’s
  microphone before recording new voice samples.
- **The phone can’t read a typed reply aloud (“No voice … is
  installed”).** On iPhone, open **Settings → Accessibility** on the
  phone. Find **Voices** under **Read & Speak** on iOS 26 or later, or
  **Spoken Content** on older versions. Install a voice for the reply
  language. On Android, use **Open phone settings** below the notice to
  find the text-to-speech settings. Check the media volume as well.
- **A small question mark appears beside a line.** Ozen may have
  missed some words. Press and hold the line and choose **Ask them to repeat
  that** if a suitable voice is available, or ask the speaker directly.
  From 0.4.3, if a voice is available, tap the question
  mark to ask aloud. On Android, you can preview a correction as you type.

  To correct a finished line, choose **Fix a word**. If the correction
  should apply to future captions too, turn on **Fix it every time**.
  Review or remove saved corrections under **Settings → Names and
  special words → Word fixes**.
- **No notifications arrive with the screen locked.** Open Settings →
  **Alerts** (hatra’ot). Enable **Alert on phone when the screen is off**
  and allow Ozen notifications in the phone’s settings. Tap **Test that
  an alert arrives when the phone is locked** and lock the phone. Allow
  about ten seconds. If the sample fails, check [Alerts through the
  night](#sound-alerts-at-night), including Focus or Do Not Disturb. On
  iPhone, check Scheduled Summary too. If the sample arrives but real
  alerts stay quiet, check **Quiet hours** (sha’ot sheket). The test
  ignores quiet hours. During those hours only urgent sounds trigger
  notifications.
- **The doorbell rang and no alert came.** Check Settings → Alerts →
  **Sounds at home** (tzlilim ba-bayit). In the report, `alerts:` shows
  whether sound alerts are on. `sounds false` means they’re off.
  `from critical` limits alerts to urgent sounds. `muted` and `fainter`
  count individual changes.

  Look for the doorbell under Diagnostics → **Sounds heard too faint to
  alert** (tzlilim she-nishme’u chalashim midai bishvil hatra’a) or
  `sounds heard below the alert level:` in the report. A doorbell can score
  under the 60% sureness normally needed for an alert. Move the phone
  closer, or choose **Alert on a fainter sound too** under the doorbell.
  Change it back if false alarms increase. Ozen can miss a chime entirely.
  Use a separate alerting method for anything critical.
- **A doorbell notification arrives but goes unnoticed.** On Android,
  open **Settings → Alerts → Sounds at home → Flash the camera light**.
  Enable it and choose **Try it**. With Ozen listening in the background
  or the phone locked, the light flashes for about ten seconds for
  emergencies or important sounds. Long flashes indicate emergencies,
  two short flashes the doorbell. Only emergencies flash during quiet
  hours. The phone must have a camera light.

  On iPhone, Ozen’s own **Flash the camera light** switch under
  **Settings → Alerts → Sounds at home** is off by default. It covers
  emergencies and name alerts only while the phone is unlocked and Ozen
  is on screen. For a flash with doorbell notifications or while the phone
  is locked, open the phone’s **Settings → Accessibility → Audio & Visual**.
  Look for **Flash for Alerts → LED Flash**, or **LED Flash for Alerts**
  on iOS 17 and 18. This system option applies to other notifications
  too. On either phone, place it face down to see the
  camera light. If Android’s system flash is already on, one flash
  setting is enough.
- **Alerts don’t vibrate.** Try Settings → Alerts → Sounds at home →
  **How each alert feels** (ha-retet shel kol hatra’a). On iPhone, check
  **Settings → Accessibility → Touch → Vibration** on the phone. If
  Diagnostics shows **Alert vibration** failed, Ozen uses the standard
  vibration and includes details in the report. On Android check the
  vibration setting for Ozen’s Emergency alerts and the phone’s Silent
  mode.
- **Saving on the phone failed** (ha-shmira ba-telefon nichshela).
  Storage may be full. Captions can continue even when new conversations
  or settings changes aren’t being saved. Check available space, free
  some if needed, and verify the next conversation appears in History.
  If saving still fails, check Diagnostics.
- **“The conversation can’t be read just now.”** Ozen keeps the file.
  Tap **Try again**. If the problem continues, check the report before
  deleting anything.
- **“This transcript stops before the end of the recording, so some text
  is missing.”** The recording may be damaged or the transcription may
  have stopped early. History and shared text warn about the incomplete
  transcript. On iPhone or iPad, if saving is off, read or share the
  available text before closing the results screen. Retry with a complete
  copy of the recording.
- **A model is grayed out.** Look for **Not enough room on the phone**
  (ein maspik makom ba-telefon). Free the requested space or choose a
  smaller model. Check that the model supports your spoken language.
- **“Download … and switch to it?”** On iPhone, switching models while
  captions are running can interrupt them until the new model is ready.
  Wait until the conversation ends if you need continuous captions.
  On Android, a new model can download in the background while the
  existing model continues. Use **Cancel** in the download notification
  to stop it. If the download fails, choose **Try again** in the
  notification or under **Settings → Speech model on the phone**.
- **A search in History finds nothing.** Check that **Save
  conversations** was on when the conversation happened. Turning it on
  later cannot recover unsaved conversations. Check **Automatic deletion**
  too. Conversations with a name or a starred line are protected from
  automatic deletion. **Delete all** also deletes those conversations.

  Shorten the search to one distinctive word such as “doctor”.
  Every search term must appear somewhere in the saved text, name or
  speaker labels. Parts of words can match. If the app misheard the word,
  try the spelling you saw or browse by date.
- **A long conversation shows the first match before the summary.**
  On iPhone and iPad, start reading while Ozen finds the other matches
  and prepares the summary and numbers.
- **A shared conversation has no subtitle times.** Open the saved
  conversation in History and choose **Share as subtitles (.srt)**. On
  smaller Android screens, look under **More**.
- **Earlier lines were saved. Tap to read them** (shurot mukdamot yoter
  nishmeru). The caption screen keeps the newest 300 lines. Tap the note
  to read older lines in History. If saving was off or failed, the note
  reads **Earlier lines are no longer shown** (shurot mukdamot yoter kvar
  lo mutzagot).

## When a hand-installed copy stops opening

On iPhone and iPad, a copy signed with a free Apple ID usually expires
after seven days. [Refresh the installation](sideloading-from-linux.md#refreshing)
to open it again. App Store installs have no weekly expiry.

While Ozen still opens, check **Install valid until** (ha-hatkana tkefa ad)
in **Settings** → **About** (odot) or **Diagnostics**. If Ozen can read the
expiry date, it warns on the caption screen during the last two days.
With notifications allowed, it can schedule a daytime reminder at least
24 hours before expiry. If the date is missing, plan to refresh weekly.
