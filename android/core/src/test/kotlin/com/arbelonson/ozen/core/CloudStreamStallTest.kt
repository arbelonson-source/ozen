package com.arbelonson.ozen.core

import java.io.File
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.Duration.Companion.minutes
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest

class CloudStreamStallTest {
    private val frames: List<String> =
        File(System.getProperty("ozen.fixtures"), "cloud/soniox-two-speakers.jsonl").readText(Charsets.UTF_8)
            .split("\n").filter { it.isNotEmpty() }

    private fun TestScope.soniox(socket: StreamSocket) = SonioxEngine(
        connector = StreamDialer(socket),
        pingSeconds = 0.05,
        pongSeconds = 5.0,
        timeSource = testScheduler.timeSource,
        stallSeconds = 1.0,
        apiKey = { "sx-test" },
    )

    private fun speech(seconds: Double): List<FloatArray> =
        List((seconds * 10).toInt()) { FloatArray(1_600) { index -> if (index % 2 == 0) 0.2f else -0.2f } }

    private fun silence(seconds: Double): List<FloatArray> = List((seconds * 10).toInt()) { FloatArray(1_600) }

    @Test
    fun `speech going out with no reply for the stall time, while pings are still answered, ends the stream as a service that did not answer in time, the line on screen marked cut`() = runTest(timeout = 1.minutes) {
        val socket = StreamSocket(onConfig = listOf(frames[0]))
        val microphone = AudioFeed()
        microphone.add(speech(3.0))
        var heard: StreamHeard? = null
        val listening = launch { heard = listen(soniox(socket), microphone.flow) }
        listening.join()
        assertEquals(CloudSpeechError.TimedOut, heard?.error)
        assertEquals(listOf("מה", CaptionStabilizer.markingCutOff("מה")), heard?.tokens?.map { it.text })
        assertTrue(socket.isClosed)
        microphone.finish()
    }

    @Test
    fun `a quiet room with no reply keeps the connection open, and replies coming while someone talks keep it open too`() = runTest(timeout = 1.minutes) {
        val quietSocket = StreamSocket(afterEnd = listOf(frames.last()))
        val quiet = AudioFeed()
        quiet.add(silence(3.0))
        quiet.finish()
        assertNull(listen(soniox(quietSocket), quiet.flow).error)

        val socket = StreamSocket(afterEnd = listOf(frames.last()))
        val microphone = AudioFeed()
        var heard: StreamHeard? = null
        val listening = launch { heard = listen(soniox(socket), microphone.flow) }
        repeat(6) {
            microphone.add(speech(0.6))
            assertTrue(waitUntil { socket.sentChunks > 0 })
            socket.deliver(frames[0])
            delay(100.milliseconds)
        }
        microphone.finish()
        listening.join()
        assertNull(heard?.error)
    }
}
