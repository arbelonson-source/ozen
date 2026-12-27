# Killing the home computer mid-sentence

[HomeServerKillTest](../../android/core/src/test/kotlin/com/arbelonson/ozen/core/HomeServerKillTest.kt)
starts the [server from this checkout](../../server/ozen_server.py) on
`127.0.0.1` with a temporary port and pairing code. It kills that process
mid-sentence, waits for the Android caption pipeline to switch to the phone,
then starts the server again and waits for captions to switch back.

The test uses the Android core’s real WebSocket connection.
[tone_server.py](tone_server.py) and the simulated phone model read numbered
tones in place of words. You can check for missing, repeated or reordered
words without a phone, emulator, graphics card or speech model.

## Run the test

Use a development checkout separate from a running server. The server can
update its status files and pairing page under `server/`. Use the
[Android build setup](../../README.md#android-app) with JDK 21 and a system
with a `kill` executable on the path. The test launches `python3` by default.
Set `OZEN_PYTHON` to another Python executable if needed. That interpreter
needs NumPy and websockets in the ranges listed in
[server/requirements.txt](../../server/requirements.txt).

From the repository root, run the [Gradle task](../../android/core/build.gradle.kts).

```bash
cd android
./gradlew :core:homeServerKillTest
```

To simulate a frozen server and resume the same process, run this from
`android/`.

```bash
./gradlew :core:homeServerKillTest -Pozen.kill.failure=STOP -Pozen.kill.lineGap=1
```

| Option | Effect |
| --- | --- |
| `-Pozen.kill.failure=STOP` | Sends STOP and later CONT. The default sends KILL and starts a fresh process. |
| `-Pozen.kill.lineGap=1` | Sets the silence between sentences to one second. The default is three. |
| `-Pozen.kill.down=90` | Waits 90 seconds after the phone produces captions before restoring the server. The default is eight. |
| `-Pozen.kill.recheck=10` | Sets the regular retry interval to ten seconds. The default is 60. Checks normally start five seconds apart during the first minute and while confirming recovery. |

The test runs in real time and prints both handover times. The phone’s
stand-in takes two seconds to load. The number of words depends on how
long recovery takes. The test fails if a handover times out or the final
sequence differs from the tones sent.

The regular test suites use a simulated server instead. See
[HomeServerKilledTest](../../android/core/src/test/kotlin/com/arbelonson/ozen/core/HomeServerKilledTest.kt)
on Android and [HomeServerKilledTests](../../Tests/OzenKitTests/HomeServerKilledTests.swift)
on iPhone.
