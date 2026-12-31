# Answering a forwarded call at home

**In development. Do not depend on it for an emergency.** All tests use private networks and simulated phone companies. No commercial phone line or physical phone has been tried.

## Setting up the home computer

1. Use an always-on Linux computer and an existing SIP line from a provider that permits your own device. Ask the questions below before paying or enabling forwarding.
2. Ask the person who manages the computer to install Asterisk using the notes below. On a dedicated computer, prevent the distribution's example phone system from listening by disabling its service with `sudo systemctl disable --now asterisk`. If this computer already handles calls, leave its service alone and use a different computer. Install behind the router, with no public ports forwarded.
3. Run Ozen as an ordinary user. The home setup needs the provider's server name, login and password. Keep the calls folder private (700) and the settings file private (600). The Linux package must include PJSIP, FastAGI, AudioSocket and the codecs listed below. Ozen starts a separate private Asterisk process. There is no need to edit the system dialplan.
4. Check that the line shows as signed in and that a paired phone rings on a direct test call. Only then forward calls from the usual number. Test with the computer off too. Arrange voicemail or another fallback. Never forward back to the first number, which could start a loop.

Follow the [family setup guide](call-setup.md) for the setup and status commands. Windows is not supported yet. Keep ordinary phone service for emergency calls. Text messages and SMS login codes do not follow a forwarded voice call. When the computer sleeps or loses internet, the provider decides whether the caller hears ringing, an error or voicemail. Forwarding fees may continue.

### Installation notes for the person managing Linux

Ozen never installs Asterisk or asks for an administrator password. Use a dedicated machine. Keep the default service off.

- Ubuntu 24.04 and Debian with a package available — `sudo apt install asterisk`. Check `apt-cache policy asterisk` first. [Debian 12 and 13](https://packages.debian.org/search?keywords=asterisk&searchon=names) do not ship the server in the standard stable repositories. If there is no candidate, use Ubuntu 24.04 instead of mixing releases.
- Fedora — `sudo dnf install asterisk asterisk-pjsip`. Check the [PJSIP package](https://packages.fedoraproject.org/pkgs/asterisk/asterisk-pjsip/).
- Arch — the [Arch guide](https://wiki.archlinux.org/title/Asterisk) lists Asterisk in the AUR. Review the community package and its build files first, then use `makepkg -si` in its build directory as an ordinary user.

## Questions for the phone company

1. Can we use our own SIP device behind a home router without opening ports? Will you return sound to the address and port it comes from?
2. What server names should we use? Which other addresses can send calls or sound?
3. How often must we sign in? Do you check the connection in between? What if an old sign-in is still listed?
4. How many wrong passwords cause a block, for how long and who can remove it?
5. When a mobile forwards a call, will we see the original caller's number? Ask the mobile company too.
6. Can the call ring for 45 seconds? Can we turn voicemail off? Will mobile voicemail answer first?
7. What happens if the computer is off? Can we avoid forwarding back to the mobile?
8. Is there a time limit for calls or a limit on silence?
9. Can you provide G.711 with 20 ms packets and encryption for both sign-in and sound?
10. Do you support G.722 (HD voice)? Will calls forwarded from a mobile phone also reach us in G.722?
11. Can you block all outgoing calls, including premium and international calls, and set a spending cap?
12. What does each incoming or forwarded minute cost? Can we try the service for a month?

## התקנה במחשב הביתי

זהו אב טיפוס שנבדק ברשת פרטית בלבד. אין להסתמך עליו במצב חירום. צריך מחשב לינוקס שנשאר דולק ומחובר לאינטרנט וקו טלפון קיים מסוג SIP. הודעות טקסט וקודי אימות לא עוברים בהפניית שיחות.

מתקינים את Asterisk ממאגר החבילות של מערכת ההפעלה. באובונטו 24.04 מריצים `sudo apt update` ואחר כך `sudo apt install asterisk`. במחשב ייעודי מכבים את שירות ברירת המחדל באמצעות `sudo systemctl disable --now asterisk`. אם המחשב כבר משמש לשיחות, לא מכבים את השירות ובוחרים מחשב אחר. אין לפתוח פורטים בנתב.

מפעילים את Ozen בחשבון רגיל, בלי הרשאות מנהל. בהגדרת הקו מזינים את שם השרת, שם המשתמש והסיסמה שקיבלתם מחברת הטלפון. רק לחשבון שמפעיל את Ozen צריכה להיות גישה לקובץ. בודקים שהקו מחובר וששיחה ישירה מצלצלת בטלפון המקושר. רק אז מפעילים הפניית שיחות ובודקים גם מה קורה כשהמחשב כבוי. אין להפנות בחזרה למספר המקורי, כדי שהשיחה לא תעבור שוב ושוב בין הקווים.

## מה לשאול את חברת הטלפון לפני שמשלמים

1. אפשר להשתמש בציוד SIP משלנו מאחורי נתב ביתי בלי לפתוח פורטים? האם הקול חוזר לאותה כתובת ולאותו פורט שמהם הוא נשלח?
2. מה שמות השרתים שצריך להגדיר? מאילו כתובות נוספות יכולות להגיע שיחות או קול?
3. באיזו תדירות צריך לחדש את החיבור? האם אתם בודקים אותו בין החידושים? מה קורה אם חיבור ישן עדיין רשום?
4. אחרי כמה ניסיונות עם סיסמה שגויה הקו נחסם, לכמה זמן ומי יכול לשחרר את החסימה?
5. בשיחה שמופנית מהנייד, האם נראה את המספר של מי שהתקשר במקור? כדאי לשאול גם את חברת הסלולר.
6. אפשר לתת לטלפון לצלצל במשך 45 שניות? אפשר לכבות את התא הקולי? האם התא הקולי בנייד יענה קודם?
7. מה קורה כשהמחשב כבוי? אפשר לוודא שהשיחה לא תופנה בחזרה לנייד?
8. האם שיחה מתנתקת אחרי זמן מסוים או אחרי פרק זמן של שקט?
9. האם יש תמיכה בקידוד G.711 במקטעים של 20 אלפיות השנייה ובהצפנה גם של ההתחברות וגם של הקול?
10. האם יש תמיכה ב־G.722 (קול באיכות HD)? האם גם שיחות שמופנות מטלפון נייד יגיעו אלינו ב־G.722?
11. אפשר לחסום את כל השיחות היוצאות, כולל שיחות לחו״ל ולמספרים בתעריף מיוחד, ולהגדיר תקרת הוצאה?
12. כמה עולה דקה של שיחה נכנסת או מופנית? אפשר לנסות את השירות לחודש?

## What crosses each connection

Asterisk is a separate [GPLv2 program](https://github.com/asterisk/asterisk/blob/20/LICENSE). Ozen starts the installed executable with a private configuration and talks to it over two loopback TCP sockets. No Asterisk code is linked into Ozen.

- The provider handles forwarding. [PJSIP registration](https://docs.asterisk.org/Configuration/Channel-Drivers/SIP/Configuring-res_pjsip/Configuring-Outbound-Registrations/) uses the provider name. With a standard port the URI omits the port so DNS can select the service. [IP identification](https://docs.asterisk.org/Asterisk_20_Documentation/API_Documentation/Module_Configuration/res_pjsip_endpoint_identifier_ip/) uses the provider name and SRV results. A separate incoming server outside those results will be rejected. The current setup also requires an IPv4 address for the name. Reconnect to pick up changed addresses.
- The generated dialplan passes a fresh 256-bit secret to [FastAGI](https://docs.asterisk.org/Asterisk_20_Documentation/API_Documentation/Dialplan_Applications/AGI/). The bridge checks it and registration before offering a line call. Asterisk supplies the caller ID from the trusted identity or From. Restricted presentation and privacy requests suppress the number. Diversion identifies a forwarded line and is never used as the caller. Caller ID is not proof of identity.
- The relay rings the paired phones. An early hang-up cancels ringing. Only a connected event triggers [Answer](https://docs.asterisk.org/Asterisk_20_Documentation/API_Documentation/Dialplan_Applications/Answer/) and [AudioSocket](https://docs.asterisk.org/Asterisk_20_Documentation/API_Documentation/Dialplan_Applications/AudioSocket/). A fresh single-use UUID associates the media socket with that call. A local hang-up sends the three-byte AudioSocket termination message before closing. A separate guard watches a pipe from Ozen. When the pipe closes, even after a crash, it requests hang-up of all channels in this private instance and stops it. A power cut or broken network can still leave the company waiting for its own timeout. The incoming context always finishes with Hangup. Before answer, busy, declined, no answer and unreachable produce SIP 486, 603, 480 and 503 respectively on Ubuntu's Asterisk 20.6. The provider chooses when voicemail answers.
- The [wire protocol](https://docs.asterisk.org/Configuration/Channel-Drivers/AudioSocket/) uses a type byte and a two-byte big-endian length. The application uses type 0x10, little-endian 8 kHz mono signed samples. The bridge uses the same 129-tap, 3.7 kHz low-pass filter in both directions, retaining the previous samples across packets. It converts to and from 16 kHz for the relay, ignores digit events, queues at most 200 ms of replies and sends silence when the microphone is quiet. Asterisk handles G.711, G.722, jitter, RTP and session refreshes. The [endpoint](https://docs.asterisk.org/Asterisk_20_Documentation/API_Documentation/Module_Configuration/res_pjsip/) answers with one voice codec, preferring G.722, then A-law, then µ-law. Asterisk can receive a different offered format without switching the send format. The 8 kHz application still limits wideband fidelity. No typed replies are spoken. The bridge saves no audio.
- The home service supplies the password. Runtime configuration and the control socket live in private directories. Files containing the login and call token have mode 600. A crash can leave those files behind. Processes running as the same account or administrator can read them. An exclusive lock protects an active instance. At startup the guard checks a saved process ID against the executable, user, private folder, arguments and Linux process start time. It uses a process file descriptor so a reused process ID cannot redirect a signal.
- Asterisk warnings and errors go to `~/.ozen-calls/asterisk.log` with one backup, up to 64 KiB each. Ozen filters out password and authorization lines and masks the configured password and call token. Keep these files private because diagnostics can contain phone numbers and server names. Sign-in detection depends on Asterisk 20.6's diagnostic messages. Only a fatal 401 or 403 following an authenticated registration counts. Two such refusals leave a time marker and pause sign-in for an hour. Other failures retry with increasing delays in the bridge and home service. A missed OPTIONS reply does not override registration. A live call defers restarts even if registration fails.
- The module list excludes Dial, call origination, transfers, the manager and HTTP access. The only SIP listener binds to the selected private interface. There are no router port mappings to configure. Qualify and keepalive run every 20 seconds. Symmetric RTP follows the media source. IP checks and a router cannot authenticate forged UDP packets. Use TLS 1.2 with server verification against the system certificate store. On Ubuntu 24.04, tracing bind calls also showed two wildcard UDP sockets opened by PJPROJECT's DNS resolver, one per address family. These are DNS client sockets inside Asterisk. They are separate from the SIP listener. Keep the host firewall enabled. On TLS the bridge offers SDES-SRTP and permits plain audio unless `srtp=True` makes encryption mandatory. Plain UDP is for isolated tests. Neither protects the ordinary telephone network end to end. Have the provider block outbound use even if someone obtains the login.

### Why the phone line still uses 8 kHz

G.722 can carry a wider range of speech than G.711. Ask about it even for forwarded calls. The company and every network on the way must preserve that sound. The phone and caption server exchange 16 kHz audio. Converting an 8 kHz call to 16 kHz cannot restore lost detail.

The [AudioSocket protocol](https://docs.asterisk.org/Configuration/Channel-Drivers/AudioSocket/) assigns type `0x12` to 16 kHz. Asterisk added these sample rates in [20.17](https://github.com/asterisk/asterisk/blob/20.17.0/ChangeLogs/ChangeLog-20.17.0.md), [21.12](https://github.com/asterisk/asterisk/blob/21.12.0/ChangeLogs/ChangeLog-21.12.0.md), [22.7](https://github.com/asterisk/asterisk/blob/22.7.0/ChangeLogs/ChangeLog-22.7.0.md) and [23.1](https://github.com/asterisk/asterisk/blob/23.1.0/ChangeLogs/ChangeLog-23.1.0.md). [Ubuntu 24.04](https://packages.ubuntu.com/noble/asterisk) ships 20.6. [Fedora 43 and 44](https://packages.fedoraproject.org/pkgs/asterisk/asterisk/) ship 18.26. Even on newer packages such as Fedora 45 or a recent Arch build, the [AudioSocket application](https://github.com/asterisk/asterisk/blob/24/apps/app_audiosocket.c) sets both directions to 8 kHz (`ast_format_slin`).

The separate [channel driver](https://github.com/asterisk/asterisk/blob/22/channels/chan_audiosocket.c) can request `c(slin16)` on newer builds. Connecting it to a fixed loopback address through Dial would require loading a dialing application that this incoming-only instance deliberately excludes. [EAGI](https://github.com/asterisk/asterisk/blob/22/res/res_agi.c) supplies only incoming audio on a local file descriptor and cannot run over FastAGI. [External media](https://docs.asterisk.org/Development/Reference-Information/Asterisk-Framework-and-API-Examples/External-Media-and-ARI/) would add a call control interface. None provides a simple two-way upgrade across these systems while keeping the current limits. Status shows the rate at the bridge, regardless of the codec offered by the company.

## Reproducing the checks

For the whole path, run `bash scripts/joined-call-proof.sh` on `builder-48gb` only. It needs Docker, the cached small speech model and a free private subnet at 172.29.95.0/24. The image build downloads Ubuntu packages and Python dependencies. The call itself stays inside the internal Docker network. A simulated company signs in the real line over TLS, and a local HTTP/2 service accepts the push. The scripted phone connects after the push. The proof adjusts the volume of two Hebrew clips, compares speech in both directions over G.711 µ-law and replays what the phone heard to the server for captions. It measures time to push, ringing and first sound above the silence threshold. It also checks hidden numbers, overlapping and consecutive calls, timeouts, cancellation, restarts and a 20-second loss of the company connection. The script removes its container, network and image on exit.


Run `python3 -m unittest test_phone_line` in `server` with Python 3.11 or newer. The tests use fake loopback connections. Run `bash scripts/phone-line-proof.sh` separately on a Linux Docker host with free private subnets 172.29.91.0/24 and 172.29.92.0/24. Allow about 50 minutes. For just the review checks and variation matrix run `bash scripts/phone-line-proof.sh regressions`. This includes a local certificate, an incorrect hostname, encrypted speech, simulated outages, a company ignoring the codec answer, a tone test and an abrupt Ozen exit. The speech checks measure signal similarity. They do not measure caption accuracy. The build downloads official images and Ubuntu packages. The test networks are internal, with no published ports. Only the simulated provider can originate calls. The proof uses an existing Hebrew sample, disposable credentials and a simulated phone. The review cases and corrected controls are printed separately. A passing lab call does not guarantee that a particular provider will work.
