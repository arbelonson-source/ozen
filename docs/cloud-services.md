# Cloud captions: which service?

Ozen starts with captions on the device. Cloud captions are optional. If
your phone or tablet struggles to keep up, you can choose an online
service in **Settings** and use [your own API key](#getting-a-key).
The service receives microphone audio and can receive names and important
words. [Check what is sent](#what-happens-to-the-audio) before you start.

Ozen connects directly to the service you choose. Nothing goes through an
Ozen server. If you choose OpenRouter, it forwards the audio to Google
Gemini. The service's charges and privacy terms apply.

## Which one should I use?

First check whether the service covers your [spoken language](#languages).
Then decide how soon you need to see the words.

- **Soniox, Speechmatics and AssemblyAI** show words while the person is
  talking. They keep a connection open, even during pauses.
- **Deepgram, OpenAI, ElevenLabs, Google Gemini and OpenRouter** show a
  line in steps. They can receive parts of a sentence several times, which
  can increase the cost and mobile data use.
- **Groq** gets each sentence once. You wait for the sentence to end before
  you see any words.

On a new installation, **Soniox** is the first choice in the cloud settings.
Cloud captions stay off until you choose them. Older settings saved before
Ozen offered a choice of services keep **OpenRouter**.

If you already have a key, try a short conversation in the room where you
will use Ozen. Background noise and two people talking at once can change
the results. Check the provider's billing page before a long conversation.
The [comparison below](#how-they-compare) records past prices and trials.
If the conversation needs to stay on the device, use the phone's own
Whisper model.

For a more detailed comparison, the
[cloud trial script](../scripts/cloud-trial/try_cloud_services.py) sends a
recording to each supported service with a key set in your environment.
It skips OpenRouter. Add `--only soniox` after the recording's filename,
for example, to limit where it goes. These requests may cost money. The script
prints each transcript and elapsed time. If you supply a reference
transcript, it also reports word errors. The top of the script lists the
key names and shows how to prepare a 16 kHz, mono, 16-bit WAV file.

## How they compare

**Historical prices and trial offers from October 2026.** Check current
rates, minimum charges, credit limits and account requirements with the
provider. The price per hour of audio can differ from the cost of an hour
of captions. Live connections can include quiet time, and repeated
requests can include the same audio more than once.

The Hebrew figures are word error rates from the June 2026 results on
[ivrit.ai's Hebrew transcription leaderboard](https://huggingface.co/spaces/ivrit-ai/hebrew-transcription-leaderboard).
Lower is better. The figures combine the word-level results for each set
of podcasts or WhatsApp voice notes. These recordings are cleaner than many
conversations. ivrit.ai runs the leaderboard and also made the May 2025
Turbo model on which Ozen's Hebrew model is based. The phone row uses that
base model. The Groq row uses Whisper large-v3, the model Groq runs.
The leaderboard did not test Groq's service directly.

| Service or model | Hebrew, podcasts | Hebrew, voice notes | List price per hour in October 2026 | Trial or free credit then |
|---|---|---|---|---|
| Soniox (stt-rt-v5) | 4.8% | 9.0% | $0.12 | not stated |
| Deepgram (Nova-3) | 6.7% | 12.1% | $0.26 | $200, no card |
| OpenRouter (Google Gemini) | not tested | not tested | see [OpenRouter](https://openrouter.ai) | no |
| OpenAI (gpt-4o-transcribe) | 7.3% | 12.6% | $0.36 | no |
| Groq (Whisper large-v3) | 9.8% | 13.3% | $0.11 | free tier |
| ElevenLabs (Scribe v2) | v2 untested, v1 20.0% | v2 untested, v1 26.4% | $0.22, $0.27 with names | free plan |
| Google Gemini (gemini-3.5-transcribe) | not tested | not tested | about $0.30 | free plan, no card |
| Speechmatics (Enhanced) | not tested | not tested | $0.80 | $100, no card |
| AssemblyAI (Universal-3.6 Pro) | not tested | not tested | $0.57 with speakers | $50, no card |
| On the phone (ivrit.ai Turbo) | 5.3% | 7.1% | free | — |

The October estimate for services that receive repeated requests was about
2.5 times the list price per hour of speech, or about 3 times for unbroken
talk. For example, 28 seconds of speech could go out as about 50 seconds of
live pieces and then another 28 seconds for the finished line. Groq's
ten-second minimum per request at the time made short sentences more
expensive too, even though Ozen sent each one once.

The [original design](design/2026-10-10-cloud-services.md) records how
the services were chosen and which alternatives were left out.

## How quickly the words appear

**Live connections.** Soniox, Speechmatics and AssemblyAI send words as
they hear them. The words may change as the sentence continues. Ozen asks
Speechmatics for a maximum delay of two seconds and a pause of 0.7 seconds
to end a sentence. Soniox and AssemblyAI decide where to end a sentence.

**In steps.** For Deepgram, OpenAI, ElevenLabs, Google Gemini and
OpenRouter, Ozen sends the speech so far about every two seconds. A slow
reply can make the next update take longer. After about six seconds of
unsettled speech, Ozen looks for a quiet spot in the last second and
starts the next piece there. Each live request carries at most eight
seconds. When the sentence ends, Ozen sends it as a whole for the final
wording. Times published for a provider's separate streaming service
do not describe these requests.

**At the end.** Groq receives only the finished sentence. For Groq and
the five services that receive speech in steps, Ozen ends a sentence after
0.7 seconds of quiet. After 28 seconds of continuous speech, it cuts at
the quietest point in the last two seconds.

The following measurements used different methods. They give some context
for delays, but cannot predict what you will see on a mobile connection
or in Hebrew.

- [Artificial Analysis](https://artificialanalysis.ai/articles/new-streaming-speech-to-text-benchmark-aa-wer-streaming)
  tested English recordings in June 2026. It reported finished words from
  Soniox 0.06 seconds after speech ended and first words from AssemblyAI
  0.47 seconds after speech ended.
- [Speechmatics](https://docs.speechmatics.com/features/realtime-latency)
  described first guesses as typically arriving in under half a second.
- Ozen's September 2026 OpenRouter test took about 1.6 seconds per request
  with the fast model and 4 seconds with the more accurate model.

## Languages

Ozen captions the language the people around you speak, chosen from twelve
on the first launch or later in Settings, under **Spoken language** (sfat
ha-dibur). It is Hebrew unless you pick another. Every service is asked for
that language, and all nine write Hebrew.

Settings warns you if a service does not cover your language. These are
the choices Ozen accepts. Support alone does not guarantee accurate words.

- Soniox and Speechmatics write eleven, all but Amharic. Ozen asks
  Speechmatics for Mandarin when you select Chinese.
- AssemblyAI writes ten, all but Amharic and Ukrainian.
- Deepgram writes eleven, all but Amharic.
- OpenAI, Groq and ElevenLabs take all twelve.
- Google Gemini takes all twelve and uses regional language codes,
  including European Portuguese.
- OpenRouter takes all twelve.

For Amharic, choose a service that accepts it and check important details
with the speaker. Phone models often get Amharic wrong. If the cloud
service fails, Ozen won't switch to a phone model for Amharic.

## Getting a key

1. Get an API key from the service you want to use. The links below point
   to the same pages Ozen opens. Keep the key private. Anyone with the key
   may be able to use your account's credit.
2. In **Settings**, find **Transcription engine** (manoa timlul) and
   choose **Cloud transcription** (timlul ba-anan).
3. Under **Service**, select the provider that issued your key. If you
   haven't saved a key for it yet, Ozen also shows a link to its website.
4. Paste the whole key and tap **Save key**. If asked, review what Ozen
   will send and confirm only if you agree.
5. Check the message under the key. If the service rejected it, copy it
   again. If Ozen couldn't reach the service, it can save the key and
   check again when captions start. An accepted key may still have a
   spending limit or no remaining credit.

**In development.** Ozen ignores invisible formatting marks when you
paste a key. These can come along when you copy from right-to-left text.

Ozen saves a separate key for each service. Switching services keeps the
other keys. To remove one from this device, select its service and choose
**Delete key**. To revoke the key itself, use the provider's website.

### Soniox

Open the [Soniox console](https://console.soniox.com/signup), choose your
project and create a key under API Keys.

### Deepgram

Create an API key in the [Deepgram console](https://console.deepgram.com/signup).

### OpenAI

Sign in at [platform.openai.com](https://platform.openai.com), check
Billing and create a key on the [API keys page](https://platform.openai.com/api-keys).

### Groq

Sign in at [console.groq.com](https://console.groq.com) and open the
[API keys page](https://console.groq.com/keys).

### ElevenLabs

Sign in at [elevenlabs.io](https://elevenlabs.io) and look under Developers
for API keys. If you restrict the key, allow Speech to Text.

### Google Gemini

Sign in to [Google AI Studio](https://aistudio.google.com) and open the
[API keys page](https://aistudio.google.com/apikey). Check the project's
billing status and the [Gemini API terms](https://ai.google.dev/gemini-api/terms)
before sending a private conversation. On a free plan, Google may use
submitted content to improve products and human reviewers may read it.

### Speechmatics

Create an API key in the [Speechmatics portal](https://portal.speechmatics.com).

### AssemblyAI

Sign in to the [AssemblyAI dashboard](https://www.assemblyai.com/dashboard/signup)
and copy the API key.

### OpenRouter

Check your balance at [openrouter.ai](https://openrouter.ai) and create a
key on the [keys page](https://openrouter.ai/settings/keys). OpenRouter
is the only service with a **Model** choice in Ozen. It defaults to Gemini
Flash. Select Gemini Flash Lite for the faster option.

## What happens to the audio

Checking the key sends no audio. When you use cloud captions, the service
receives microphone audio. This can include background sounds, people
nearby and voices you hide from live captions in **Saved speakers**.
Ozen takes spelling hints from **Names and special words** first, then
adds enabled phrases from **Important words**. It removes duplicates
and keeps up to 200 hints of up to 40 characters each. The limits below
can reduce how many hints reach each service.

- **Soniox, Speechmatics and AssemblyAI** get up to 100 hints when the
  connection opens. Ozen checks the sound level and skips most of a long
  silence. Background noise can keep audio streaming. Even in a quiet
  room, [some microphone audio still goes out](privacy.md#with-a-cloud-service).
- **Deepgram** receives up to 100 terms, often fewer because of the
  combined length limit. Ozen asks Deepgram to exclude each request from
  model improvement using `mip_opt_out`.
- **OpenAI and Groq** receive the hints that fit a 224-byte prompt.
  Longer names and some writing systems leave room for fewer entries.
- **ElevenLabs** receives up to 100 terms. Ozen leaves out entries longer
  than five words and entries containing brackets, braces, angle brackets
  or a backslash.
- **Google Gemini** receives up to 100 terms. Check the
  [plan and privacy details](#google-gemini) above.
- **OpenRouter** receives the spelling list in the prompt and forwards
  the request to Google. Both services' terms apply.

Away from Wi-Fi, allow about 120 MB per hour of continuous streaming and
about 150 MB per hour of speech with Groq. Deepgram, OpenAI, ElevenLabs,
Google Gemini and OpenRouter can use several hundred MB per hour of speech,
up to around 500 MB in Ozen's estimates, because of repeated requests.
Actual use depends on pauses, retries and how much people speak.

Keys stay in the Apple Keychain on iPhone and iPad. Android encrypts them
using the Android Keystore and stores them outside backups. See
[Where your words go](privacy.md) for storage and deletion details.

## If the cloud stops working

Check the status button to see what is writing captions. If the key is
missing or refused, the credit runs out, or the service cannot caption
your language, fix the key or billing problem or choose another service.
A suitable Whisper model already on the device can take over meanwhile.

If the connection drops or the service stops answering, Ozen tries to
reconnect. An installed model can take over and replay the last few
seconds. If no model is available or it fails to load, a paired
[home computer](home-computer.md) that answers can receive the audio
instead. Without a working backup, captions may pause until the service
returns. If Ozen is in the background, you may need to open it again.
Check [Troubleshooting](troubleshooting.md#what-the-status-button-says)
for the exact messages and what to do.
