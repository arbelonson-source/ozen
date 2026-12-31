# Ozen home server

The phone sends microphone audio to your computer over the network. The
computer uses ivrit.ai's Whisper Turbo for live Hebrew captions and sends
the words back. For live use, see the [graphics card and disk
requirements](../README.md#home-computer-requirements). Linux also has a
slower CPU option for trying it out.

For a fallback, choose **Settings → Home computer → Download a backup
to the phone**. Then the phone can keep captioning by itself when the
computer is unreachable. Without a backup, captions wait while enabled
sound alerts keep listening. With Ozen on screen, the phone normally
reconnects within about 15 seconds of the server answering.
With Ozen out of sight or the screen off, the phone asks less often after two minutes, up to every five minutes, and asks at once when it joins a network or Ozen is back on screen.
On Android, after about ten minutes of that it no longer stays awake just to ask.
With the screen and sound alerts off it asks the next time the phone wakes.
On iPhone with sound alerts off, iOS may pause Ozen until you open it
again. See [the phone guide](../docs/home-computer.md) for backup options.

In tests on an RTX 2080 Ti, the first words of a line appeared about a quarter
of a second behind the speaker. The finished line reached the phone about
0.8–1 second after it was said (0.7 s of that is the quiet the server waits for
before it calls a line finished). The [main README](../README.md#home-computer-requirements)
has measurements for other cards.

## Which version are you using?

[Build 130 (v0.4.130)](https://github.com/arbelonson-source/ozen/releases/tag/v0.4.130)
includes the changes marked **current source** in this guide. On Windows,
use the installer from that release. On Linux, download its source code
and open the `server` folder. The Windows server ZIP omits `setup.sh`.

Build 130 shows the server version at the bottom of the pairing
page and sends it to the phone on connection. Linux setup uses the Git
description when available. A copy without version information shows
`dev`. Build 129 has no version line on the pairing page.

**After build 130**, Linux setup can also read the version from the name
of a release’s **Source code** folder. Keep the `ozen-X.Y.Z` folder name
until setup finishes. A Git checkout or a supplied `server/VERSION` file
takes precedence. Renaming the folder can change the version shown.

## Running it on Windows

Use Windows 10 or 11 with the NVIDIA driver and a GTX 16-series or
RTX 20-series card or newer. With 6 GB of graphics memory, allow 7 GB of
free disk space. With 8 GB or more, setup automatically adds the more
accurate model for finished lines and needs 12 GB free. The Windows
installer requires a supported card.

Download [Ozen-Home-Setup.cmd](https://github.com/arbelonson-source/ozen/releases/latest/download/Ozen-Home-Setup.cmd)
and double-click it. It asks Windows for permission and downloads the
setup files. Setup checks the card before downloading the large files,
installs into `C:\ozen` and offers optional access away from home through
[Tailscale Funnel](#reaching-it-from-the-phone). This gives the computer a
public address and needs a browser sign-in. Setup shows a QR code for the
phone. **Ozen - pair a phone** in the Start menu looks up the address again
each time you open it. If the address changes, scan the new code.

For a manual install, open PowerShell as administrator in the extracted
server ZIP or the source tree's `server` folder and run

```
powershell -ExecutionPolicy Bypass -File setup-windows.ps1
```

Add `-Quiet` to skip questions when updating. **Current source** also
writes `%USERPROFILE%\Ozen\setup.log`, downloads the Hebrew models during
setup and waits up to five minutes for the server to answer. With build
129 the first server start downloads the models, so the QR code can appear
before captions are ready.

Setup makes a pairing code once (`C:\ozen\pairing-code`), lets the phone in
through the firewall on home networks, and registers a task that starts
the server when Windows starts, before anyone logs in, and restarts it if it
stops (also when three passes in a row fail, as after a graphics-driver
fault). Running setup again keeps the code but replaces `run.cmd`.
**Current source** keeps [custom options](../docs/home-computer.md#keeping-it-updated)
in `C:\ozen\options.txt`. Edit that file and restart the server.
If Windows only allowed the server to start at sign-in, subsequent
installs keep that setting. The server log is `C:\ozen\server.log`.

### When the phone can't reach it

- **Asleep.** A sleeping computer answers nothing. Setup offers to stop it
  sleeping while plugged in. To do this yourself, go to Settings → System → Power → "When
  plugged in, put my device to sleep after" → Never.
- **"Public" network.** The firewall rules apply only on private networks.
  Setup offers to mark all connected public networks as private. If any
  are shared, decline and change only your trusted home network in
  Settings → Network & internet → Wi-Fi (or Ethernet) → your network →
  Network profile type → Private network. A `-Quiet` update only warns.
- **Models won't load.** When another program leaves the card short of memory,
  the server loads the models in `int8_float16` instead of `float16`, which
  takes about a third less of the card, and the log says "the speech models
  run in int8_float16". If even that doesn't fit, `C:\ozen\server.log` says so
  in plain words ("could not load or run the speech models on the graphics
  card"). With the launcher running, the server tries again every minute.
  Close games or other programs using the card, or update the NVIDIA driver.

### Removing it

**Current source** saves the uninstaller in the install folder. In
PowerShell as administrator, use that folder's path in this command.

```
powershell -ExecutionPolicy Bypass -File C:\ozen\setup-windows.ps1 -Uninstall
```

**Build 129** has no uninstaller. Open PowerShell as administrator in
the current source tree's `server` folder and use its
[setup-windows.ps1](setup-windows.ps1) directly.
Replace `C:\ozen` with your install folder if different. This works even
if the graphics card was removed.

```powershell
powershell -ExecutionPolicy Bypass -File .\setup-windows.ps1 -Uninstall -Dir C:\ozen
```

Review the list before confirming (`-Yes` skips confirmation). This
removes the startup task, both Ozen firewall rules, the Start menu
shortcut and the install folder's contents, including pairing details and
reports. The script checks for an Ozen installation before removing it.
It keeps the speech models in `hf`, the uninstall script and a marker so
you can remove the models later. It shows their size and the command to
remove them too (`-RemoveModels`).

The setup log and Tailscale remain in place. If nothing else uses Funnel,
`tailscale funnel reset` removes all Funnel settings on this computer.
If no other program needs Tailscale, uninstall it in Settings → Apps.
On the phone, delete the code in **Settings → Home computer** to return
to the phone's own model.

## Running it on Linux

For home Wi-Fi on Windows, use the [Windows installer](#running-it-on-windows).
Under WSL, pairing skips the internal address because the phone may
not reach it. A working Funnel or an explicit `--address` still works.

On Linux, use the NVIDIA driver for graphics acceleration. Both Linux
options need Python 3 with `venv` and `ensurepip`
(`sudo apt install python3-venv` on Ubuntu).

From the source tree's `server` folder run **one** of these commands.

| Command | Use | Free disk space for current setup |
|---|---|---|
| `bash setup.sh` | NVIDIA card with at least 6 GB, Hebrew Turbo model | 7 GB |
| `bash setup.sh --cpu` | Slower trial on the processor, using `int8` | 5 GB |

Both install in `~/ozen-server` by default. They print the pairing code,
keep it in `~/ozen-server/pairing-code` readable only by you and try to
make `pairing.html`. Open that file to [pair the phone](#pairing-the-phone).
Keep the code private.

**Current source** checks disk space on first install and checks the
graphics card unless you use `--cpu`. It downloads the Hebrew Turbo
model, starts the server in the background and waits up to five minutes
for an answer. The setup log is `~/ozen-server/setup.log`.

Setup replaces `run.sh`, and `--service` also replaces `ozen-server.service`.
**Current source** keeps server options in `~/ozen-server/options.txt`.
For example, add `--final-model ivrit-ai/whisper-large-v3-ct2` on its
own line and restart the server to use the second model on every start.
To [update](../docs/home-computer.md#keeping-it-updated), get the newer
source files and run setup again with the same options, including
`--service` if you chose to start at boot.

**Build 129** only prepares the server. Start it yourself after setup.
Use the same command for a manual start after a restart if you have no
service. Start only one copy.

```
~/ozen-server/run.sh
```

### Models and caption settings

With 8 GB or more of graphics memory and 12 GB free on disk, Linux can
use a second model for finished Hebrew lines. Windows setup selects it
automatically. For a manual Linux start, use this command in place of
the one above.

```sh
~/ozen-server/run.sh --final-model ivrit-ai/whisper-large-v3-ct2
```

The fast model keeps writing the live words and the full one writes
each finished line. On a 2080 Ti that cut mistakes by about 15% with a
TV loud in the room or the speaker across it, for about 0.4 s more per
finished line.
If the full model fails on its own (the card runs short of memory for it),
the fast model writes the finished lines until it works again, and the log
says so once.

A voice detector skips a line with very little speech (under 5% of it,
and less than a fifth of a second in all). In a test, kitchen clatter and
TV room hum produced about ten invented lines a minute. The check cut
that to zero, with no change on real speech. It skipped 210 of 225
recordings of household sounds and noise. Without it, the
full model wrote "toda raba" (thank you) on 139 of them. `--speech-gate 0`
turns it off.

The optional `--enhance-mix` setting is off by default. To try it, the
server needs `onnxruntime` in its Python environment and a compatible
GTCRN model. Setup does not download that model. Supply its path with
`--enhance-model` or put `gtcrn_simple.onnx` beside `ozen_server.py`.

The phone's names list goes to the model twice, as a prompt and as
hotwords, and each copy is limited to about 100 tokens (two dozen names or
so, from the top of the list). The names share the model's context with
the caption itself, and with 60 names 98 of 120 test sentences came back
cut short.

Finished lines are written with beam 5 (`--beam`), live words with beam 1
by default. The phone's **Speed or accuracy** setting overrides the
default for finished lines. On the 2080 Ti, using
beam 5 cut conversation mistakes from 8.9% to 8.3% for about 0.15 s more
per finished line.

By default, the Hebrew models stay on the graphics card from startup. On
a computer that also runs games or other models, `--unload-after 15` loads
them only when a phone connects and frees the card after 15 minutes with no
phone connected. The phone hears back at once, and the first words come a
few seconds late while the models load. Testing the connection from the
phone or sending it a report loads nothing. If the card is too full to load
the models even in `int8_float16`, the phone can use a downloaded backup.
The next caption session tries the computer again.

A phone set to another spoken language than Hebrew is captioned by the
general Whisper Turbo model (`--general-model`, `large-v3-turbo` by
default), since the Hebrew models are trained for Hebrew alone. It is
downloaded from Hugging Face the first time a caption session needs it
(about 1.6 GB). It leaves the card after `--unload-after` minutes without
such a connection, or 10 minutes when that option is unset.
`--general-model ""` turns it off, and every phone gets the Hebrew models.
For Amharic, this model had a [197% word error rate in plain
whisper.cpp](../docs/android-wer-fleurs-languages.md), counting extra
words as well as mistakes. Ozen has no equivalent measurement for
Amharic on the home server. For Amharic captions, use a
[cloud service](../docs/cloud-services.md) that supports the language.

Each connection is logged with what it was for (`check` when the phone only
tests that the server is there, `captions` when it streams, `report` when it
sends a diagnostics report to keep in `reports/`) and the app build
that made it. The summary shows minutes of audio, lines written, and
how long a finished line took. Measurements on the same card make live lines
lag by many seconds, so run them only when the log shows no captions session.

The Hebrew Turbo model is about 1.6 GB and the full model adds about 3 GB.
The server downloads any missing model the first time it loads it. Once
cached, it can start offline. In a test with only the home network up,
using the cached copy cut startup from 4.5 minutes to 2.5 seconds.
The server uses the cached version until you remove its `models--...`
folder, then downloads the latest one on next use. The default cache is
`C:\ozen\hf\hub` on Windows and `~/.cache/huggingface/hub` on Linux.

### Starting with the computer

Windows setup registers the startup task. On Linux with systemd, the
**current source** can create and enable a user service for you. From
the source tree's `server` folder run

```sh
bash setup.sh --service
```

Add `--cpu` for a processor installation. Setup enables the user service
at boot, replaces the background server started by the same installer
and sets a five-second restart delay. If you started `run.sh` in a
terminal, stop that copy first.

For settings that apply only to the service, use a separate override.
For example, to add the second model on a card with 8 GB or more, run
`systemctl --user edit ozen-server` and save this override. Adjust the
path if you changed `OZEN_HOME`, then run
`systemctl --user restart ozen-server`.

```ini
[Service]
ExecStart=
ExecStart=%h/ozen-server/run.sh --final-model ivrit-ai/whisper-large-v3-ct2
```

**Build 129** needs manual service setup. Stop any copy running in a
terminal. Create `~/.config/systemd/user/` if necessary.
Save this as `~/.config/systemd/user/ozen-server.service`.
Omit `--final-model` and its value for CPU
use or a card under 8 GB.

```ini
[Unit]
Description=Ozen home server

[Service]
ExecStart=%h/ozen-server/run.sh --final-model ivrit-ai/whisper-large-v3-ct2
Restart=always
RestartSec=10

[Install]
WantedBy=default.target
```

```
systemctl --user daemon-reload
systemctl --user enable --now ozen-server
sudo loginctl enable-linger "$USER"
```

The last line allows the service to start at boot, before anyone signs
in. For either service, read the log with `journalctl --user -u ozen-server`.

### Removing it on Linux

Run the **current source** script from its `server` folder. The script
in build 129 ignores `--uninstall` and runs setup again. If you used a
custom `OZEN_HOME`, supply the same setting. Stop any manually started
copy first.

```
bash setup.sh --uninstall
```

The script lists what it will remove and asks first (`--yes` skips the
question). It stops the background server started by setup, removes the
systemd user service if present and deletes the install folder, including
pairing details and reports. It checks for an Ozen install and refuses
your home folder.

Speech models stay in the Hugging Face cache by default. The script shows
how much space they use. It also keeps a cache inside the install folder
and its containing directory. Add `--remove-models` only if nothing else
needs those files. If you changed the cache path, give the same `HF_HOME`
or `HF_HUB_CACHE` setting again. Any firewall rules you added and the
account's start-at-boot setting stay in place. If no other services need
that setting, undo it with `sudo loginctl disable-linger "$USER"`.

## The log file

On Windows, open `C:\ozen\server.log`. On Linux, a manual `run.sh`
launch writes to the terminal and the systemd service uses the journal
(`journalctl --user -u ozen-server`). The background server started by
current Linux setup without `--service` writes to `~/ozen-server/server.log`.

- **Build 129** moves the Windows log to `server.log.1` when it exceeds
  5 MB, checked only at server startup. It can grow larger between starts.
- **Current source** uses `--log-file` for Windows and for the Linux
  background launch. At 5 MB the server rotates the log and keeps two
  previous files (`server.log.1` and `server.log.2`), about 15 MB total.
  A separate `server.err` catches output such as crash messages. If it
  exceeds 5 MB, Windows moves it to `server.err.1` at startup. Linux
  checks it when the launcher retries, keeping the original if copying
  fails. Linux restricts the log files to your account. Windows uses the
  install folder's permissions.

## When something goes wrong

Both versions show encrypted connection problems on the pairing page.
With **build 129**, check the log for other failures. Its Linux launcher
retries only after exit codes 3 and 4 (graphics or model failures).

**Current source** also shows the latest problem in red on the pairing
page and saves it in `last-problem.txt`. The notice clears when the
models load, the port opens or a phone with the right code connects.
Refresh the page or [make it again](#pairing-the-phone) if it looks
out of date. The following messages and retry rules apply to this version.

- **“wrong pairing code from ...”** The phone sent a different code,
  possibly from an old QR code. The log gives the address and omits both
  codes. Scan the current QR code on that phone.
- **“Another program is already using port 8765”** Check whether a copy
  of Ozen is already running on that port or the one you gave with
  `--port`. On a port conflict Ozen waits a minute before exiting with
  code 5. The launcher adds its usual delay, five seconds on Windows.
- **The server stopped.** On Linux, `run.sh` waits 5 seconds between
  restarts at first, rising to 5 minutes after repeated failures. It
  restarts the server after every exit except 0 (stopped on purpose),
  2 (a usage error or a missing or invalid `pairing-code`), 126 and
  127 (the program could not be started), and 129, 130 and 143 (stopped by a
  hang-up, Ctrl+C or a stop request). A crash, such as 1, 134, 137 (out of
  memory) or 139, is written as "stopped unexpectedly (exit status N)" and the
  server starts again after the growing wait. Look in `server.err` after
  `setup.sh` without `--service`, in the journal under the systemd
  service or in the terminal when you run `run.sh` yourself. With the
  service (`Restart=always`, `RestartSec=5`), systemd starts
  `run.sh` again after any exit of it, even 0, 2, 126 or 127, so the list above
  applies only to terminal and `setsid` launches. On Windows, `run.cmd`
  starts the server again after every exit, including a clean stop. To
  stop the scheduled copy, stop **Ozen server** in Task Scheduler.
- **“The speech models could not be loaded”** Check the log for the
  exact error. The card may lack free memory or need a newer driver.

## Pairing the phone

Open `pairing.html` in the install folder. Scan the QR code with the
iPhone Camera or an Android camera or QR scanner. Tap the Ozen link,
check the computer's address and confirm. Scanning lets Ozen verify the
computer's certificate on your home network. Typing the plain home address
and code by hand in **Settings → Transcription engine → Home computer**
uses an unencrypted connection. See [connecting the phone](../docs/home-computer.md#connecting-the-phone)
for details.

To regenerate the page, use **Ozen - pair a phone** on Windows or run
the matching command below. The printed link contains the pairing code.
Keep it private.

| System | Command |
|---|---|
| Windows PowerShell | `C:\ozen\venv\Scripts\python.exe C:\ozen\pairing.py` |
| Linux | `~/ozen-server/venv/bin/python ~/ozen-server/pairing.py` |

Add `--lan` for the home network or `--address wss://<computer>.<tailnet>.ts.net`
with your actual Funnel address.

## Reaching it from the phone

- **Same Wi-Fi.** The phone uses the computer's home address, such as
  `192.168.1.20`. Windows setup adds private-network firewall rules for
  `Ozen server` (port 8765) and `Ozen server (encrypted)` (port 8766).
  On Linux with UFW enabled, allow the encrypted connection from your
  home network with `sudo ufw allow from 192.168.1.0/24 to any port 8766 proto tcp`,
  replacing `192.168.1.0/24` with your network's range. Only if a phone
  still needs the plain connection, use the corresponding rule
  `sudo ufw allow from 192.168.1.0/24 to any port 8765 proto tcp`. Funnel reaches
  the server from the computer itself.
- **Encrypted at home.** The QR code for a home address carries the
  fingerprint of a certificate this computer makes for itself. Keep
  `lan-cert.pem` and `lan-key.pem` next to the pairing code. If either
  file is lost or damaged, Ozen makes a new certificate and each phone
  needs to scan the QR code again. The phone connects to
  port 8766 over TLS and accepts only that certificate, so the sound, the
  code and the names list can't be read on the Wi-Fi. If the encrypted
  port can't open, check the pairing page and log. If another program
  is using 8766, close it and restart Ozen. If `cryptography` is missing,
  run setup again. Phones paired to the encrypted port need it to work.
  Older pairings keep using the plain port until you scan the QR code
  again. To disable encryption, pass `--tls-port 0` to both the server
  and the pairing script.
- **Away from home.** Tailscale Funnel gives the server a public `wss://`
  address with a trusted certificate. Only the computer needs Tailscale.
  Run `tailscale funnel --bg 8765` on that computer (in the Windows
  command prompt for WSL, if the server is reachable from Windows on
  localhost), then enter
  `wss://<computer>.<tailnet>.ts.net` in the phone. The
  `https://<computer>.<tailnet>.ts.net` that the funnel command prints works
  too. The app turns it into `wss://`. Or [regenerate the pairing page](#pairing-the-phone).
  While a Funnel reaches port 8765 at its root (or a server started with
  `--port`, given to `pairing.py` the same way) the QR code carries that
  address, and otherwise the home Wi-Fi one. A phone paired with the Funnel
  address keeps using it on the home network. Both devices then need internet
  access for captions from this computer, even at home. For a direct home
  connection, regenerate the [pairing page](#pairing-the-phone) with
  `--lan` and scan the new QR code. Only someone with the pairing code gets
  captions. Away from Wi-Fi the phone uses about 120 MB of mobile data an hour.

## Calls

**In development.** The computer can carry a call from a web page to a
phone. A relative opens a private link in any browser, types a name and
talks. The phone gets the call as if it were another microphone, so
captions, name alerts and History can work on it.

For ordinary calls, follow the [family setup guide](../docs/design/call-setup.md).
On Linux, from the installed Ozen folder, run `venv/bin/python home_calls.py setup`
with the server stopped. Start it again and run `venv/bin/python home_calls.py status`.
Only the push service needs the extra Python package `h2`. To enable push, run `venv/bin/python -m pip install 'h2>=4.3,<5'` in the installed Ozen folder before starting the server. Skip this step for captions alone.

The line and push each start only with their own settings in `~/.ozen-calls`.
A missing line still allows links. Missing push means a phone must already be connected.
The pairing page shows the last check. Paired phones on the calls connection
receive one `call_status` frame per check with `line` and `push` booleans,
`phones` (registered count), `checked` (Unix seconds) and a short `message`.

After two password refusals, Ozen waits an hour before the next pair of
attempts. Restarting keeps that pause. The pairing page shows the problem
in place of the summary.

A paired phone can send `{"type":"device","push":null,"forget":"<token>"}`
on a new connection to remove that registration. Omitting `forget` removes
the registration named earlier on the same connection. After losing the
connection during Answer, a woken phone can send the same answer again
within ten seconds. Send the device registration first if it was already
identified. Once phone audio arrives, losing the connection ends the call.

Limits during development

- Use a test build that supports calls. Keep forwarding off. Only local
  tests have run. Telephone audio is unencrypted and may fail behind a router.
  The [line notes](../docs/design/phone-line.md) explain provider limits.
- **It is not for emergencies.** The page says so too.
- The caller needs the [away-from-home address](#reaching-it-from-the-phone),
  because browsers give the microphone only to `https` pages.

The computer passes the sound on. It doesn't transcribe, record or save a
call, and the log says only that one began, that it ended and how long it
was. The phone keeps the text in History, and if it uses an online speech
service, that service hears the caller. The page tells callers both.

- **The link is the key.** It has 128 random bits and is not the pairing
  code. Anyone who has it can ring. A phone can ask for a new link, and the
  old one stops at once. After three calls in ten minutes that nobody took,
  the link goes quiet for ten minutes, then for twenty, up to an hour. After
  six within three hours it goes quiet for three. An answered call starts
  the count again.
- **Limits.** One call at a time, 45 seconds of ringing, four hours a call,
  eight callers waiting to say hello. They are separate from the limits for
  phones and captions, so a crowd at the page can't take their places.
- **Files.** `call-links.json` holds the link and `call-devices.json` holds
  what is needed to wake a phone for a call. Both sit beside the
  certificate, readable only by your account on Linux. Keep them private.
- **When something fails.** If this part of the server can't start, or a
  phone can't be woken for a call, the pairing page says so. A connection
  that has gone dead is given up after about half a minute, sooner while
  someone talks, and the line is free again.
- **Turning it off.** Start the server with `--no-calls`.

The code is in `calls.py` and `call-page.html`. The top of `calls.py`
explains how another part of the server can place a call.

## Security notes

- **Two ports.** By default the server listens on all IPv4 addresses
  (`--host 0.0.0.0`) on port 8765 for plain `ws://` and port 8766 for
  `wss://` with the computer's own certificate. Ozen exposes no admin
  port or file access, and no web page except the [call page](#calls), which
  exists only once a phone has asked for calls. The Windows firewall rules are for private
  networks only, and Linux setup adds no rule.
- **The plain port is open on the home network too.** A phone that was paired
  by typing the address in, or before the encrypted port existed, sends the
  code and the sound over it unencrypted. The QR code defaults to 8766 for a
  home address. Someone on the same Wi-Fi who can see the traffic could read
  that. To close both ports to the home network, first move every phone to the
  Funnel address. Turn Funnel on, make a new QR code with `pairing.py` and scan
  it again on every phone, because a phone paired with a home-network code
  keeps that address. Only then run the server with `--host 127.0.0.1`, which
  Tailscale Funnel still reaches from this computer itself.
- **Tailscale Funnel.** Anyone can reach the public address. The encrypted
  connection ends at Funnel, which forwards to port 8765 on this computer.
  Ozen requires the pairing code to use the service.
- **Before pairing.** A connection cannot trigger a model load or start
  transcription before the code is verified. A silent connection is
  dropped after 10 seconds. Up to 1,024 connections can wait for an
  initial message, and each incoming message is limited to 4 MiB.
- **Pairing code.** Setup generates 96 random bits
  (`secrets.token_urlsafe(12)`). The server compares codes in constant
  time. The code never expires. To replace it, delete `pairing-code`,
  run setup again and scan the new QR code on every phone. Keep
  `pairing-code` and `pairing.html` private. Linux restricts them to the
  current account. On Windows check who can read the install folder.
- **Connection limits in current source.** The server replies to wrong
  codes at most once per second across all connections. When the queue
  of 32 fills, it drops further wrong attempts without a reply or log
  entry. Correct codes skip that queue. A connection that sends a flood of
  empty or tiny messages is cut. Up to 16 sessions can run at
  once. A further paired phone gets a “busy” reply and can use a
  downloaded backup. Build 129 lacks these two limits.
- **Audio and connections.** Above two minutes of queued audio, the
  server drops the oldest unprocessed sound. It sends a ping every
  10 seconds and disconnects if a reply takes more than 20 seconds.
- **Logs and reports.** The [log](#the-log-file) holds times, connection
  addresses, the app name and build (up to 80 characters), counts and
  errors. Ozen does not log caption text, audio or the pairing code.
  When you send a diagnostics report, the server saves it in
  `reports/<time>.txt`. It keeps the newest 50 and limits each report
  body to 1,000,000 characters, which may exceed 1 MB in UTF-8. Reports
  can contain conversation text. Keep them private and delete them when
  no longer needed.

## Checking it

```
cd ~/ozen-server && venv/bin/python try_server.py ws://localhost:8765 "$(cat pairing-code)" some-hebrew-16k.wav
```

This sends a 16 kHz recording to the server in real time, the way the phone sends
it, and prints each finished line and how long after it was said it
arrived. Give it a text file with what is said in the recording as a
fourth argument and it also prints the share of words it got wrong
(punctuation doesn't count).

Whether the server stays steady over hours (memory, threads, open files,
delay) is checked by [server-soak.py](../scripts/server-soak.py). See
[docs/home-computer-soak.md](../docs/home-computer-soak.md).
