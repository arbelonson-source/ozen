# Ozen home server

Runs the same Hebrew speech model as the phone (ivrit.ai's Whisper Turbo) on
a computer with an NVIDIA graphics card, and captions the phone's microphone
over the network. The phone can keep its own model as a fallback: once it
is downloaded (Settings → Home computer → "Download a backup to the
phone"), captions carry on from the phone by themselves when this server
can't be reached. Without it they wait, and start again within about 15
seconds of the server answering; the phone's sound alerts keep listening
meanwhile. With Ozen out of sight or the screen off, the phone asks
less often after two minutes, up to every five minutes, and asks at once
when it joins a network or Ozen is back on screen. On an iPhone with
sound alerts off, iOS may pause Ozen once it is out of sight, and then it
asks again only when Ozen is opened.

Measured on an RTX 2080 Ti: the first words of a line appear about a quarter
of a second behind the speaker, and the finished line is on the phone about
0.8-1 s after it was said (0.7 s of that is the quiet the server waits for
before it calls a line finished). The main README has measurements for other
cards.

## Running it on Windows

Needs an NVIDIA graphics card with at least 6 GB (8 GB or more for the
accurate finished lines), GTX 16-series / RTX 20-series or newer.

The easy way: download `Ozen-Home-Setup.cmd` from the newest release and
double-click it. It asks Windows for permission, checks the graphics card
before downloading anything (and says plainly when it isn't enough),
installs everything into `C:\ozen`, asks whether to use the computer away
from home too (Tailscale, one browser sign-in), and ends by showing the QR
code for the phone. The Start menu then has "Ozen - pair a phone" to show
the code again; it looks up the computer's address each time, so it stays
right after a new router.

By hand, in PowerShell as administrator, from this folder:

```
powershell -ExecutionPolicy Bypass -File setup-windows.ps1
```

`-Quiet` skips the questions (a re-run that only updates the server).

It makes a pairing code once (`C:\ozen\pairing-code`), lets the phone in
through the firewall on home networks, and registers a task that starts
the server when Windows starts, before anyone logs in, and restarts it if it
stops (also when three passes in a row fail, as after a graphics-driver
fault). With 8 GB or more it also runs the accurate model for finished
lines. Running it again updates the server and keeps the code; a computer
whose server starts at sign-in (Windows refused the before-sign-in start
the first time) keeps starting it that way without asking again. The log is
`C:\ozen\server.log`.

### When the phone can't reach it

- **Asleep.** A sleeping computer answers nothing. Setup offers to stop it
  sleeping while plugged in; by hand: Settings → System → Power → "When
  plugged in, put my device to sleep after" → Never.
- **"Public" network.** The firewall only lets the phone in on a network
  Windows calls private. Setup asks when it sees a public one (a `-Quiet`
  re-run only prints a warning); by hand: Settings → Network & internet → Wi-Fi (or
  Ethernet) → your network → Network profile type → Private network.
- **Models won't load.** When another program leaves the card short of memory,
  the server loads the models in `int8_float16` instead of `float16`, which
  takes about a third less of the card, and the log says "the speech models
  run in int8_float16". If even that doesn't fit, `C:\ozen\server.log` says so
  in plain words ("could not load or run the speech models on the graphics
  card") and the server tries again every minute. Close games or other
  programs using the card, or update the NVIDIA driver.

### Removing it

In PowerShell as administrator (the setup keeps a copy of its script in the
install folder; a computer set up with an older version has none there, so run
`setup-windows.ps1` from the setup files folder with `-Uninstall -Dir C:\ozen`
instead of `Ozen-Home-Setup.cmd`, which stops before copying it when the
graphics card is missing, too old, or too small; for a folder you gave with
`-Dir`, run the `setup-windows.ps1` in that folder, which removes the install it
sits in):

```
powershell -ExecutionPolicy Bypass -File C:\ozen\setup-windows.ps1 -Uninstall
```

It lists what it will remove and asks first (add `-Yes` to skip the question).
It stops and removes the startup task, removes the two firewall rules (`Ozen
server` and `Ozen server (encrypted)`), the Start menu shortcut "Ozen - pair a
phone" and the install folder (`C:\ozen`, or the folder you gave with `-Dir`).
It refuses any folder that is not an Ozen install, and touches nothing else.
Running it again is safe: it says there is nothing left to remove.

The speech models (in `C:\ozen\hf`, usually several GB) are kept, together with
the uninstall script so the models can be removed later, and the
message says how much space they take and the exact command to remove them too (add
`-RemoveModels`; if you used another folder, also `-Dir` with it). A folder is only removed if it holds
Ozen's `run.cmd` or `ozen_server.py`.
Tailscale is left installed, because other programs may use it: to remove it,
run `tailscale funnel reset`, then uninstall Tailscale in Settings, Apps. On the
phone, Settings → Home computer → delete the code; captions go back to the
phone's own model.

## Running it on Linux

Linux, or Windows through WSL (Ubuntu). On Windows the normal NVIDIA driver
already gives WSL the graphics card; install nothing else from NVIDIA.

```
bash setup.sh
~/ozen-server/run.sh
```

`setup.sh` installs everything into `~/ozen-server`, makes a pairing code
once (kept in `~/ozen-server/pairing-code`, readable only by you) and prints
it. Running it again updates the server and keeps the code. `bash setup.sh
--cpu` sets up a copy without a graphics card, for trying it out only.

With a graphics card of 8 GB or more, add `--final-model
ivrit-ai/whisper-large-v3-ct2` to the start command (in `run.sh`, or `run.cmd`
on Windows): the fast model keeps writing the live words and the full one
writes each finished line. On a 2080 Ti that cut mistakes by about 15% with a
TV loud in the room or the speaker across it, for about 0.4 s more per
finished line.
If the full model fails on its own (the card runs short of memory for it),
the fast model writes the finished lines until it works again, and the log
says so once.

A line in which a voice detector hears almost no voice (under 5% of it, and
less than a fifth of a second in all) is skipped before the model sees it:
kitchen clatter and a TV room hum turned into about ten invented lines a
minute, and none with the check, with no change on real speech. On 225
recordings of household sounds and noise it skipped 210; without it, the
full model wrote "toda raba" (thank you) on 139 of them. The phone is also
told how much voice each line held, so it can keep a warning said four times
or "thank you, thank you" and still drop the same words written on silence.
`--speech-gate 0` turns both off.

The phone's names list goes to the model twice, as a prompt and as
hotwords, and each copy is limited to about 100 tokens (two dozen names or
so, from the top of the list): the names share the model's context with
the caption itself, and with 60 names 98 of 120 test sentences came back
cut short.

Finished lines are written with beam 5 (`--beam`), live words with beam 1: on
the 2080 Ti that cut conversation mistakes from 8.9% to 8.3% for about 0.15 s
more per finished line.

The models stay on the graphics card from the moment the server starts. On
a computer that also runs games or other models, `--unload-after 15` loads
them only when a phone connects and frees the card after 15 minutes with no
phone connected. The phone hears back at once, and the first words come a
few seconds late while the models load. Testing the connection from the
phone or sending it a report loads nothing. If the card is too full to load them even in
`int8_float16`, that phone uses its own model for the session, and the next
one tries again.

A phone set to another spoken language than Hebrew is captioned by the
general Whisper Turbo model (`--general-model`, `large-v3-turbo` by
default), since the Hebrew models are trained for Hebrew alone. It is
downloaded from Hugging Face the first time such a phone connects (about
1.6 GB), loads only while such a phone is connected, and leaves the card
after `--unload-after` minutes without one, or 10 when that isn't set.
`--general-model ""` turns it off, and every phone gets the Hebrew models.
Don't count on it for Amharic: in plain whisper.cpp this same model scored a 197%
word error rate on Amharic, which counts the wrong words it added as well as the
ones it got wrong (`docs/android-wer-fleurs-languages.md`), and nobody has
measured the home computer on Amharic. For Amharic captions use a cloud service
that takes Amharic (see `docs/cloud-services.md`).

Each connection is logged with what it was for (`check` when the phone only
tests that the server is there, `captions` when it streams, `report` when it
sends a diagnostics report to keep in `reports/`) and the app build
that made it, and ends with a summary: minutes of audio, lines written, and
how long a finished line took. Measurements on the same card make live lines
lag by many seconds, so run them only when the log shows no captions session.

The first start downloads the model (about 1.6 GB, 3 GB more for the full one). After that
it starts from the copy on disk without going online: with the internet down and the home
network up, asking Hugging Face first kept it from starting for 4.5 minutes, now 2.5 seconds.
A newer version of a model is not fetched by itself; deleting its `models--...` folder
(under `C:\ozen\hf\hub` on Windows, `~/.cache/huggingface/hub` on Linux) gets the newest at
the next start.
The pairing code goes into the phone: Settings, Transcription engine, Home computer.

### Starting with the computer

The Windows setup registers a task that starts the server with Windows.
On Linux, a systemd user service does the same. Save this as
`~/.config/systemd/user/ozen-server.service` (leave out `--final-model` on
a card under 8 GB):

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

The last line starts it at boot, before anyone signs in. Its log:
`journalctl --user -u ozen-server`.

### Removing it on Linux

```
bash setup.sh --uninstall
```

It lists what it will remove and asks first (add `--yes` to skip the question):
the systemd user service (stopped, disabled, its file deleted) and the install
folder (`~/ozen-server`, or the one in `OZEN_HOME`). It refuses a folder that
is not an Ozen install, such as your home folder, and touches nothing else.
Running it again is safe.

The speech models in the Hugging Face cache (`~/.cache/huggingface/hub`) are
kept, because other programs may use them; the message says how many GB they
take. Add `--remove-models` to delete the ones Ozen downloaded; the uninstall reads the cache setting (`HF_HOME`,
`HF_HUB_CACHE`) from `run.sh`, and if you changed it since setup, give the same setting again. A cache inside the
install folder is kept too (only the rest of the folder is removed) unless you add `--remove-models`. The start-at-boot
setting (`sudo loginctl disable-linger "$USER"`) and any firewall rule you
added yourself are also left alone.

## The log file

When the server is started by `run.cmd` (Windows) or by `setup.sh` without
`--service` (Linux), it writes `server.log` itself, with `--log-file`. At 5 MB
the file rolls over: `server.log` becomes `server.log.1`, that becomes
`server.log.2`, and the oldest is deleted, so at most about 15 MB are used,
on every platform and whenever the server runs. Lines hold times, addresses,
counts and errors, never caption text or audio. A second file, `server.err`,
catches only what the program prints outside the log (a crash message). At
5 MB it is kept as `server.err.1` and started again: on Windows each time the
server starts, on Linux each time `run.sh` restarts it. When the graphics card
keeps failing, or the server crashes, `run.sh` waits longer between restarts,
from 5 seconds up to 5 minutes. If the copy to `server.err.1` fails (a full
disk), `server.err` is left as it is. On Linux the log files are readable by
your account only; on Windows they keep the install folder's permissions.
The systemd service does not use `--log-file`: its log stays in the journal
(`journalctl --user -u ozen-server`), so no line is written twice.

## When something goes wrong

The pairing page (`pairing.html`, the one with the QR code) shows the newest
problem in red under its title, in one plain sentence, because the installers
run the server hidden and nobody sees `server.log`. The same sentence is kept in
`last-problem.txt` next to it. It goes away by itself when the problem is gone:
the speech models load, the port opens, or a phone with the right code connects.
Run `python pairing.py` again if the page looks out of date.

- **"wrong pairing code from ..." in the log:** a phone sent a code that is not
  the one in `pairing-code` (an old QR code, or somebody else's phone). The log
  gives the phone's address, never either code. Scan the code on the pairing page
  again on that phone.
- **"Another program is already using port 8765":** something else on this
  computer holds the port (or the one you gave with `--port`, or a second copy
  of Ozen). Close it and start Ozen again. Ozen stops with exit code 5 and waits
  a minute before the launcher starts it again; `run.sh` waits longer each time,
  up to 5 minutes, and the Windows launcher waits a minute plus its 5 seconds.
- **The server stopped and phones use their own model:** started from a terminal
  or by `setup.sh` without `--service`, `run.sh` starts the server again after
  every exit except these: 0 (stopped on purpose), 2 (a usage error, or a
  `pairing-code` that is missing or holds no code the server accepts), 126 and
  127 (the program could not be started), and 129, 130 and 143 (stopped by a
  hang-up, Ctrl+C or a stop request). A crash, such as 1, 134, 137 (out of
  memory) or 139, is written as "stopped unexpectedly (exit status N)" and the
  server starts again after the growing wait. Where that line goes depends on
  how `run.sh` was started: into `server.err` after `setup.sh` without
  `--service`, into the journal (`journalctl --user -u ozen-server`) under the
  systemd service, and onto the terminal when you run `run.sh` yourself. Under
  the systemd service (`Restart=always`, `RestartSec=5`), systemd starts
  `run.sh` again after any exit of it, even 0, 2, 126 or 127, so the list above
  applies only to terminal and `setsid` launches. `run.cmd` on Windows starts
  the server again after every exit, a clean stop included, because closing its
  window is how you stop it there.
- **"The speech models could not be loaded":** the graphics card is out of
  memory or its driver is too old; see the log for the exact error.

## Pairing the phone

Both setup scripts end by making `pairing.html` next to the server: a QR code
with the address and code in it. Open the iPhone's Camera, point it at the
code, tap the Ozen link, and confirm. On Android, scan it with the camera or
a QR scanner and tap the Ozen link; or open Settings → Home computer and
type the address and the code in by hand, then tap Save code. To make it again, or for a different
address: `python pairing.py --address wss://<computer>.<tailnet>.ts.net`.

## Reaching it from the phone

- **Same Wi-Fi:** the computer's address, for example `192.168.1.20`. The
  Windows setup lets the phone through the firewall (two rules, `Ozen server` for port 8765 and `Ozen server (encrypted)` for port 8766); on Linux with a
  firewall on (ufw is, on some distributions), let it in from the home
  network: `sudo ufw allow from 192.168.1.0/24 to any port 8765 proto tcp`
  (your network's own range in place of `192.168.1.0/24`). Tailscale
  Funnel needs no rule: it reaches the server from the computer itself.
- **Encrypted at home:** the pairing code for a home address also carries
  the fingerprint of a certificate this computer makes for itself (kept in
  `lan-cert.pem` and `lan-key.pem` next to the pairing code; never delete
  them, or every phone has to be paired again; if one of them is damaged, for
  example by a power cut just after they were made, Ozen makes a new pair, says
  so in its log, and the phones ask for the QR code again). The phone then connects to
  port 8766 over TLS and accepts only that certificate, so the sound, the
  code and the names list can't be read on the Wi-Fi. On Linux with a
  firewall, let port 8766 in the same way as 8765 (`--tls-port 0` turns the
  encrypted port off). If the encrypted port can't open, the program logs
  an error and the pairing page says why (another program is using port
  8766: close it and start Ozen again; the `cryptography` library is
  missing: run `setup.sh` again); phones paired to it can't connect until
  then, and `python pairing.py` makes the page again. Phones paired before this keep working on the plain
  port until they scan the code again.
- **From anywhere, no app on the phone:** Tailscale Funnel gives the
  server a public `wss://` address with a real certificate:
  `tailscale funnel --bg 8765` (on Windows, in the Windows command prompt;
  WSL's port shows up on Windows' own localhost), then enter
  `wss://<computer>.<tailnet>.ts.net` in the phone. The
  `https://<computer>.<tailnet>.ts.net` that the funnel command prints works
  too; the app turns it into `wss://`. Or run `python pairing.py` again:
  while a Funnel reaches port 8765 at its root (or a server started with
  `--port`, given to `pairing.py` the same way) the QR code carries that
  address, and otherwise the home Wi-Fi one. Only someone with the pairing code
  gets captions. Away from Wi-Fi the phone uses about 120 MB of mobile data
  an hour.

## Security notes

What this computer exposes, and why:

- **Two ports, on every network address of the computer** (`--host` defaults to
  `0.0.0.0`): 8765, plain `ws://`, and 8766, `wss://` with the computer's own
  certificate, which the phone pins. Nothing else listens: no web page, no
  admin port, no file access. The Windows firewall rules are for private
  networks only, and Linux setup adds no rule.
- **The plain port is open on the home network too.** A phone that was paired
  by typing the address in, or before the encrypted port existed, sends the
  code and the sound over it unencrypted; the QR code always prefers 8766 for a
  home address. Someone on the same Wi-Fi who can see the traffic could read
  that. To close both ports to the home network, first move every phone to the
  Funnel address: turn Funnel on, make a new QR code with `pairing.py` and scan
  it again on every phone, because a phone paired with a home-network code
  keeps that address. Only then run the server with `--host 127.0.0.1`, which
  Tailscale Funnel still reaches from this computer itself.
- **Tailscale Funnel**, when the setup turns it on, makes port 8765 reachable
  from the internet with a real certificate (`wss://`, the Funnel ends the
  encryption). Only that one port is exposed, and only with the pairing code.
- **Before the code is proven nothing happens**: no model is loaded, nothing is
  transcribed, and a connection that says nothing is dropped after 10 s. At most
  1024 connections wait for a hello at once; a message is at most 4 MB.
- **The pairing code** is 96 random bits (`secrets.token_urlsafe(12)`), kept in
  `pairing-code` readable by this account only, and compared in constant time.
  It does not expire: change it by deleting `pairing-code`, running the setup
  again, and scanning the new QR code on every phone. What stops guessing is
  the code's length. Wrong codes are answered one a second in total, and while
  32 are waiting, further wrong ones are dropped with no reply and no log line.
  The right code is checked at once and never refused or slowed because of
  other people's guesses.
- **At most 16 sessions** run at once; a 17th paired phone is told "busy" and
  captions by itself. Audio waiting for the graphics card is capped at two
  minutes (the oldest is dropped), and a phone that stops sending still has to
  answer the server's ping every 20 s or is disconnected.
- **What is written down:** the log (`server.log`, or `journalctl --user -u
  ozen-server`) holds the time, the phone's address, the app name (80
  characters at most), counts and errors, never caption text, sound or the
  pairing code. The setup log leaves the code out too. Only when a person
  sends a diagnostics report from the phone does the server save it, as
  `reports/<time>.txt` (this account only, newest 50 kept, cut at 1,000,000
  characters each, so a UTF-8 file can be larger than 1 MB); it can hold lines of conversation, so delete that folder when it is no longer
  needed. `pairing.html` holds the code: keep it private.
- **The log's size:** the Windows start script moves `server.log` aside once it
  is over 5 MB, but only when the server starts. A server that runs for months
  can grow it past that; delete it now and then, or restart the server.

## Checking it

```
cd ~/ozen-server && venv/bin/python try_server.py ws://localhost:8765 "$(cat pairing-code)" some-hebrew-16k.wav
```

plays the recording to the server in real time, the way the phone sends
it, and prints each finished line and how long after it was said it
arrived. Give it a text file with what is said in the recording as a
fourth argument and it also prints the share of words it got wrong
(punctuation doesn't count).

Whether the server stays steady over hours (memory, threads, open files,
delay) is checked by `scripts/server-soak.py`; see
[docs/home-computer-soak.md](../docs/home-computer-soak.md).
