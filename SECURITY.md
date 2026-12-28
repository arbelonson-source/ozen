# Security

## Reporting a vulnerability

Please [report a vulnerability privately](https://github.com/arbelonson-source/ozen/security/advisories/new).
You can also open this repository's **Security** tab and choose
**Report a vulnerability**. Keep security reports out of public issues.

Say which part is affected (the iPhone and iPad app, the Android app, the
home computer server, or the website), how to reproduce it, and what someone
could do with it. Remove real cloud keys, pairing codes, QR codes and
private conversations from examples and screenshots.

## What matters most

- **Home computer access.** Tailscale Funnel can make the server reachable
  from the internet. The [server](server/ozen_server.py) checks the pairing
  code in constant time before it transcribes anything. Anyone with the
  code and access to the server can use it. Keep the pairing page and its QR
  code private.
- **Connection security.** A `wss://` link encrypts the connection. With
  Tailscale Funnel, that encryption ends at the Funnel. On home Wi-Fi, a
  plain `ws://` link can expose the pairing code, names and audio to someone
  who can read the traffic. See the [server security notes](server/README.md#security-notes)
  for pairing, open ports and changing a code.
- **Sound and words.** The phone's own speech model processes audio on the
  device. Audio can leave the device if you choose cloud captions, set up a
  home computer or allow Apple's speech engine to use Apple's servers.
  [Where your words go](docs/privacy.md)
  also covers saved conversations, backups and sharing diagnostics.
- **Cloud keys and pairing codes.** On iPhone and iPad these go in the
  device's Keychain. On Android the app encrypts them with keys held in
  Android Keystore and stores the encrypted files outside backups. The home
  computer setup saves its code in the `pairing-code` file.

## Supported versions

Fixes go into the next release of each app and into the home server on
`master`.
