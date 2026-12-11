package com.arbelonson.ozen

import android.os.SystemClock
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.arbelonson.ozen.core.PipelinePhase
import com.arbelonson.ozen.core.SettingsStore
import java.io.File
import java.util.Random
import kotlin.math.sqrt
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class QuietRoomMicrophoneDeviceTest {
    private val context = InstrumentationRegistry.getInstrumentation().targetContext

    private suspend fun listenPastTheClip(name: String, audio: ClipAudio, secondsPastClip: Long, body: suspend (CaptionSession) -> Unit) {
        val model = File(context.filesDir, CaptionSession.MODEL_FILE)
        assumeTrue("put the model at ${model.path}", model.exists())
        val work = File(context.cacheDir, name).apply { deleteRecursively(); mkdirs() }
        val session = withContext(Dispatchers.Main) {
            CaptionState.clear()
            CaptionSession(
                context,
                SettingsHolder(SettingsStore(File(work, "settings.json"))),
                HomeServerCodeStore(File(work, "code"), KeystoreCodeCipher()),
                CloudKeyStore(File(work, "cloud-keys"), KeystoreCodeCipher()),
                audio,
                historyFolder = File(work, "history"),
            )
        }
        try {
            withContext(Dispatchers.Main) { session.listen() }
            val fed = withTimeoutOrNull(240_000) {
                while (!audio.fedAll) delay(200)
                true
            }
            assertNotNull("the clip was never fed: ${CaptionState.screen.value.phase}", fed)
            val fedAt = SystemClock.elapsedRealtime()
            while (SystemClock.elapsedRealtime() - fedAt < secondsPastClip * 1_000) delay(200)
            body(session)
        } finally {
            withContext(Dispatchers.Main) {
                session.close()
                CaptionState.clear()
            }
            work.deleteRecursively()
        }
    }

    private fun speech() = DeviceClips.asset("speakerA_clip1.wav") + DeviceClips.asset("speakerA_clip2.wav")

    @Test
    fun theRoomNoiseIsSeededNeverZeroAndFarBelowSpeech() {
        val first = ClipAudio.roomNoise(Random(ClipAudio.ROOM_SEED))
        val again = ClipAudio.roomNoise(Random(ClipAudio.ROOM_SEED))
        assertTrue("the noise changed between runs", first.contentEquals(again))
        assertTrue("some of the noise was exact zeros", first.all { it != 0f })
        val level = sqrt(first.sumOf { (it * it).toDouble() } / first.size)
        assertTrue("the noise level was $level", level > 0.0005 && level < 0.001)
    }

    @Test
    fun aLineIsKeptWhenTheMicrophoneStaysOpenInAQuietRoomFarLongerThanTheDeadMicrophoneCheck(): Unit = runBlocking {
        listenPastTheClip("quiet-room-keeps-line", ClipAudio(speech()), secondsPastClip = 12) { session ->
            val stalls = withContext(Dispatchers.Main) { session.pipeline.stats.audioStalls }
            val lines = withContext(Dispatchers.Main) { session.pipeline.segments.map { it.text } }
            assertEquals("the microphone was taken for dead ${stalls} times in a quiet room", 0, stalls)
            assertFalse("the captions stopped: ${CaptionState.screen.value.phase}", CaptionState.screen.value.phase is PipelinePhase.Failed)
            assertTrue("no line kept: ${CaptionState.screen.value.phase}", lines.isNotEmpty())
        }
    }

    @Test
    fun aMicrophoneSendingOnlyExactZerosIsStillTakenForDeadAfterTheClip(): Unit = runBlocking {
        listenPastTheClip("dead-microphone-after-clip", ClipAudio(speech(), deadMicrophoneAfter = true), secondsPastClip = 14) { session ->
            val stalls = withContext(Dispatchers.Main) { session.pipeline.stats.audioStalls }
            assertTrue("a microphone of exact zeros was never taken for dead", stalls >= 1)
        }
    }
}
