# The home-computer server on the 36 FLEURS Hebrew clips

The same 36 one-sentence clips, 522 reference words, 519 in the fair count, that [the phones are measured on](android-wer-fleurs.md), fed through the home-computer server's own path (`server/ozen_server.py`), so the phone and the computer are judged by one number. Run on 2026-12-09.

## What was run

- The real server, started as it would be at home: `ozen_server.py --device cpu --compute-type int8 --final-model ivrit-ai/whisper-large-v3-ct2 --general-model ""` (the general model is for other languages and is not used for Hebrew). That is the setup's pair of models for a card of 8 GB or more: `ivrit-ai/whisper-large-v3-turbo-ct2` for live words (greedy) and `ivrit-ai/whisper-large-v3-ct2` for finished lines (beam 5, temperatures 0, 0.2, 0.4). Both are the files the server downloads by default (faster-whisper 1.2.1, CTranslate2 format), taken from the laptop's own cache.
- Each clip was sent to its WebSocket the way a phone does: hello with language `he`, then the audio as 16 kHz mono 16-bit chunks of 688 samples at real time, 1.5 s of silence, then `end`. So live passes, the pause that closes a line, the voice gate and the finished-line pass all ran. The text scored is every finished line the server sent, joined by a space. Driver: `scripts/model-release/home-computer-wer.py`. The phone's own filter of the server's segments (`WhisperResultFilter`) was not applied.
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
- he-32 (9 wrong, plain whisper.cpp 3), he-34 (5, plain 0): the second line starts without the first and the last words of the sentence are not in any line. In he-34 the second line ends at "...של מ" at 4.5 s of a 5.9 s clip; "גילת העצמאות" is in no line. The server cut the finished line near where its energy detector heard the last speech, plus a pad, and the audio after it was not read as a line of its own. This is the same cut the phone shows ([where the app's extra words go](android-wer-fleurs.md#where-the-apps-extra-words-go-q147-2026-12-09)); it is not a computer-speed effect, since the cut points follow the audio, and the server logged no "slower than real time" skip.
- The rest is what the model hears: he-00 (9 of 10), he-24 (11 of 12), he-22 (13 of 17, the second sentence is dropped) and he-03 (10 of 26) are the same clips the phones and plain whisper.cpp get wrong.
- Finished-line passes took 13 to 20 s each on this shared CPU; that says nothing about a GPU.

## Possible bug, not changed here

The tail of a sentence after a comma can be left out of every line (he-34's "מגילת העצמאות", he-32's "המערה אתם בבידוד מוחלט"). The last piece of audio after the final cut seems to produce no finished line, not even an empty one for he-34. This task changes no server behaviour; it needs its own test with a clip that has a comma pause followed by a soft-ending phrase. Not confirmed on a GPU machine.
