package com.arbelonson.ozen.core

import java.net.URI
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.Duration.Companion.minutes
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest

class CloudStreamStallTest {
    private val started = """{"message":"RecognitionStarted"}"""
    private val words = """{"message":"AddPartialTranscript","results":[{"type":"word","alternatives":[{"content":"מה"}]}]}"""
    private val endsSpeechmatics: (String) -> Boolean = { it.contains("EndOfStream") }

    private fun TestScope.speechmatics(connector: CloudSocketConnecting, stallSeconds: Double = CloudStreamEngine.DEFAULT_STALL_SECONDS) = SpeechmaticsEngine(
        connector = connector,
        pingSeconds = 0.05,
        pongSeconds = 5.0,
        timeSource = testScheduler.timeSource,
        stallSeconds = stallSeconds,
        apiKey = { "sm-test" },
    )

    private fun tone(samples: Int = 1_600) = FloatArray(samples) { index -> if (index % 2 == 0) 0.2f else -0.2f }

    private fun speech(seconds: Double): List<FloatArray> = List((seconds * 10).toInt()) { tone() }

    private fun faint(seconds: Double): List<FloatArray> = List((seconds * 10).toInt()) { FloatArray(1_600) { index -> if (index % 2 == 0) 0.01f else -0.01f } }

    private fun silence(seconds: Double): List<FloatArray> = List((seconds * 10).toInt()) { FloatArray(1_600) }

    @Test
    fun `Speechmatics leaving the stall time of audio unconfirmed, while pings are still answered, ends the stream as a service that did not answer in time, the line on screen marked cut`() = runTest(timeout = 1.minutes) {
        val socket = StreamSocket(onConfig = listOf(started, words), confirmsAudio = 3, endsAudio = endsSpeechmatics)
        val microphone = AudioFeed()
        microphone.add(speech(3.0))
        val heard = listen(speechmatics(StreamDialer(socket), stallSeconds = 1.0), microphone.flow)
        val shown = heard.tokens.firstOrNull()?.text ?: ""
        assertEquals(CloudSpeechError.TimedOut, heard.error)
        assertEquals(listOf(shown, CaptionStabilizer.markingCutOff(shown)), heard.tokens.map { it.text })
        assertTrue(socket.isClosed)
        assertTrue(socket.sentChunks in 4..13, "${socket.sentChunks} pieces sent")
        microphone.finish()
    }

    @Test
    fun `a healthy Speechmatics stream whose confirmations are still queued when the stall time of audio has gone out is not ended`() = runTest(timeout = 1.minutes) {
        val socket = StreamSocket(onConfig = listOf(started), confirmsAudio = Int.MAX_VALUE, endsAudio = endsSpeechmatics)
        val microphone = AudioFeed()
        microphone.add(speech(15.0))
        microphone.finish()
        val heard = listen(speechmatics(StreamDialer(socket)), microphone.flow)
        assertNull(heard.error)
        assertEquals(150, socket.sentChunks)
    }

    @Test
    fun `a quiet room on a live Speechmatics connection that is slow to confirm but keeps sending is never ended`() = runTest(timeout = 1.minutes) {
        val socket = StreamSocket(onConfig = listOf(started), confirmsAudio = 0, endsAudio = endsSpeechmatics)
        val microphone = AudioFeed()
        microphone.add(faint(15.0))
        microphone.finish()
        val alive = launch {
            repeat(6) {
                delay(500.milliseconds)
                socket.deliver("""{"message":"Info","type":"recognition_quality"}""")
            }
            socket.deliver("""{"message":"AudioAdded","seq_no":150}""")
        }
        val heard = listen(speechmatics(StreamDialer(socket)), microphone.flow)
        alive.join()
        assertNull(heard.error)
        assertEquals(150, socket.sentChunks)
    }

    @Test
    fun `a confirmation already queued on a live Speechmatics connection when the stall time of audio and the quiet time have gone out keeps the stream open`() = runTest(timeout = 1.minutes) {
        val socket = StreamSocket(onConfig = listOf(started), confirmsAudio = 0, endsAudio = endsSpeechmatics)
        val microphone = AudioFeed()
        microphone.add(faint(15.0))
        microphone.finish()
        val reading = launch {
            assertTrue(waitUntil { socket.sentChunks >= 120 })
            socket.holdFrames()
            socket.deliver("""{"message":"AudioAdded","seq_no":150}""")
            delay(3.seconds)
            socket.releaseFrames()
        }
        val heard = listen(speechmatics(StreamDialer(socket)), microphone.flow)
        reading.join()
        assertNull(heard.error)
        assertEquals(150, socket.sentChunks)
    }

    @Test
    fun `a quiet room that sends only the silence gate's keep-alive pieces on a live Speechmatics connection is never ended`() = runTest(timeout = 3.minutes) {
        val socket = StreamSocket(onConfig = listOf(started), confirmsAudio = Int.MAX_VALUE, endsAudio = endsSpeechmatics)
        val microphone = AudioFeed()
        var heard: StreamHeard? = null
        val listening = launch { heard = listen(speechmatics(StreamDialer(socket)), microphone.flow) }
        repeat(1_200) {
            microphone.add(silence(0.1))
            delay(100.milliseconds)
        }
        microphone.finish()
        listening.join()
        assertNull(heard?.error)
        assertTrue(socket.sentChunks in 20..40, "${socket.sentChunks} pieces sent")
    }

    @Test
    fun `a connection that keeps sending frames but never confirms the audio is ended once the unconfirmed audio would no longer fit in what the phone's model is given again`() = runTest(timeout = 3.minutes) {
        val socket = StreamSocket(onConfig = listOf(started), confirmsAudio = 0, endsAudio = endsSpeechmatics)
        val microphone = AudioFeed()
        var heard: StreamHeard? = null
        val listening = launch { heard = listen(speechmatics(StreamDialer(socket)), microphone.flow) }
        var captured = 0.0
        while (!listening.isCompleted && captured < 120.0) {
            microphone.add(speech(0.1))
            captured += 0.1
            delay(100.milliseconds)
            if (captured.toInt() % 1 == 0 && (captured * 10).toInt() % 10 == 0) socket.deliver("""{"message":"Info","type":"recognition_quality"}""")
        }
        microphone.finish()
        listening.join()
        assertEquals(CloudSpeechError.TimedOut, heard?.error)
        assertTrue(captured + 5.0 <= CaptionPipeline.REPLAY_MAX_SECONDS + 0.5, "$captured s captured")
    }

    @Test
    fun `a last partial piece of audio that a stalled Speechmatics never confirms ends the stream once the stall time has passed, the microphone already stopped`() = runTest(timeout = 1.minutes) {
        val socket = StreamSocket(onConfig = listOf(started), confirmsAudio = 0, endsAudio = { false })
        val microphone = AudioFeed()
        microphone.add(listOf(tone(400)))
        microphone.finish()
        val heard = listen(speechmatics(StreamDialer(socket), stallSeconds = 1.0), microphone.flow)
        assertEquals(CloudSpeechError.TimedOut, heard.error)
        assertTrue(socket.isClosed)
    }

    @Test
    fun `loud sound with no words in it keeps every service's connection open, Speechmatics confirming the audio, Soniox and AssemblyAI saying nothing at all`() = runTest(timeout = 1.minutes) {
        val confirming = StreamSocket(onConfig = listOf(started), confirmsAudio = Int.MAX_VALUE, endsAudio = endsSpeechmatics)
        val silentSoniox = StreamSocket()
        val silentAssembly = StreamSocket(endsAudio = { it.contains("Terminate") })
        val engines = listOf(
            Triple("Speechmatics", speechmatics(StreamDialer(confirming), stallSeconds = 1.0), confirming),
            Triple("Soniox", SonioxEngine(connector = StreamDialer(silentSoniox), timeSource = testScheduler.timeSource, stallSeconds = 1.0, apiKey = { "sx-test" }), silentSoniox),
            Triple("AssemblyAI", AssemblyAIEngine(connector = StreamDialer(silentAssembly), timeSource = testScheduler.timeSource, stallSeconds = 1.0, apiKey = { "aai-test" }), silentAssembly),
        )
        for ((name, engine, socket) in engines) {
            val microphone = AudioFeed()
            var heard: StreamHeard? = null
            val listening = launch { heard = listen(engine, microphone.flow) }
            repeat(30) {
                microphone.add(listOf(tone()))
                delay(10.milliseconds)
            }
            microphone.finish()
            listening.join()
            assertNull(heard?.error, name)
            assertEquals(30, socket.sentChunks, name)
        }
    }

    @Test
    fun `a stall is caught while all the audio the service never confirmed still fits in what the phone's model is given again, with room for the handover`() = runTest(timeout = 1.minutes) {
        val confirmed = 10
        val socket = StreamSocket(onConfig = listOf(started), confirmsAudio = confirmed, endsAudio = endsSpeechmatics)
        val microphone = AudioFeed()
        microphone.add(speech(25.0))
        microphone.finish()
        val heard = listen(speechmatics(StreamDialer(socket)), microphone.flow)
        val unconfirmedSeconds = (socket.sentChunks - confirmed) / 10.0
        val handover = 5.0
        assertEquals(CloudSpeechError.TimedOut, heard.error)
        assertTrue(unconfirmedSeconds + handover <= CaptionPipeline.REPLAY_MAX_SECONDS, "$unconfirmedSeconds s unconfirmed")
    }

    @Test
    fun `a sender left over from a stopped connection doesn't count its audio into the next one, which stays open`() = runTest(timeout = 1.minutes) {
        val first = StreamSocket(onConfig = listOf(started), holdsAudio = true, endsAudio = endsSpeechmatics)
        val second = StreamSocket(onConfig = listOf(started), confirmsAudio = Int.MAX_VALUE, endsAudio = endsSpeechmatics)
        val engine = speechmatics(TwoDialers(first, second), stallSeconds = 0.25)
        val firstMicrophone = AudioFeed()
        firstMicrophone.add(List(4) { tone(8_000) })
        val stopped = launch { listen(engine, firstMicrophone.flow) }
        assertTrue(waitUntil { first.heldAudio > 0 })
        stopped.cancel()
        stopped.join()

        val microphone = AudioFeed()
        var heard: StreamHeard? = null
        val listening = launch { heard = listen(engine, microphone.flow) }
        microphone.add(faint(0.3))
        assertTrue(waitUntil { second.sentChunks >= 3 })
        first.releaseAudio()
        delay(100.milliseconds)
        repeat(5) {
            microphone.add(faint(0.1))
            delay(20.milliseconds)
        }
        microphone.finish()
        firstMicrophone.finish()
        listening.join()
        assertNull(heard?.error)
        assertEquals(8, second.sentChunks)
    }
}

private class TwoDialers(first: StreamSocket, second: StreamSocket) : CloudSocketConnecting {
    private val lock = Any()
    private val sockets = ArrayDeque(listOf(first, second))

    override suspend fun open(url: URI, headers: Map<String, String>): HomeServerSocket =
        synchronized(lock) { sockets.removeFirstOrNull() } ?: throw StreamGone()
}
