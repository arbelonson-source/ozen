<a name="installing-ozen-on-an-iphone-from-a-linux-machine-no-mac-free-apple-id"></a>

# Installing Ozen on an iPhone or iPad from Linux

The easiest way to get Ozen is the free
[App Store download](https://apps.apple.com/app/id6821325968). It needs no
computer or weekly renewal. If you use the App Store copy, update it
there. The [reader switch](getting-started.md#when-someone-reads-the-captions-aloud)
is included in App Store version 0.4.1.

Use this guide to try a build published on GitHub. You can install it from
Linux without a Mac. On **iPadOS 26 or later** and **iOS 26 or later**, follow
the [Impactor steps](#altserver-signed-builds-do-not-open-on-ios-26-and-later--use-impactor).
With a free Apple ID, plan to [refresh the installation](#refreshing) every
seven days.

## What you need

- An iPad running iPadOS 17 or later, or an iPhone running iOS 17 or later.
- A Linux computer, a USB data cable, `usbmuxd` and `libimobiledevice`.
- The Linux AppImage from [Impactor](https://github.com/claration/Impactor)
  and an Apple ID. Impactor is a separate tool that signs the app for your
  device. Sign in only if you trust that tool.
- The unsigned `Ozen.ipa` file for the build you want.

## Getting the build

On Linux, open [build 130](https://github.com/arbelonson-source/ozen/releases/tag/v0.4.130)
or the [latest release](https://github.com/arbelonson-source/ozen/releases/latest).
Download **`Ozen.ipa`** under **Assets**. The same file works for iPad
and iPhone. Opening it on the device alone cannot install it. `Ozen.apk` is
for Android. The ZIP and Windows setup files are for the home server.

The [release workflow](../.github/workflows/release.yml) puts the build
number at the end of the tag. For `v0.4.130`, open Ozen and check
**Settings → About → Version** for `0.4.1 (130)`.
[Build 129](https://github.com/arbelonson-source/ozen/releases/tag/v0.4.129)
shows `0.4.0 (129)` and lacks the switch for
[people who read captions aloud](getting-started.md#when-someone-reads-the-captions-aloud).

## The command

If you prefer the GitHub CLI, run this in an empty folder to download just
the IPA for build 130. Skip this step if you already downloaded it in
the browser.

```sh
gh release download v0.4.130 --repo arbelonson-source/ozen --pattern Ozen.ipa
```

## AltServer-signed builds do not open on iOS 26 and later — use Impactor

**Use [Impactor](https://github.com/claration/Impactor) on iPadOS 26 and
later and on iOS 26 and later.** AltServer-Linux v0.0.5
can report success even when the device rejects its signature at launch.

1. On Linux, check the [requirements](#what-you-need) and download
   **`Ozen.ipa`** under **Assets** from the
   [release](https://github.com/arbelonson-source/ozen/releases) you want.
   If you already use the App Store copy, keep it installed. A
   sideloaded copy may open with its own empty history and settings.
2. Connect the iPad or iPhone by USB, unlock it and trust the computer if
   prompted. Keep it unlocked during installation. If Impactor cannot find
   it, check that `idevice_id -l` lists the device and `usbmuxd` is running.
3. Open Impactor’s Linux AppImage. Drag `Ozen.ipa` onto its window, select
   the device, follow the sign-in prompts and install. If you’re renewing a
   sideloaded copy, use the [same Apple ID](#refreshing).
4. If asked to trust the developer, go to **Settings → General → VPN & Device
   Management** on the device and select your own developer profile. If
   Developer Mode is required, go to **Settings → Privacy & Security →
   Developer Mode** and follow the restart and confirmation prompts.
5. Open Ozen. If you see the welcome screen,
   [finish setup](getting-started.md#the-first-launch). Once Ozen is
   listening, ask someone nearby to speak and check the captions.

## Refreshing

A free Apple ID usually gives you **seven days** before the sideloaded app
stops opening. Ozen can remind you, but it cannot renew the installation
itself. Paid developer profiles can last longer.

1. **Keep the existing app installed**, even if it has already expired.
   Connect the device to Linux and repeat the
   [Impactor steps](#altserver-signed-builds-do-not-open-on-ios-26-and-later--use-impactor)
   with the same IPA or a newer release.
2. Use the **same Apple ID and app identifier** as before. Changing
   accounts or identifiers can install a separate copy with its own
   settings and history.
3. Open Ozen again. If it can read the signing profile, **Settings → About
   → Install valid until** shows the new expiry date and time.

When Ozen knows the expiry date, it warns on the caption screen during
the last two days. If notifications are allowed and there’s still time,
it schedules a daytime reminder at least 24 hours before expiry. If the
date is missing, plan the weekly renewal yourself.

## History: the first report (2026-09-19)

On 2026-09-19 an iPhone 13 mini running iOS 26.5.2 with Developer Mode on
accepted an AltServer-Linux installation, but Ozen closed immediately or
appeared to do nothing. The device log showed that the developer profile
was accepted (`AMFI: profile validated the code signature`), then the
kernel refused the binary (`TXM [Error]: CodeSignature`). SpringBoard
reported `Bootstrapping failed ... Launch failed.` The app never started,
so there was no app crash report. The app and its build settings had not
changed between working and failing builds.

AltServer also printed `Error parsing entitlements` for the app and widget.
The later logs pointed to the signature itself. **On 2026-09-27 an iPad
(iPad15,7) running iPadOS 27.0 rejected the AltServer signature and opened
a copy signed with Impactor.** The failed launch showed these lines in
`idevicesyslog`.

```text
AMFI: '.../Ozen.app/Ozen' cmsBlobVerifyWithAgilityHash failed: component=0x53 error=0x23 unique=8
AMFI: '.../Ozen.app/Ozen': Unrecoverable CT signature issue, bailing out.
AMFI: code signature validation failed.
SpringBoard: Bootstrapping failed ... "Launch failed." NSPOSIXErrorDomain code 85 (Launchd job spawn failed)
```

POSIX 85 is `EBADEXEC`. To check for this particular failure, run
`idevicesyslog` locally while opening Ozen and look for `Ozen`, `AMFI`,
`amfid` and `TXM`. Device logs can contain private information. Avoid
posting the full log or device identifiers.

## The three gotchas

These were specific to the older installation on 2026-09-13 with an
iPhone 15 Pro Max on iOS 18.7.3, Arch Linux,
[AltServer-Linux](https://github.com/NyaMisty/AltServer-Linux) v0.0.5
and [Provision’s `anisette_server`](https://github.com/Dadoum/Provision).
The Impactor steps above don’t require that setup.

1. `anisette_server` reported `libplist is not available`. It expected
   `libplist.so.3` while that Arch installation had `libplist-2.0.so.4`.
2. Sign-in returned HTTP 503 with the Xcode client header. That installation
   relied on a local proxy that was never included in this repository.
3. `AltServer could not find the device` appeared after signing because
   the USB connection dropped during signing.

AltServer signed the bundled widget (`…Ozen.Captions`) as a second App ID.
The widget provides Lock Screen captions and the Control Center button.
At the time, a free account could register ten new App IDs per week.
