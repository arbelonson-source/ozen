# Home computer requirements

Only for the optional home computer; the phone works on its own. How it works and how to set it up: [Captions from a computer at home](home-computer.md).

| | Minimum | Recommended |
|---|---|---|
| Graphics card | NVIDIA GTX 16-series or RTX 20-series or newer, 6 GB (e.g. RTX 2060) | NVIDIA with 8 GB or more (e.g. RTX 3060 12 GB, 4060, 2080 Ti) |
| What runs | The fast Turbo model for everything | Turbo for live words plus the full large-v3 for finished sentences (more accurate, most of all from across the room) |
| Disk | 7 GB free | 12 GB free |
| System | Windows 10/11 or Linux, with the normal NVIDIA driver | same |
| Connection | The phone reaches it on the same Wi‑Fi, or from anywhere through the free Tailscale Funnel the setup offers | same |

Older NVIDIA cards (GTX 10-series and earlier) have enough memory but lack
the fast 16-bit arithmetic the server uses, and AMD, Intel and Apple
graphics aren't supported. Memory in use is about 6.5 GB with both
models: 1.6 GB for Turbo and 3.1 GB for large-v3 at 16 bits, the rest the
work space of five-way beam search over 30-second windows and NVIDIA's
libraries. The Windows setup checks the card and the free space before
it downloads anything, and adds the full model on a card with 8 GB or
more. On Linux `server/setup.sh` makes the same two checks (and
`--service` starts it at boot), but the full model is added by hand (see
[`server/README.md`](../server/README.md)).

Measured on rented cards (2026-09-27, the server's exact work on the same
100 Hebrew sentences: the full model with beam 5 for each finished
sentence, Turbo for live words; every card wrote the same text):

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/home-speed-dark.svg">
  <img alt="Home computer speed by graphics card, seconds per finished sentence and per live pass on the same 100 sentences: RTX 4090 0.33 and 0.12; RTX 3090 0.52 and 0.22; RTX 4060 Ti 0.69 and 0.27; RTX 3060 12 GB 0.77 and 0.34; RTX 2080 Ti (Linux) 0.79 and 0.27; RTX 3070 0.93 and 0.42; RTX 2080 Ti (Windows) 1.02 and 0.23." src="assets/home-speed-light.svg" width="100%">
</picture>

<details>
<summary>The same numbers as a table</summary>

| Card | Finished sentence | Live words |
|---|---|---|
| RTX 4090 | 0.33 s | 0.12 s |
| RTX 3090 | 0.52 s | 0.22 s |
| RTX 4060 Ti | 0.69 s | 0.27 s |
| RTX 3060 12 GB | 0.77 s | 0.34 s |
| RTX 2080 Ti (Linux) | 0.79 s | 0.27 s |
| RTX 3070 | 0.93 s | 0.42 s |
| RTX 2080 Ti (Windows) | 1.02 s | 0.23 s |

</details>

The two 2080 Ti rows are different computers, so the gap between them is a
hint that Windows adds overhead to beam search, not a clean measurement.

A faster card shortens only the final pass: words already appear about
0.2 s after they're said, and a sentence counts as finished after a 0.7 s
pause whatever the card. Beam search wider than 5 measured no more
accurate (beam 20: same 8.3% word error, 1.5 s per sentence instead of
0.9 s); Settings → Home computer → "Speed or accuracy" trades a little
accuracy for about 0.15 s at beam 1.
