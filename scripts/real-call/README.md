# A real call, from start to finish

`run.sh` makes a real call to Ozen on one Mac and measures it. Nothing leaves the Mac, and nothing here runs by itself: every test in `App/OzenUITests/RealCallUITests.swift` is skipped unless `run.sh` starts it.

    scripts/real-call/run.sh                                            the whole story, about an hour
    scripts/real-call/run.sh test02_SomeoneCallsAndTheirWordsAppear     one part of it
    LONG=1 scripts/real-call/run.sh                                     with the 15-minute call

Parts:

- **The home computer**: the real `server/ozen_server.py` with the real Hebrew speech model.
- **The phone**: the real app in the simulator, driven by taps. It is paired through the link in the real pairing page.
- **The network** between the two, which the test can cut (`home.py`).
- **The relative**: a script that calls, talks in real Hebrew with known words, and behaves as `server/call-page.html` does (`home.py`).
- **The report**: times, words against the known text, and the person's own voice as the caller got it (`report.py`).

Stand-ins, so not tested here:

- The phone's microphone is a stream from `home.py` (`App/Ozen/Support/StreamedMicrophone.swift`, debug builds only), because many Macs have none. `AVAudioInputManager` and the audio session take no part.
- The phone's voice is silent where a test needs the phone to speak (`App/Ozen/Support/SilentVoice.swift`, debug builds only), so that nobody near the Mac hears it.
- The relative isn't a browser.
- Ear or loudspeaker. A simulator has only a loudspeaker.
- The iPhone's own call screen. A simulator turns it away, and the call rings on Ozen's card.

It needs Xcode, `xcodegen`, `jq` and Python 3.13. The first run downloads the speech model and its packages, about 1.8 GB.

| Setting | What it does |
| --- | --- |
| `DEVICE=mps` | runs the speech model on an Apple chip's graphics, several times faster than the default `cpu` |
| `CLIPS=folder` | other clips: 16 kHz mono WAV files and a `refs.jsonl`, as `scripts/model-release/fetch-test-speech.sh` makes |
| `KEEP_APP=1` | goes on with the phone an earlier run set up |
| `CLEAN=1` | deletes the model, the packages and the build at the end |
| `WORK=folder` | where everything goes, `~/Library/Caches/ozen-real-call` by default |
| `SIMULATOR=id` | another simulator than an iPhone on the newest iOS |
| `MINUTES=15` | how long the long call is |
| `SKIP_BUILD=1`, `DERIVED`, `PACKAGES`, `SETTINGS` | for a build made elsewhere: skip it, Xcode's folders, more options for `xcodebuild` |

Close other heavy programs before you trust the times: the report has the Mac's load beside each test.

It uses one simulator, without a window, and turns it off at the end unless it was on before. Leave it alone during a run. A click in its window counts as the person's finger, and closing Device Hub shuts the simulator down. When a test fails and nobody knows why, `recording.xcresult` in the run's folder has a film of the screen.
