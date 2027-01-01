# Home computer requirements

Ozen works on the phone alone. For captions from a home computer, keep it
awake on the same network as the phone. For optional remote access,
[Tailscale Funnel](../server/README.md#reaching-it-from-the-phone) gives the
server a public internet address.

Use Windows 10/11 or Linux with the NVIDIA driver and a GTX 16-series,
RTX 20-series or newer card. GTX 10-series and earlier cards and AMD,
Intel and Apple graphics are unsupported.

| Hebrew captions | Graphics memory | Free disk space | Live words | Finished lines |
|---|---|---|---|---|
| Minimum | 6 GB | 9 GB Windows / 7 GB Linux | ivrit.ai Turbo | ivrit.ai Turbo |
| Recommended | 8 GB or more | 17 GB Windows / 12 GB Linux | ivrit.ai Turbo | ivrit.ai large-v3 |

The [Windows installer](https://github.com/arbelonson-source/ozen/releases/latest/download/Ozen-Home-Setup.cmd)
automatically installs both models on cards with at least 8 GB of graphics
memory. **That setup requires 17 GB free** on first install, including room for later model copies.

On [Linux](../server/README.md#running-it-on-linux), add the second model
manually. To try Ozen without a supported card, use `bash setup.sh --cpu`.
The [Linux installer](../server/setup.sh) checks hardware and disk space,
then starts the server. Add `--service` for automatic startup with systemd.

For speech in other languages, allow about 1.6 GB extra for a separate
model the server downloads on first use.

[Pair your phone](home-computer.md#connecting-the-phone), then open
**Settings → Home computer → Speed or accuracy** to adjust how many
possible wordings the computer considers per sentence. The default is 5.

The chart shows processing time for the same 100 Hebrew sentences on
27 September 2026, using both models at the default setting. The chart
excludes the wait for silence. Normally, a sentence counts as finished
after a 0.7 s pause whatever the card.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/home-speed-dark.svg">
  <img alt="Processing times for live words and finished sentences. The table below lists each result in seconds." src="assets/home-speed-light.svg" width="100%">
</picture>

<details>
<summary>The same numbers as a table</summary>

The two RTX 2080 Ti results came from different computers.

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
