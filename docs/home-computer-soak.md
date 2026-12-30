# Does the home computer stay steady over hours?

[`scripts/server-soak.py`](../scripts/server-soak.py) runs the server from
this checkout on free local ports with a pairing code of its own. It streams speech from two simulated
phones at once at the speed of a microphone. One sends frames the size an
iPhone sends over the plain port, the other frames the size Android sends over
the encrypted port, checking the certificate pin. Once a minute a third
connection makes the app's "is the computer there?" check and hangs up. It
never touches a server that is already running, or its pairing code.

Run it from the root of a source checkout on Linux. The server release zip
doesn't include the script. Use a Python environment with the
[server dependencies](../server/requirements.txt) installed. Put the 16 kHz
`.wav` clips directly in the input folder. The script mixes multiple channels
to mono and loops the clips.

```
python scripts/server-soak.py ~/clips --minutes 120
```

The default uses the Hebrew Turbo model on an NVIDIA GPU with CUDA. For a
CPU run, add `--device cpu --compute-type int8 --model tiny`. A larger model
can fall behind with two phones on a CPU. Allow internet access for the
first download if the model isn't cached. A verdict needs four intervals,
so allow 40 minutes at the default `--interval 10`.

Every ten minutes it prints the server's memory (RSS), threads, open files,
sockets, CPU, the number of finished lines, and how long after the words were
said they came back. The first ten minutes are warm-up. After them it fails if,
from the first third of the run to the last:

- memory grew by more than 40 MB or 5%, whichever is more,
- threads, open files or sockets climbed by more than 2,
- either delay grew by more than half a second,

or if captions stopped for a whole interval, a connection failed, or the
server's log reports a failure. The samples (every ten seconds) and the
server's log are kept in the folder it names at the end.

A gap of more than 60 seconds between samples invalidates the run. Keep the
computer awake and repeat the test. If a speech pass gets stuck, the server
can exit. The script reports the failure and does not restart the server.

## Two hours, 2026-12-11

On a 16-thread laptop without a graphics card, shared with other work, with
the `tiny` model in int8 and 36 Hebrew FLEURS clips. The model's size changes
how long a pass takes, not how the server handles audio, lines or
connections. Over 2,000 finished lines each time.

Before: every pass ran on Python's shared `asyncio.to_thread` pool, which
kept adding threads, and on Linux each thread kept memory of its own. Threads
went from 26 to 38 and memory from 283 to 472 MB, still climbing when the run
ended. The pool stops only at the processors plus 4 (at most 32). The delay,
open files and sockets stayed flat.

| minutes | RSS MB (median / max) | threads | open files | sockets | CPU % | lines | live words behind, s | finished line behind, s (median / 95%) |
|---|---|---|---|---|---|---|---|---|
| 0-10 | 283 / 335 | 26 | 13 | 6 | 623 | 162 | 0.92 | 1.98 / 4.49 |
| 10-20 | 297 / 349 | 27 | 13 | 6 | 630 | 169 | 0.88 | 1.85 / 2.72 |
| 20-30 | 309 / 369 | 27 | 13 | 6 | 628 | 171 | 0.83 | 1.85 / 3.29 |
| 30-40 | 337 / 389 | 28 | 13 | 6 | 569 | 170 | 0.90 | 2.36 / 5.98 |
| 40-50 | 395 / 448 | 33 | 13 | 6 | 531 | 171 | 0.90 | 2.35 / 5.98 |
| 50-60 | 398 / 449 | 33 | 13 | 6 | 635 | 170 | 0.83 | 1.82 / 2.95 |
| 60-70 | 399 / 451 | 33 | 13 | 6 | 620 | 171 | 0.91 | 1.98 / 2.99 |
| 70-80 | 399 / 451 | 33 | 13 | 6 | 599 | 164 | 0.95 | 2.03 / 3.29 |
| 80-90 | 402 / 453 | 33 | 13 | 6 | 685 | 171 | 0.78 | 1.76 / 2.60 |
| 90-100 | 430 / 481 | 35 | 13 | 6 | 533 | 165 | 0.92 | 2.21 / 5.22 |
| 100-110 | 458 / 510 | 35 | 13 | 6 | 492 | 170 | 1.00 | 2.81 / 5.93 |
| 110-120 | 472 / 515 | 38 | 13 | 6 | 631 | 173 | 0.88 | 1.94 / 3.50 |

After giving passes two threads of their own: passed.

| minutes | RSS MB (median / max) | threads | open files | sockets | CPU % | lines | live words behind, s | finished line behind, s (median / 95%) |
|---|---|---|---|---|---|---|---|---|
| 0-10 | 290 / 343 | 27 | 13 | 6 | 586 | 161 | 0.99 | 2.25 / 4.26 |
| 10-20 | 291 / 343 | 27 | 13 | 6 | 613 | 172 | 0.94 | 2.11 / 2.96 |
| 20-30 | 316 / 348 | 27 | 13 | 6 | 621 | 170 | 0.90 | 1.96 / 3.10 |
| 30-40 | 296 / 347 | 27 | 13 | 6 | 604 | 170 | 0.93 | 2.20 / 4.09 |
| 40-50 | 296 / 351 | 27 | 13 | 6 | 532 | 171 | 0.92 | 2.46 / 6.13 |
| 50-60 | 302 / 357 | 27 | 13 | 6 | 449 | 170 | 1.18 | 3.39 / 9.86 |
| 60-70 | 302 / 357 | 27 | 13 | 6 | 595 | 171 | 0.96 | 2.05 / 2.97 |
| 70-80 | 302 / 357 | 27 | 13 | 6 | 613 | 163 | 0.94 | 2.07 / 3.04 |
| 80-90 | 302 / 353 | 27 | 13 | 6 | 619 | 171 | 0.92 | 1.99 / 2.85 |
| 90-100 | 302 / 357 | 27 | 13 | 6 | 619 | 169 | 0.91 | 1.98 / 3.69 |
| 100-110 | 302 / 354 | 27 | 13 | 6 | 621 | 168 | 0.92 | 2.10 / 2.77 |
| 110-120 | 302 / 354 | 27 | 13 | 6 | 612 | 173 | 0.92 | 2.04 / 3.13 |
