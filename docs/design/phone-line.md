# Answering a forwarded phone call

**In development.** We tried it with a fake provider on the same computer. We have never tried it with a real provider. There is no switch in the app yet. Importing the module starts nothing.

## What the person would need

- An existing internet phone line with a number that can receive calls, a provider that allows a separate SIP device, and that device's login. Ozen does not supply a number.
- If the usual number is different, forwarding from that number to the internet line. Check the forwarding cost and the provider's fallback first. Keep a way to turn forwarding off.
- A home computer that stays awake and online, and a paired phone with calls enabled. Unless wake-up is set up and working, keep Ozen connected. The provider must be able to reach the addresses advertised by the computer. A link for web calls does not carry SIP or phone audio.

**No emergency calls.** The computer cannot dial any number. Keep the usual phone service for emergencies. Forwarding voice calls does not bring text messages or SMS login codes into Ozen. A caller's number may be hidden, changed during forwarding or forged. The prototype always shows “Phone caller”. Do not use it to verify identity.

If the computer sleeps, loses internet or shuts down, Ozen cannot answer. The provider might keep trying an old address until it expires. The caller may reach voicemail, hear ringing or get an error, depending on the provider. Forwarding can remain active even when Ozen is off. If the computer is online but no phone can answer, the relay reports unavailable.

## From ringing to hanging up

1. The computer sends REGISTER to one configured server. After a Digest challenge and a successful reply for its own contact, it renews at 80% of the granted time, up to a five-minute registration. An expired registration cannot receive new calls. See [RFC 3261 §§10.2–10.3](https://datatracker.ietf.org/doc/html/rfc3261#section-10.2).
2. An INVITE to that contact carries a description of the proposed sound stream. The computer picks one offered format it understands. This prototype accepts a single two-way IPv4 stream on the provider's own address, with 20 ms packets. It declines an incompatible offer. See [RFC 3264 §§5–6](https://datatracker.ietf.org/doc/html/rfc3264#section-6).
3. The computer acts like the caller on a link. It asks the relay to ring with the source set to line. No web link is needed. The same paired phones can ring and the first answer wins. Ringing gives the provider 180. Only the relay's connected message opens audio and sends 200 with the chosen format and port. A decline, busy line, cancellation or 45 seconds without an answer ends ringing without sending microphone audio.
4. The provider confirms with ACK. Audio passes both ways. A remote BYE ends the relay call. A phone hang-up stops audio immediately and sends BYE after ACK or the acknowledgment timeout. See [RFC 3261 §§9, 13 and 15](https://datatracker.ietf.org/doc/html/rfc3261#section-13). The adapter never sends INVITE. It cannot transfer, dial back, display text on a telephone or read typed replies aloud.
5. Ozen on the phone handles captions. The adapter records no sound and writes no call log. Short audio queues and a bounded cache for repeated requests live in memory. The phone's History settings and the provider's records are separate. Unlike the web page, an ordinary phone cannot show a notice about captions. Tell callers how the call works.

## Sound

[RFC 3551 §§4.5.14 and 6](https://datatracker.ietf.org/doc/html/rfc3551#section-4.5.14) assigns G.711 μ-law to payload 0 and A-law to 8, both mono at 8 kHz. Each 160-byte packet becomes 320 signed 16-bit little-endian samples at 16 kHz. A low-pass filter smooths upsampling and removes high frequencies before downsampling. It keeps its history between packets. Doubling the rate cannot restore frequencies lost on the phone line.

[RFC 3550 §5.1](https://datatracker.ietf.org/doc/html/rfc3550#section-5.1) defines the RTP sequence number, timestamp and source identifier. The 60 ms initial wait, 32-packet window and silence for missing packets between received frames are prototype choices. The clock advances by 160 ticks per 20 ms. The receiver accepts only the negotiated audio type. It ignores separate keypad events as defined in [RFC 4733 §2](https://datatracker.ietf.org/doc/html/rfc4733#section-2). Tones already mixed into speech remain audible.

## Login and risks

The setup command stores the login in the private line settings file. The adapter itself uses it in memory and never logs it. Python cannot guarantee erasure from memory. A released version should keep a separate incoming-only password in the operating system's credential store, never in a link, command line, pairing file or repository.

- **Toll fraud.** A stolen login could let someone use a different device to make paid calls. Disable outbound and premium calls at the provider. This adapter sends only registration, replies and hang-ups to the configured server. It ignores redirects and transfer requests.
- **Strangers calling the port.** The signaling socket is tied to one address and port. Calls require a live registration and matching destination. Audio goes only to that same IP and the negotiated port. Do not expose a general SIP listener or forward router ports to this prototype. Anyone who knows the telephone number can still call through the provider.
- **Forged or repeated packets.** The adapter checks registration transactions and call identifiers, recognizes recent retransmissions, and drops duplicate and late audio within its window. These checks cannot authenticate UDP senders. A forged packet could still interrupt a call or inject sound. Digest authenticates the login, not each message. It uses a fresh client nonce and qop auth with SHA-256 or legacy MD5. Prefer SHA-256. See [RFC 8760 §2](https://datatracker.ietf.org/doc/html/rfc8760#section-2) and [RFC 7616 §3.4](https://datatracker.ietf.org/doc/html/rfc7616#section-3.4).
- **Listening in.** Plain SIP over UDP exposes signaling. Optional TLS over TCP checks the server certificate and domain. It protects only that signaling connection. See [RFC 3261 §26.2.1](https://datatracker.ietf.org/doc/html/rfc3261#section-26.2.1) and [Python's TLS socket requirements](https://docs.python.org/3/library/ssl.html#ssl.SSLContext.wrap_socket). **Audio is always unencrypted RTP.** The standard library has no SRTP implementation. Before use on an untrusted network, add authenticated key exchange and a maintained SRTP library with integrity and replay protection as described in [RFC 3711 §3.3.2](https://datatracker.ietf.org/doc/html/rfc3711#section-3.3.2).

## Trying the prototype locally

From `server`, run `python3 -m unittest -v test_phone_line` with Python 3.11 or later, NumPy and the OpenSSL command for making a disposable test certificate. The fake provider binds only to loopback. The tests need no real number, account or payment.

The [family setup guide](call-setup.md) explains sign-in and status. With private settings in place, the home server starts this adapter with verified TLS and reconnects after a dropped connection. For a standalone test, use the following interface. On the relay's event loop, construct `PhoneLine((ip, port), user, domain, password, calls, tls=context)` with the existing Calls instance. Use `ssl.create_default_context()` for verified signaling. Omitting the context selects UDP for a controlled test network. Only `await line.start()` opens the connection. Shut it down with `await line.close()`. If TLS drops, start a new instance. There is no fallback to UDP.

The adapter calls `calls.offer("line", number=number)` for a numeric caller and uses the label “Phone caller” when the number is absent or withheld. On a link-only relay without that method, it uses the current link in memory and shares the link's quiet periods. Neither path sends a key to the provider. It requires one directly reachable SIP server, a single Digest challenge and contact, no intermediate route list, and symmetric RTP on the advertised port. There is no router traversal, renegotiation, RTCP reporting or complete SIP retry handling. Do not rely on it for real calls.
