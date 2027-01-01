# Captions after a call

## What the button did before the fix

A phone can deliver the same events for several different kinds of call. The tests feed those events to Ozen. They cannot tell which events a particular phone or calling app will deliver. “Interrupted” below means the status says a call or another app has paused captions.

| Situation | iPhone before | Android before |
|---|---|---|
| Answer from the banner, hang up without leaving Ozen | Interrupted. With a call-end callback, automatic retries start after two seconds. If activation fails, tapping can leave exactly the same message. | Interrupted. When Android reports that recording is audible, the status clears. While still marked silenced, Continue starts the service again and a listening session ignores the request. |
| Declined, missed, or answered elsewhere | With no interruption, listening continues. A late begin shortly after the call ended gets the normal retry. With neither end callback nor a change of screen, the status can stay interrupted. | With no silencing nothing changes. If silenced and the final callback is lost, an open recording can stay interrupted. |
| Starting the microphone | A call covers the progress message. Tapping can clear the interruption while setup still waits for activation. Setup itself has no deadline. | A call covers startup. A second start while starting is ignored. |
| Loading the speech engine | A tap can clear the interruption and reveal loading. It does not complete the load. | The service ignores a second start while preparing. When the load finishes the interruption can still hide listening. |
| Saying a phrase | The call stops speech. Captions held for speech wait for the end. A missing end can hold them there. | Speech is stopped and the resume waits for the silencing to lift. A missed callback can hold it there. |
| Sound alerts alone | On master a known call blocks retry and foreground recovery. A tap can leave the same message. The store version predates that guard. | The interrupted sound-alert status has no action. With capture stopped the mode check can wait forever. |
| Locked phone | A call-end callback can start retries even while away. If the attempts run out, opening the app tries again. | A running service can recover on an audible recording callback. A missed callback can leave the lock screen paused too. |
| Headset reconnects or changes format | The engine retries a changed input. A refusal can leave the interrupted message or a failed microphone. | A route change alone does not clear silencing. The same Continue action can be ignored. |
| Two calls, or begin twice | A second call cancels scheduled retries. An already running attempt can clear a newer interruption. Repeated begins reset bookkeeping. | Duplicate silencing is ignored. The final audible callback matters. A missing one can strand the session. |
| End before begin or no end | A recent call end is remembered for ten seconds. An audio end alone followed by a begin can leave a permanent interruption. | An audible report before silencing is ignored. No final report means the open recorder can stay interrupted. |
| End without permission to resume | With an active tap the audio manager still tries. A session released by Pause stays released. | No equivalent flag. The phone reports silencing and audio mode. |
| Stale call monitor or communication mode | Sound alerts can wait even after returning to the app. A regular caption tap tries activation even when the monitor says a call is active. | After the recorder stops, the mode check waits for normal mode. With the recorder open, a lost silencing callback can be enough on its own. |
| Audio services reset or recorder fails during a call | Reset retries session setup. A blocked activation can hold recovery indefinitely. | A recording error can be ignored while interrupted. A failed recorder cannot report becoming audible. |
| Service restart refused | No separate foreground service. | Refusal inside the service is reported. A refusal at the request to start it can escape that handler. |
| Paused by hand with music playing | A call ending normally leaves music alone. A tap routed to reclaim can clear only an invisible interruption and leave the screen paused. | No active recording normally means no interruption. A normal tap requests listening. |

## Check with two phones

1. Turn on History. Start captions, say a distinctive sentence, and check it appears. Call from the other phone. Answer from the banner. Tap the status twice during the call. Check both sides can still hear each other and the status explains what to do.
2. Hang up without switching apps. Within a few seconds say a different sentence. Check it appears without a tap. If it does not, tap once and check for immediate feedback and a result in a few seconds. Check both sentences on screen and in History.
3. Repeat with a declined call, a missed call, two calls close together, and one answered while the phone is locked. Repeat while starting captions and while the phone is speaking a typed reply. If available, disconnect a headset during the call.
4. Try sound alerts alone. End the call, then play a known test sound. Check alerts return without turning captions on. Pause captions by hand, play music and repeat the call. Check Ozen stays paused and leaves the music alone.
5. Open the problem report. Check the last interruption line has relative times and no caller, phone number or app name. Record the phone, system version, Ozen version and which step failed.

## Reproduction with the old code

The first run used the same extra view tests on both revisions. On the store tag the test checkout also exposed the private presentation getter and tap handler to the test target. The status comes from the real caption view. The microphone and recognizer are fakes.

| Revision | Result before the fix |
|---|---|
| Store tag v0.4.130, 8cca2d0e3 | 64 tests in 4 suites, 6 issues |
| Master, 4b65c9270 | 74 tests in 4 suites, the same 6 issues |
| Store tag with startup, blocked activation and overlapping calls | 75 tests in 5 suites, 13 issues |
| Master with startup, blocked activation, overlapping calls and report checks | 91 tests in 6 suites, 15 issues |
| Android status, screen state and report on 4b65c9270 | 129 tests, 2 failures |

Selected output from both iPhone runs for the four tap sequences (missing end, duplicate begin, active call and late begin), the call still in progress, and the missing end after four seconds

```
Expectation failed: screen.presentation.title != before
Expectation failed: phone.reclaims == 0
Expectation failed: !model.isInterruptedBySystem
```

The extended run held activation for six seconds. It also held a successful reply until the next call started.

```
Expectation failed: start.duration(to: .now) < .seconds(4)
Expectation failed: model.isInterruptedBySystem
```

The Android screen test tried the shared cases in order. It reached the paused sound-alert case and found no action.

```
PhasePresentationTest > interruptedScreenAlwaysHasAWayBack() FAILED
{"phase":"paused","speech":false,"sounds":true,"callStatus":true} ==> expected: not equal but was: <None>
```

## Which failures fit the report?

The phone and version are unknown. These are ranked by how closely they fit a tap with no visible answer. They are not measured frequencies.

**iPhone**

1. The microphone was still marked interrupted and activation failed. A missing end can keep that state on screen. This reproduced on the store tag and master.
2. An activation never returned, especially if the audio route was changing. The button had no deadline.
3. The call observer still showed a call, or a late answer from the previous call arrived during another interruption. The observer matters especially for sound alerts.

**Android**

1. The recording was still marked silenced. Continue reached a session that already counted as listening.
2. The recorder stopped but the phone stayed in communication mode. There was no recorder left to report an audible microphone.
3. Startup was already in progress, or Android refused to start the listening service. The latter can also produce a separate warning.

## Checks after the change

The checks used the working changes on 4b65c9270. The fresh simulator reported 137 tests across the suites below, including one existing hardware-only skip. The Android unit runs passed 237 tests. The shared cases in `Tests/Fixtures/logic/call-retry.json` check what the screen offers in each state. They do not simulate an incoming call.

- iPhone — `LiveCaptionViewModelStoppedCaptionsTests`, `LiveCaptionViewModelMissedInterruptionEndTests`, `SoundsOnlyPresentationTests`, `LiveCaptionViewModelSpeechTests`, `AVAudioInputManagerResetTests`, `DiagnosticsReportTests`, `PhasePresentationTests`.
- Android — `CaptionStateTest`, `CaptureLoopTest`, `DiagnosticsReportTest`, `PhasePresentationTest`, `RefusalCardTest`, `ServiceKeepAliveTest`, `SpokenRepliesTest`, `CaptionPipelineAudioStallTest`, `CaptionPipelineSoundsOnlyTest`.
