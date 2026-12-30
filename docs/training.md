# Training a model that hears across the room

Ozen released its first Hebrew model for noisy rooms on 9 October 2026.
Starting with [ivrit.ai’s Hebrew model](https://huggingface.co/ivrit-ai/whisper-large-v3-turbo),
Ozen retrained the part that listens to speech, leaving the part that
writes the words unchanged. [GarageFarm.NET](https://www.garagefarm.net)
provided the GPU credit for [training](../training/README.md).

The [listening test](../training/build_exam.py) used 400 KAN broadcast clips
and 300 FLEURS recordings of people reading in Hebrew. Before conversion
for phones, the model’s word error rate was **20.1%** with room echoes,
household noise or a TV voice in the background and **13.3%** on clean audio.

Separate tests on 36 Hebrew sentences checked whether finished captions
kept quiet words at the ends of sentences. See the [Android emulator
results from 10 December 2026](android-wer-fleurs.md#quiet-sentence-endings-2026-12-10)
and [iPhone simulator results from 11 December 2026](iphone-wer-fleurs.md#quiet-sentence-endings-2026-12-11).
These small tests can catch changes in the app. They cannot predict
accuracy in your room, and [the reference text can contain errors](hebrew-errors-2026-12.md).
