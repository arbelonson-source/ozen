# Keeping the home computer up to date (spec, December 2026)

This is the original December 2026 proposal. The source now implements
**Option A**. The server reports its release, and both phone apps can ask
for a manual update. There is no weekly self-update. For current instructions,
see [Keeping it updated](../home-computer.md#keeping-it-updated).

The published **v0.4.129** server sends only the protocol version. Phone
builds from the newer source treat a missing release as out of date, so
reinstalling that same server will leave the notice in place.

## The problem

Windows setup (`Ozen-Home-Setup.cmd`) downloads `ozen-home-server.zip` from
`releases/latest` once, and `setup-windows.ps1` copies the Python files to
`C:\ozen`. Linux `setup.sh` copies them from a checkout to `~/ozen-server`.
After that nothing changes them. A fix shipped in a new phone app (for example
a protocol change or a server bug) never reaches a home computer unless
someone re-runs setup. Deaf users often have a helper do setup once, so the
home computer silently stays old for months.

## What exists today

- The server tells the phone only `{"type":"ready","model":"...","version":1}`
  (`server/ozen_server.py`, `PROTOCOL_VERSION`). `version` is the protocol
  number, not the release.
- iPhone reads `ready` in `Sources/OzenKit/HomeServer.swift` (keeps only
  `model`). Android does the same in
  `android/core/.../HomeServer.kt` (`Ready(text(root["model"]))`).
- `server/link_status.py` and `pairing.py` only handle the pairing page and the
  "encrypted link problem" note. Neither says what release is running.
- The zip is built by `.github/workflows/release.yml` (one `zip` line) and
  holds five Python files (`ozen_server.py`, `pairing.py`, `lan_tls.py`,
  `link_status.py`, `try_server.py`), `requirements.txt` and `setup-windows.ps1`.
  `setup.sh` is not in it.

## Option A: the phone says "run the setup again"

**Server.** Add `"server": "<release tag>"` to the `ready` answer (and show it
on the pairing page). `release.yml` stamps the tag into a small
`server/VERSION` file before zipping. A Linux install comes from a checkout, so
`setup.sh` writes `VERSION` itself from `git describe --tags --always` of that
checkout (and `dev` only when there is no git history); otherwise every Linux
install would report the same value and the phone could not tell an old one
from a current one. About 10 lines in `ozen_server.py`, plus the zip line.

**Phones.** Both apps read the new field (missing = very old server) and
compare it with the newest server version the app knows (a constant bumped when
the server changes in a way that matters, not on every release). If older, show
one calm line in the home-computer settings and on the Home screen banner
area: "Your home computer's Ozen is out of date. Run the setup again." with a
Help link to the same page the pairing page uses. It must be readable by
VoiceOver and TalkBack and not repeat itself on every reconnect. New strings
go into the existing language files (he, ar, ru, fr, es, pt and the rest).

**Setup scripts.** Both scripts must copy the stamp: `setup-windows.ps1` copies
only five named files into `C:\ozen`, so `VERSION` is added to that list, and
`setup.sh` copies it with the others. Re-running setup already keeps the
pairing code (`pairing-code` is reused).

**Linux needs one more step.** `setup.sh` copies the server files from the
folder it runs in and does not fetch anything, so running it again from an old
checkout installs the old server again. The notice on Linux must say to update
the checkout first (`git pull`, or download the new release), then run
`bash setup.sh`. `docs/home-computer.md` ("Keeping it updated") gets the same
step. On Windows the launcher downloads the newest zip each time, so "run the
setup again" is enough.

**Risks.** Low. Nothing is downloaded or replaced without a person. Cost: the
person must act, and a helper may not be around. A banner nobody can act on is
frustrating, so the text must say who to ask. Offline homes are unaffected.

**Effort.** Small to medium: about 1 day server and release.yml, 1 day per
phone including translations and accessibility checks.

**Tests.** Server: `ready` carries the version; dev and stamped builds.
Phones: parse with and without the field; shows only when older; not shown for
equal or newer; one announcement only; strings exist in every language. CI
check that `server/VERSION` is stamped in the release zip.

## Option B: weekly self-update on the home computer

**Server.** A new `updater.py` (or a mode of the server) runs weekly from a
second scheduled task (Windows) or timer (Linux). It asks GitHub for
`releases/latest`, downloads `ozen-home-server.zip`, checks its SHA-256 against
a hash it can trust, unpacks beside the old files, swaps them, restarts the
server and rolls back if the new one does not start. Linux needs `setup.sh`
added to the zip or a different install layout, because today Linux has no
zip install at all.

**Where the hash comes from (the weak point).** A hash published next to the
zip in the same release proves only that the download was not damaged. Anyone
who can replace the zip can replace the hash. Real protection needs either a
signature checked against a public key built into the first install (new key
management, a signing step in `release.yml`) or the `.cmd` pin from Q54 (queue item Q54: pin the SHA-256 of the Python installer, and have `release.yml` stamp the release tag and the zip's SHA-256 into `Ozen-Home-Setup.cmd` so it fetches that exact zip and refuses a mismatch; that
pins the first install only, not later updates). So B is safe only with
signing; the SHA-256 alone is not enough.

**Phones.** Optionally show "updated to X" in settings; needed only if the
protocol changes, so old phones and new servers (and the reverse) still talk.
That compatibility promise becomes permanent work.

**Setup scripts.** Both setup scripts register the update task, keep the
pairing code, store the public key and a rollback copy. Q54's pin work is
reused.

**Risks.** High. (1) Security: the server runs as Administrator at startup
(`-RunLevel Highest`) and listens on the home network. Code fetched
automatically from the network every week is a remote-code-execution path if
the release account, the signing key or TLS validation fails. (2) A bad
release breaks a working setup for a person who cannot fix it; rollback must
be proven on real Windows. (3) Offline or metered homes: must fail quietly,
retry later, never block captions, never update during a live session. (4) The
update must not lose the pairing code or the certificate.

**Effort.** Large: about 1 to 2 weeks (updater, signing in CI, Windows task
and Linux timer, rollback, docs, phone compatibility rules).

**Tests.** Hash mismatch refused; bad signature refused; truncated zip; GitHub
offline or rate-limited; server fails to start then rollback; update during an
active session is postponed; the pairing code and certificate survive;
Windows and Linux end to end on real machines (CI cannot cover Windows
install).

## Comparison

| | A: say "run setup again" | B: weekly self-update |
|---|---|---|
| Fixes the stale server | only if someone acts | yes, by itself |
| New attack surface | none | automatic code download, runs with high rights |
| Can break a working home | no | yes, needs rollback |
| Works offline homes | yes | quietly skips |
| Effort | small to medium | large |

## Recommendation

Do A now: it tells the user the truth with almost no risk, and it also gives us
the version number that any later self-update would need. Do not build B until
releases are signed and Q54 is done; revisit only if A shows (from support
messages) that people cannot re-run setup.

## Decision needed

The original choices were **A**, the version report and the "run setup again"
notice on server, iPhone and Android (three small PRs), **B**, weekly updates
(requiring a signing key decision first), or **defer**. The source now uses A.
