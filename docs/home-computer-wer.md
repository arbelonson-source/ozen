# The home-computer server on the 36 FLEURS Hebrew clips

The same 36 one-sentence clips, 522 reference words, 519 in the fair count, that [the phones are measured on](android-wer-fleurs.md), fed through the home-computer server's own path (`server/ozen_server.py`), so the phone and the computer are judged by one number. Run on 2026-12-09.

The 9 December results below predate the fix for quiet sentence endings. The
[10 December follow-up](#how-much-audio-the-finished-line-pass-reads-q213-2026-12-10)
measured the same clips after the fix. Both runs used the CPU.

## What was run

- The server ran with `ozen_server.py --device cpu --compute-type int8 --final-model ivrit-ai/whisper-large-v3-ct2 --general-model ""` (the general model is for other languages and is not used for Hebrew). It used `ivrit-ai/whisper-large-v3-turbo-ct2` for live words (greedy) and `ivrit-ai/whisper-large-v3-ct2` for finished lines (beam 5, temperatures 0, 0.2, 0.4). Both came from the laptop's own cache (faster-whisper 1.2.1, CTranslate2 format). Windows setup selects this pair on cards with 8 GB or more. [Linux needs the `--final-model` option](../server/README.md#running-it-on-linux) for the second model.
- Each clip was sent to its WebSocket the way a phone does: hello with language `he`, then the audio as 16 kHz mono 16-bit chunks of 688 samples at real time, 1.5 s of silence, then `end`. So live passes, the pause that closes a line, the voice gate and the finished-line pass all ran. The text scored is what the phone would have on screen: for each line the server numbered, its last text that was not empty (a finished pass that comes back empty keeps the live words, as both phones do), in line order. Driver: `scripts/model-release/home-computer-wer.py`. The script does not apply the phone's result filter (`WhisperResultFilter`) to the server's segments, so a line the phone would reject is still counted here.
- Machine: builder-48gb, 16 cores, **no graphics card, CPU only** (int8, since float16 does not run on a processor). The owner's computer has a GPU and runs float16, so the seconds here are not comparable and only the words are. Int8 against float16 can move a few words; that is not measured here.
- Scored with `scripts/model-release/wer.py`. Raw output, server log and the scoring: `/srv/nas/Agents/night-shift/ozen/test-speech/app-wer/run15-home-computer/`.

## Result

| path | fair WER | literal WER | numbers-normalised |
|---|---|---|---|
| Home-computer server (ivrit.ai turbo live, ivrit.ai large-v3 finished lines, CPU int8) | 22.2% (115 of 519) | 24.7% (129 of 523) | 22.2% |
| Android, Ozen Hebrew model | 22.5% to 22.8% | 24.7% | |
| Android, ivrit.ai turbo model | 22.4% | 24.5% | |
| plain whisper.cpp (Ozen Hebrew weights, beam 5, whole clip) | 19.5% | 21.5% | |

The server is level with the phone: 22.2% against 22.4% to 22.8%, a difference of about 1 to 3 words in 519 (one run of each, so too small to rank them). It does not beat the phone on these clips, and both are about 3 points behind plain whisper.cpp with the whole clip in one pass.

## Where the words go

- Four clips are cut into more than one line: he-23, he-32 and he-34 at a comma (the same three the phone cuts), and he-12 into four lines. Every other clip is one line. No clip is empty.
- he-32 (9 wrong, plain whisper.cpp 3) and he-34 (5, plain 0): the second line starts without the first, and the last words of the sentence are not on screen. In he-32, "המערה אתם בבידוד מוחלט" is not there: a third line covers the audio up to 5.5 s of the 6.1 s clip, but its finished pass came back empty and it had no live text to keep. In he-34 the second line ends at "...של מ" at 4.5 s of a 5.9 s clip, the server sent nothing for the rest, and "גילת העצמאות" is not on screen. The phone cuts both clips at the same comma ([where the app's extra words go](android-wer-fleurs.md#where-the-apps-extra-words-go-q147-2026-12-09)). The server logged no "slower than real time" skip.
- The rest is what the model hears: he-00 (9 of 10), he-24 (11 of 12), he-22 (13 of 17, the second sentence is dropped) and he-03 (10 of 26) are the same clips the phones and plain whisper.cpp get wrong.
- Finished-line passes took 13 to 20 s each on this shared CPU; that says nothing about a GPU.

## Possible bug, not changed here

The tail of a sentence after a comma can be missing from the screen (both clips above): in he-32 the last piece comes back as an empty finished line, in he-34 no line is sent for it at all. This task changes no server behaviour; it needs its own test with a clip that has a comma pause followed by a soft-ending phrase. Not confirmed on a GPU machine.

## How much audio the finished-line pass reads (Q213, 2026-12-10)

On Android the finished line reads at least 15 s with some models ([why](android-wer-fleurs.md)), because whisper.cpp there is asked to encode only part of its 30 s window. **The server has no such rule and needs none.** It cuts the line's audio and hands it to faster-whisper, which (version 1.2.1, pinned in `server/requirements.txt`) pads the sound features of every pass to the full 30 s before the model's encoder reads them.

Measured on the 36 clips with the server as it is after [the quiet-endings fix](https://github.com/arbelonson-source/ozen/pull/980), same machine and models as above:

- All 36 live passes and 36 finished passes that reached a model gave its encoder 3000 frames (30 s), from audio as short as 0.5 s. The other passes were dropped by the voice gate and never reached a model.
- Nothing is left over from one line to the next: the 37 finished-line inputs, transcribed again in the opposite order, gave the same 37 texts as in the first order.

The one difference left from other Whisper runners is that faster-whisper pads with empty features, not with the features of silence. So each saved finished-line input was also transcribed with silence added to the sound itself. Live words were the same in every row.

| finished-line input | fair words wrong | literal words wrong | median finished-line pass |
|---|---|---|---|
| the server as it is, streamed at real time | 17.9% (93 of 519) | 20.5% (107 of 523) | |
| the same inputs transcribed again | 18.1% (94 of 519) | 20.7% (108 of 523) | 16.8 s |
| with silence added up to 15 s | 18.9% (98 of 519) | 21.4% (112 of 523) | 16.6 s |
| with silence added up to 30 s | 18.7% (97 of 519) | 21.2% (111 of 523) | 17.0 s |

Neither does better, so the server was not changed. The one word between the first two rows is a clip (he-08) whose opening noise the model writes differently from run to run. The times are for a processor, int8; nothing here was run on a graphics card, and only Hebrew was measured. Inputs and raw output: `/srv/nas/Agents/night-shift/ozen/test-speech/app-wer/run20-home-window/`.
