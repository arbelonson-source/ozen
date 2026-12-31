# Captions from a computer at home

The phone can write captions on its own. If it gets warm or falls behind,
you can ask a computer you own to write the captions instead.

This guide covers [GitHub release v0.4.130](https://github.com/arbelonson-source/ozen/releases/tag/v0.4.130).
If you use [build 129](https://github.com/arbelonson-source/ozen/releases/tag/v0.4.129),
see [Keeping it updated](#keeping-it-updated) before running setup again.

## What the home computer does

While captions run, the phone sends microphone audio to your computer
and gets words back. Even if you hide someone's words from live captions,
the computer still receives their voice. The phone sends the pairing code
and a list of names and special words to help with spelling. At home
this can all stay on your network. A [cloud service](cloud-services.md) is a separate choice
that needs internet access and a service key.

The server logs connection details and counts. It doesn't record audio
or save captions in the log. A diagnostics report you choose to send to
the computer can include caption text. Keep the pairing page and code
private. Anyone with the code who can reach your computer can use it for
captions. See [Where your words go](privacy.md#with-the-home-computer).

## What the computer needs

Keep the computer awake and reachable while you want captions. For live
use, you need Windows 10/11 or Linux, the NVIDIA driver and a GTX 16-series,
RTX 20-series or newer card with at least 6 GB of graphics memory.

Allow 7 GB of free disk space for ivrit.ai Whisper Turbo. With 8 GB or
more of graphics memory, Windows setup also installs large-v3 for finished
Hebrew lines and **requires 12 GB free** on first install. On Linux the
second model is optional. Allow another 1.6 GB for the general model if
you use other spoken languages. See
[Home computer requirements](home-computer-requirements.md).

## Setting it up on Windows

A first install downloads about 1.6 GB for Turbo alone or 4.6 GB for
both speech models. Allow extra data for Python and other software.
The total download size varies.

**In development.** Windows setup shows the estimate for the speech
files before downloading them. It also works in folders with an
apostrophe in the name.

1. **Download [Ozen-Home-Setup.cmd](https://github.com/arbelonson-source/ozen/releases/latest/download/Ozen-Home-Setup.cmd) on the computer.**
   To send the link from the phone, open **Settings**, then **Transcription engine**
   (manoa timlul) and choose **Home computer** (ha-machshev ba-bayit).
   In the section that appears, tap **How to set up the home computer**
   (eich mechinim et ha-machshev ba-bayit), then **Send the download link**
   (shlichat kishur ha-horada). Send it to yourself and open it on the computer.
2. **Double-click the file.** If Windows warns that it protected your PC,
   stop and check that the file came from
   [Ozen’s release page](https://github.com/arbelonson-source/ozen/releases/latest).
   Leave Windows protections on.
   The request for administrator permission is separate. Approve it only
   if you trust the file and want to install Ozen.
   The launcher fetches the setup files, checks your card and free space,
   then asks whether to install. The default folder is `C:\ozen`.
   Allow 10 to 30 minutes.
3. **Choose how the computer will be used.** Setup may ask about these settings.
   - **Private network.** The firewall allows the phone in on private
     networks. Say yes only if all connected networks Windows calls public
     are trusted home networks. You can also change just your home network
     under **Settings → Network & internet → Wi-Fi** or **Ethernet**.
   - **Sleep.** You can prevent sleep and hibernation while plugged in.
     The screen can still turn off.
   - **Away from home.** Choose no for home use only. Choosing yes sets up
     [Tailscale Funnel](#how-the-phone-finds-the-computer). Sign in or
     create a free account in the browser and allow Funnel if asked.
     If you pair with the internet address, both devices need internet
     access for captions from this computer, even on your home Wi-Fi.
     You can rerun setup later to add this.
4. **[Scan the QR code](#connecting-the-phone)** on the page that opens.
   To show it again, choose **Ozen - pair a phone** from the Start menu.

Setup downloads the speech models and waits for the server to answer
before showing the pairing page. It saves the secret in
`C:\ozen\pairing-code` and adds two
private-network firewall rules, `Ozen server` on port 8765 and
`Ozen server (encrypted)` on port 8766. Windows starts the server at boot
and restarts it if it stops. If Windows refuses startup before sign-in,
setup tells you someone must sign in after a restart. The log is
`C:\ozen\server.log`.

The setup log normally goes to
`%USERPROFILE%\Ozen\setup.log`.

## Setting it up on Linux

On Windows, use the [Windows installer](#setting-it-up-on-windows) for
home Wi-Fi. Under WSL, pairing skips the internal address because the phone may
not reach it. A working Funnel or an explicit `--address` still works.

On Linux, use the **Source code** archive from the
[release](https://github.com/arbelonson-source/ozen/releases/tag/v0.4.130).
The separate `ozen-home-server.zip` is for Windows and lacks `setup.sh`.
Extract the source and open a terminal in its `server` folder. You'll need
Python 3 with `venv` (on Ubuntu, `sudo apt install python3-venv`).

Choose one command to run [setup.sh](../server/setup.sh).

- For a graphics card, run `bash setup.sh`.
- To try the processor instead, run `bash setup.sh --cpu`. It may be too
  slow for live captions.

For automatic startup with systemd, add `--service` to the command.
Keep custom settings in [options.txt](#keeping-it-updated).

Setup installs in `~/ozen-server` by default. It downloads the model,
starts the server in the background and waits up to five minutes for
an answer before printing the pairing code.
Open `~/ozen-server/pairing.html` on the computer and
[scan the QR code](#connecting-the-phone). If setup fails, check
`~/ozen-server/setup.log`.

Start only one copy. After rebooting without a service, run
`~/ozen-server/run.sh`. With at least 8 GB of graphics memory, you can
use a [second model for finished Hebrew lines](../server/README.md#models-and-caption-settings).

## How the phone finds the computer

- **At home**, connect both devices to the same network. The computer
  can use Ethernet. Scanning the home QR code gives the phone the
  computer's address and certificate fingerprint. The phone checks that
  certificate and uses an encrypted connection on port 8766. A home
  address typed as a number uses unencrypted port 8765. If a firewall
  blocks the phone, see the [network instructions](../server/README.md#reaching-it-from-the-phone).
- **Away from home**, optional Tailscale Funnel gives the computer a public
  `wss://` address. The connection is encrypted to the Funnel on the
  computer. You still need the pairing code. Both devices need internet
  access. Allow about 120 MB per hour on mobile data.

If Funnel setup didn't finish, the QR code uses the home address.
When the address changes, for example after replacing a router or adding
Funnel, make a fresh QR code and scan it again. Use **Ozen - pair a phone**
on Windows or `~/ozen-server/venv/bin/python ~/ozen-server/pairing.py`
on Linux.

## Connecting the phone

### The easy way

Scan the QR code on **your own computer's pairing page** with the Camera
on iPhone or iPad, or the camera or QR scanner on Android. Tap the Ozen
link. Both apps recognize `ozen://` links.

When Ozen asks **Connect to the home computer?** (lehitchaber la-machshev
ba-bayit?), check that the computer name or address matches the page.
Tap **Connect** (lehitchaber) only if you recognize it. The phone saves
the address and code and selects **Home computer** (ha-machshev ba-bayit)
under **Transcription engine** (manoa timlul).

If the link came through incomplete, scan again up close. The phone
refuses pairing links that lack a secure connection. If
you see **Ozen didn’t use this link**, update the computer and scan the
new QR code.

### Typing it in

In Settings, under **Transcription engine** (manoa timlul), choose
**Home computer** (ha-machshev ba-bayit). Changing the engine restarts
listening. The **Home computer** section then appears below it.

Prefer the QR code at home. Typing the plain home address sends sound,
names and the code unencrypted over your network. The QR code includes
the certificate information needed to encrypt that connection.

1. In **Computer address** (ktovet ha-machshev), type the address from the
   pairing page and tap **Save address** (shmirat ha-ktovet). A number
   like `192.168.1.20` works on the home network. For an internet address
   use `wss://`. The app converts `https://` to `wss://` and refuses
   unencrypted public addresses.
2. In **The pairing code from the computer** (kod ha-tzimud me-ha-machshev),
   type the code. Tap **Save code** (shmirat ha-kod). Afterwards the row
   says **Pairing code saved on the phone** (kod tzimud shamur ba-telefon).

### Test connection

Tap **Test connection** (bdikat chibur) once you have an address and
code. Ozen first tries to save valid changes, then checks the saved
connection and times the reply. Check for a warning if either field
couldn't be saved. The test itself sends no audio. Changing the saved
details can restart live captions.

| What it says | What it means | What to do |
| --- | --- | --- |
| "Connected: the computer answered in" a number of ms | The computer is there and accepted the code. | Nothing. |
| "The computer answered but didn’t accept the code." | The computer is on, but the code on the phone is not the one it expects. | Scan the QR code again, or type the code again. |
| "No answer from the computer." | The phone cannot reach it. | Check that it is on and awake, and on the same home network (or online for a Funnel address). If it moved to a new network, scan its QR code again. On an iPhone, the message also says to check that Ozen is allowed under Settings › Privacy & Security › Local Network. |
| "The computer answered, but not as Ozen expected. Restart Ozen on the computer, or scan its QR code again." | The computer is on, but it answered with an error or with something the phone does not understand. | Restart Ozen on the computer, or scan the QR code again. |
| "The computer answered, but the secure connection didn’t match, or something else is answering on that port. Check the port number in the home computer settings, or scan its QR code again." | The computer, or something else on that port, answered, but not in the secure way the phone expects. Check for a wrong port, the wrong kind of address or an untrusted certificate. | Check the port number in the home computer settings, or scan the QR code again. |
| "The computer’s pairing changed. Scan its QR code again." | The certificate differs from the one the phone saved, for example after reinstalling the server. | Check the computer before scanning its new QR code. |
| "The home computer can’t caption …" (with the language's name) | The speech model on the computer does not know the language the phone is set to. | See [When the computer cannot caption the language](#when-the-computer-cannot-caption-the-language). |
| "The address or code is missing" | One of the two is empty. | Fill in both. |
| "Outside the home network, use the address that starts with wss://" | The address is a plain one for a computer out on the internet. The phone won't send the sound, the code and the names there unencrypted. | Type the computer's address that starts with `wss://`. |

For a plain address outside the home network, tap the warning on the
caption screen to open Settings. Ozen waits for an encrypted address.

A busy message means all sessions are in use. Ozen retries
automatically. If Android says it couldn't open the saved pairing code,
try again and restart the phone if it keeps happening.

### Speed or accuracy

The slider **Speed or accuracy** (mehirut mul diyuk) sets how many
wordings the computer weighs per finished sentence. The default is 5 of 7.
A lower setting can finish lines sooner but may introduce more errors.
**Back to the usual setting** (chazara la-hagdara ha-ragila) undoes a change.

## Calls from family

**In development.** The goal is for someone to call the usual number,
the iPhone to ring and large captions to appear after Accept. A family
member sets up a second number and keeps the home computer awake and online.
A private web link is another way to call.

Keep forwarding off. This has only been tried with test equipment, and
telephone audio is unencrypted. Keep another way to reach each other.
Do not rely on this for emergencies.

The [family guide](design/call-setup.md) explains setup and how to undo it.
Reload the pairing page to see when Ozen last checked the line, whether
it could reach the service that wakes the phone and how many phones
registered. If the check is old or a phone is missing, check the computer
and open Ozen on the phone. Test away from home Wi-Fi too.

## When the computer is off, asleep or out of reach

A sleeping computer answers nothing, just like an off one. What happens
then depends on whether the phone has a usable backup model.

- **With the backup.** The phone's own Whisper model can take over.
  Captions carry on. The phone keeps checking the computer and goes back to
  it when the connection is stable, usually at a pause in speech. The
  status line says the phone is carrying on by itself.
- **Without the backup.** Captions stop and wait. The phone asks the
  computer again about every 15 seconds while Ozen is on screen and
  starts captions once it answers. The status line can offer to add a
  backup. A backup that finishes downloading during the wait can take
  over by itself.

**Background retries** slow down on both phones. With Ozen out of sight or the
screen off, the phone asks less often after two minutes, up to every
five minutes, and asks at once when it joins a network or Ozen is back
on screen. On Android, after about ten minutes of that it no longer stays
awake just to ask. With the screen and sound alerts off, it can wait
until the phone wakes. On an iPhone with sound alerts off, iOS may pause
Ozen in the background until you open it again.

While captions wait, enabled sound alerts can still use the microphone.
Ozen doesn't send sound to the computer during the wait.

To prepare a backup, tap **Download a backup to the phone**
(horadat gibui la-telefon) under **Home computer** (ha-machshev ba-bayit)
before you need it. You'll need space on the phone. Downloads normally
wait for Wi-Fi. On iPhone, you can confirm **Download now over cellular
data** for this download. Android also honors **Download models on
cellular data too** in Settings. Mobile data charges may apply.

If the computer rejects the code, the phone uses its backup if available.
Otherwise captions stop. Scan the QR code again.

If the computer drops out mid-sentence, the backup can replay up to
about 20 seconds of recent speech since the last finished line. A
partial line that began in that time is replaced by the replayed words.
If the replay produces no words, the partial line stays.

An unexpected reply or a secure connection error can also trigger
automatic retries and a switch to the backup. See
[Test connection](#test-connection) for what to check. If the address
or code is missing, open Settings and enter both or scan the QR code.
Waiting for another attempt won't fix a missing address or code.

## When the computer cannot caption the language

For speech in languages other than Hebrew, the standard server downloads
a separate general Whisper Turbo model the first time it's needed.
A successful connection doesn't guarantee accurate captions.

If the computer rejects the selected language, **Test connection** and
the caption screen say “The home computer can’t caption …” with the
language's name. Ozen doesn't retry on a timer. A usable backup can take
over. Otherwise captions wait and enabled sound alerts keep listening.
Tap the message to pick another **Transcription engine** (manoa timlul)
or check **Spoken language**.

- **Amharic.** Consider a [cloud service that supports Amharic](cloud-services.md#languages)
  and check important words with the speaker. Ozen skips
  automatic fallback to the phone for Amharic because its models are
  unreliable in that language.
- **Hindi.** On the phone, Tiny, Base and Small struggle with Hindi, and
  even Turbo makes frequent errors. Try the home computer or a cloud
  service and check important words.

In a [test of Whisper Turbo on a laptop](android-wer-fleurs-languages.md),
the word error rate was 197.2% for Amharic and 32.5% for Hindi. Extra
words the model added count as errors, so the rate can exceed 100%.
The test used ten clips per language and measured the model separately
from the home server.

If the computer doesn't answer at all, see
[Troubleshooting](troubleshooting.md#the-home-computer-settings--home-computer--test-connection).
A sleeping computer or Windows marking your network as public can block
the connection.

## Keeping it updated

Get the [newest release](https://github.com/arbelonson-source/ozen/releases/latest)
when updating. Updating in the same folder normally keeps the
pairing code and certificate. If either changes, scan the new QR code.

**Current source** keeps server options in `C:\ozen\options.txt` on
Windows or `~/ozen-server/options.txt` on Linux. Put one option and its
value on each line, then restart the server. For example, to accept
connections only from this computer, add `--host 127.0.0.1`. Use quotes
around values with spaces. Options are read as text, without running
commands.

The first update copies options from the server command in `run.cmd`
or `run.sh` and from the Linux service's `ExecStart` line for that
launcher. Setup leaves an existing `options.txt` alone. It still replaces
the launchers and, with `--service`, the service file. Keep other service
changes in a [separate override](../server/README.md#starting-with-the-computer).

Older installers ignore `options.txt`. Save your changes first and avoid
running an older installer if you rely on a network restriction. It can
start the server on the home network immediately.

- **Windows.** Download a fresh `Ozen-Home-Setup.cmd` and double-click it.
  The installer downloads the server ZIP for its own release.
- **Linux.** Get the updated source files first. In the new `server`
  folder, repeat the [Linux setup](#setting-it-up-on-linux) with the
  same options and install folder. Stop any server you started by hand
  first. Repeat `--service` to update an automatic installation.

A “Your home computer’s Ozen is out of date” warning appears
on the caption screen and in **Settings → Home computer** when the server
reports an old version or gives no version. **The v0.4.129 server gives
no version**, so reinstalling that release won't clear the message.
Captions can still work. Check the bottom of the pairing page for the
server version. A Linux source archive can show `dev` when the version
is unknown. In that case the phone cannot tell if an update is due.

The server reuses cached models. To fetch a fresh copy on the next start,
remove only that model's `models--...` folder if no other program needs it.
See the [server README](../server/README.md) for locations.

## Removing it

**On the phone**, open **Settings**, then **Home computer** (ha-machshev
ba-bayit), tap **Delete code** (mechikat ha-kod) and confirm. Until
you pair again, captions use the phone's backup if available and stop
otherwise. You can also change the **Transcription engine** (manoa timlul).
Deleting the code on one phone leaves other paired phones connected.

**On the computer**, use the uninstall scripts in the
[current source](../server/), even for a v0.4.129 installation. Review
the list before confirming. Removing the server deletes the pairing code,
certificate and any diagnostics reports saved there.

### Windows

The v0.4.129 setup has no uninstaller. Open PowerShell as administrator
in the current source's `server` folder and run the following, replacing
`C:\ozen` if you chose a different folder.

```powershell
powershell -ExecutionPolicy Bypass -File .\setup-windows.ps1 -Uninstall -Dir C:\ozen
```

If you installed this release, you can instead run the copy in
your install folder, which detects the folder automatically.

```powershell
powershell -ExecutionPolicy Bypass -File C:\ozen\setup-windows.ps1 -Uninstall
```

This removes the startup task, both Ozen firewall rules, the **Ozen - pair
a phone** shortcut and the server files. It normally keeps the speech
models in `hf` and shows their size. Add `-RemoveModels` to remove them
too. The setup log and Tailscale stay. If nothing else uses Funnel,
`tailscale funnel reset` clears **all** Funnel settings on this computer.
If only Ozen used Tailscale, you can then uninstall it in **Settings → Apps**.

### Linux

**Do not use the v0.4.129 script for removal.** It ignores `--uninstall`
and runs setup again. Stop any copy you started manually. In the current
source's `server` folder, use the command below. If you set `OZEN_HOME`
when installing, use the same setting here.

```sh
bash setup.sh --uninstall
```

The script asks first unless you add `--yes`. It stops the server started
by setup, removes the user service if present and deletes the install
folder. It keeps the speech models by default, including a cache inside
the install folder and the folder holding that cache. It shows their
size. Add `--remove-models` only if nothing else needs these files.
If you changed `HF_HOME`, `HF_HUB_CACHE` or `HUGGINGFACE_HUB_CACHE`,
repeat the setting used at setup.

**To remove the build 129 server by hand**, stop it in the terminal.
If you installed the systemd service, remove it too.

```sh
systemctl --user disable --now ozen-server
rm ~/.config/systemd/user/ozen-server.service
systemctl --user daemon-reload
```

Check the install folder for anything you want to keep before deleting it.
Move any model cache you placed inside it first. The following command
deletes **everything** in the default install folder. Substitute the actual
Ozen folder if you set `OZEN_HOME`.

```sh
rm -r ~/ozen-server
```

By default the models remain in `~/.cache/huggingface/hub` in folders
starting with `models--`. Remove only the models Ozen used and only if
nothing else uses them.

With either method, remove only the firewall rules you added. Use the
same network range you chose during setup.

- For the encrypted connection, run `sudo ufw delete allow from 192.168.1.0/24 to any port 8766 proto tcp`.
- If you also allowed the plain connection, run `sudo ufw delete allow from 192.168.1.0/24 to any port 8765 proto tcp`.

If you enabled startup before sign-in and no other service
needs it, undo that setting with `sudo loginctl disable-linger "$USER"`.
