# Killing the home computer mid-sentence

A trial of both handovers with a real server process: the server in `server/`
from this checkout is killed while a sentence is being said, and started again
as its system service would. The Android core's own engine, WebSocket code and
caption pipeline talk to it on a local port with a pairing code made for the
run. No graphics card or speech model is needed: each "word" is a tone whose
pitch is its number, and `tone_server.py` reads the pitches back, so a lost or
doubled word shows. The phone's own model is stood in for the same way.

It needs Java, the Android Gradle setup, and a `python3` with `numpy` and
`websockets` (`OZEN_PYTHON` names another one):

```
cd android && ./gradlew :core:homeServerKillTest
```

Options:

- `-Pozen.kill.lineGap=1` seconds of silence between sentences (default 3)
- `-Pozen.kill.failure=STOP` freeze the server instead of killing it
- `-Pozen.kill.recheck=10` seconds between the phone's looks for the computer
  (default: the app's own 60)
- `-Pozen.kill.down=90` seconds the server stays dead after the phone's model
  took over (default 8)

The tones cover 506 words, about five minutes of talk with 1 s between
sentences.

It prints how long each handover took and fails if any word is missing or shows
twice. It runs in real time, so it is not part of the CI tests; the same
handover is covered there by `HomeServerKilledTest` (Android) and
`HomeServerKilledTests` (iPhone) against a pretend server.
