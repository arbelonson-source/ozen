package com.arbelonson.ozen.core

import java.io.IOException
import java.net.URI
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest

/**
 * The network drops in the middle of a cloud line and comes back: the real
 * streaming engine and pipeline on the test clock, a scripted connection and
 * a scripted phone model. Times printed are on that clock.
 */
class CloudNetworkDropTest {
    private val online = NetworkConditions(isConnected = true, isExpensive = false, isConstrained = false)

    private class Dialer(private val sockets: List<StreamSocket>) : CloudSocketConnecting {
        var dialed = 0
            private set

        override suspend fun open(url: URI, headers: Map<String, String>): HomeServerSocket =
            if (dialed < sockets.size) sockets[dialed++] else throw StreamGone()
    }

    private inner class Rig(private val test: TestScope) {
        val first = StreamSocket()
        val second = StreamSocket()
        val third = StreamSocket()
        val dialer = Dialer(listOf(first, second, third))
        val http = FakeCloudHTTP(timeSource = test.testScheduler.timeSource)
        val cloud = SonioxEngine(http = http, connector = dialer, timeSource = test.testScheduler.timeSource, apiKey = { "sx-test" })
        val phone = FakeEngine(kind = TranscriptionEngineKind.WhisperKit)
        val network = FakeNetworkMonitor(online)
        val audio = FakeAudioCapturer()
        var clockOffset = 0.0
        val captions = test.captionPipeline(
            audio = audio,
            engineFactory = { if (it.engine == TranscriptionEngineKind.Cloud) cloud else phone },
            network = network,
            now = { test.virtualNow() + clockOffset },
        )
        var level = 0f
        var pausesEveryTwoSeconds = false

        suspend fun start() {
            val settings = AppSettings.default
            settings.engine = TranscriptionEngineKind.Cloud
            captions.start(settings)
            assertEquals(PipelinePhase.Listening, captions.phase)
            test.backgroundScope.launch {
                var tick = 0
                while (true) {
                    val now = if (pausesEveryTwoSeconds && tick % 25 >= 20) 0f else level
                    audio.push(FloatArray(1_600) { i -> if (i % 2 == 0) now else -now })
                    tick += 1
                    delay(100)
                }
            }
        }

        val seconds: Double get() = test.testScheduler.currentTime / 1000.0
        val onPhone: Boolean get() = captions.phase == PipelinePhase.Listening && captions.activeEngineKind == TranscriptionEngineKind.WhisperKit
        val onCloud: Boolean get() = captions.phase == PipelinePhase.Listening && captions.activeEngineKind == TranscriptionEngineKind.Cloud
        val lines: List<String> get() = captions.segments.map { it.text }

        fun finalLine(socket: StreamSocket, text: String) =
            socket.deliver("""{"tokens":[{"text":"$text","is_final":true,"speaker":"1"},{"text":"<end>","is_final":true}]}""")

        fun halfLine(socket: StreamSocket, text: String) =
            socket.deliver("""{"tokens":[{"text":"$text","is_final":false,"speaker":"1"}]}""")

        fun phoneLine(text: String) =
            phone.emit(TranscriptToken(utteranceID = java.util.UUID.randomUUID(), text = text, isFinal = true, timestamp = test.virtualNow()))

        fun loseNetwork() {
            http.blackHole = true
            network.change(NetworkConditions.offline)
        }

        fun regainNetwork() {
            http.blackHole = false
            network.change(online)
        }

        suspend fun speakLineAThenHalfOfLineB() {
            level = 0.1f
            delay(3_000)
            finalLine(first, "apples are red")
            assertTrue(test.eventually { lines == listOf("apples are red") })
            level = 0.2f
            delay(3_000)
            halfLine(first, "bananas grow")
            assertTrue(test.eventually { lines == listOf("apples are red", "bananas grow") })
        }

        fun samplesOnPhone(level: Float) = phone.samplesSeen.count { it == level }
    }

    private suspend fun TestScope.dropAndReturn(silent: Boolean, talkingAtReturn: Boolean) {
        val rig = Rig(this)
        rig.start()
        rig.speakLineAThenHalfOfLineB()
        if (silent) {
            val pings = rig.first.pings
            assertTrue(eventually(30.0) { rig.first.pings > pings })
            rig.first.stopAnsweringPings()
        }
        val dropped = rig.seconds
        rig.loseNetwork()
        if (!silent) rig.first.drop(IOException("Software caused connection abort"))
        assertTrue(eventually(30.0) { rig.onPhone }, "no handover")
        val handover = rig.seconds - dropped
        assertTrue(eventually { rig.samplesOnPhone(0.2f) >= 3 * 16_000 }, "the phone heard ${rig.samplesOnPhone(0.2f)} samples of line B")

        delay(2_000)
        rig.phoneLine("bananas grow yellow")
        val soFar = listOf("apples are red", "bananas grow…", "yellow")
        assertTrue(eventually { rig.lines == soFar }, "${rig.lines}")
        rig.level = 0.3f
        delay(3_000)
        rig.phoneLine("cherries taste sweet")
        assertTrue(eventually { rig.lines == soFar + "cherries taste sweet" }, "${rig.lines}")
        if (talkingAtReturn) {
            rig.pausesEveryTwoSeconds = true
        } else {
            rig.level = 0f
        }
        delay(30_000)

        val back = rig.seconds
        rig.regainNetwork()
        assertTrue(eventually(400.0) { rig.onCloud }, "never back on the cloud")
        val returned = rig.seconds - back
        rig.level = 0.4f
        delay(3_000)
        rig.finalLine(rig.second, "dates keep long")
        assertTrue(eventually { rig.lines.lastOrNull() == "dates keep long" }, "${rig.lines}")
        delay(5_000)

        println("silent=$silent talking=$talkingAtReturn: to the phone ${handover} s, back to the cloud ${returned} s, lines ${rig.lines}")
        assertEquals(soFar + "cherries taste sweet" + "dates keep long", rig.lines)
        assertTrue(handover <= if (silent) 13.5 else 1.0, "handover took $handover s")
        assertTrue(returned <= if (talkingAtReturn) 12.0 else 1.0, "back on the cloud after $returned s")
        rig.captions.stop()
    }

    @Test
    fun `a connection that breaks mid-line goes to the phone at once and returns as soon as the network does`() = runTest {
        dropAndReturn(silent = false, talkingAtReturn = false)
    }

    @Test
    fun `a connection that goes silent mid-line goes to the phone within the ping limit with nothing lost`() = runTest {
        dropAndReturn(silent = true, talkingAtReturn = false)
    }

    @Test
    fun `talk with only short breaths still goes back to the cloud soon after the network returns`() = runTest {
        dropAndReturn(silent = false, talkingAtReturn = true)
    }

    @Test
    fun `a network return does not replace a cloud stream that keeps captioning`() = runTest {
        val rig = Rig(this)
        try {
            rig.start()
            rig.speakLineAThenHalfOfLineB()
            rig.loseNetwork()
            delay(1_000)
            rig.regainNetwork()
            rig.finalLine(rig.first, "bananas grow slowly")
            assertTrue(eventually { rig.lines == listOf("apples are red", "bananas grow slowly") })

            delay(5_000)
            assertTrue(rig.onCloud)
            assertTrue(rig.phone.samplesSeen.isEmpty())
            assertEquals(1, rig.dialer.dialed)
        } finally {
            rig.captions.stop()
        }
    }

    @Test
    fun `a network return before the old cloud stream reports failure still triggers a quick retry`() = runTest {
        val rig = Rig(this)
        try {
            rig.start()
            rig.speakLineAThenHalfOfLineB()
            rig.loseNetwork()
            delay(1_000)
            rig.level = 0f
            rig.regainNetwork()
            delay(1_000)
            assertTrue(rig.onCloud)

            rig.first.drop(IOException("Software caused connection abort"))
            assertTrue(eventually { rig.onPhone })
            assertTrue(eventually(15.0) { rig.onCloud && rig.dialer.dialed == 2 })
        } finally {
            rig.captions.stop()
        }
    }

    @Test
    fun `a brief network return does not hurry a cloud retry if the connection is lost again`() = runTest {
        val rig = Rig(this)
        try {
            rig.start()
            rig.speakLineAThenHalfOfLineB()
            rig.loseNetwork()
            delay(1_000)
            rig.level = 0f
            rig.regainNetwork()
            delay(1_000)
            rig.loseNetwork()
            delay(1_000)
            assertTrue(rig.onCloud)
            val checksBeforeDrop = rig.http.requests.size

            rig.first.drop(IOException("Software caused connection abort"))
            assertTrue(eventually { rig.onPhone })
            delay(((rig.captions.cloudReturnCheckSeconds + 1) * 1_000).toLong())
            assertTrue(rig.onPhone)
            assertEquals(checksBeforeDrop, rig.http.requests.size)

            rig.regainNetwork()
            assertTrue(eventually(15.0) { rig.onCloud && rig.dialer.dialed == 2 })
        } finally {
            rig.captions.stop()
        }
    }

    @Test
    fun `an expired network return does not hurry the next cloud retry`() = runTest {
        val rig = Rig(this)
        try {
            rig.start()
            rig.speakLineAThenHalfOfLineB()
            rig.loseNetwork()
            delay(1_000)
            rig.level = 0f
            rig.regainNetwork()
            delay(1_000)
            rig.clockOffset = rig.captions.cloudRecheckSeconds + 1
            assertTrue(rig.onCloud, "the test stream should stay open until it is explicitly dropped")
            val requestsBeforeDrop = rig.http.requests.size

            rig.first.drop(IOException("Software caused connection abort"))
            assertTrue(eventually { rig.onPhone }, "fallback did not reach the phone: ${rig.captions.phase}")
            delay(((rig.captions.cloudReturnCheckSeconds + 1) * 1_000).toLong())
            assertTrue(rig.onPhone)
            assertEquals(requestsBeforeDrop, rig.http.requests.size)
            assertTrue(eventually(rig.captions.cloudRecheckSeconds + 5) { rig.onCloud && rig.dialer.dialed == 2 })
        } finally {
            rig.captions.stop()
        }
    }

    @Test
    fun `a network back while the phone's model is still getting ready is not forgotten`() = runTest {
        val rig = Rig(this)
        rig.start()
        rig.speakLineAThenHalfOfLineB()
        val gate = PrepareGate()
        rig.phone.prepareGate = gate
        rig.loseNetwork()
        rig.first.drop(IOException("Software caused connection abort"))
        assertTrue(eventually { rig.phone.heldPrepares == 1 })
        rig.level = 0f
        delay(1_000)
        rig.regainNetwork()
        delay(1_000)
        val ready = rig.seconds
        gate.open()
        assertTrue(eventually(400.0) { rig.onCloud && rig.dialer.dialed == 2 }, "never back on the cloud")
        println("network back while loading: on the cloud ${rig.seconds - ready} s after the phone's model was ready")
        assertTrue(rig.seconds - ready <= 3.0, "back on the cloud after ${rig.seconds - ready} s")
        rig.captions.stop()
    }

    @Test
    fun `a service that stops answering after the first check is not switched back to on that one answer`() = runTest {
        val rig = Rig(this)
        rig.start()
        rig.speakLineAThenHalfOfLineB()
        rig.loseNetwork()
        rig.first.drop(IOException("Software caused connection abort"))
        assertTrue(eventually(30.0) { rig.onPhone }, "no handover")
        delay(2_000)
        rig.phoneLine("bananas grow yellow")
        rig.pausesEveryTwoSeconds = true
        delay(30_000)

        val asked = rig.http.requests.size
        rig.regainNetwork()
        assertTrue(eventually(2.0) { rig.http.requests.size > asked }, "the cloud was not asked")
        rig.http.blackHole = true
        val back = rig.seconds
        assertTrue(!eventually(150.0) { !rig.onPhone }, "left the phone ${rig.seconds - back} s after the network returned")
        assertEquals(1, rig.dialer.dialed)
        rig.phoneLine("figs ripen late")
        assertTrue(eventually { rig.lines == listOf("apples are red", "bananas grow…", "yellow", "figs ripen late") }, "${rig.lines}")

        rig.http.blackHole = false
        assertTrue(eventually(200.0) { rig.onCloud }, "never back once the service answers again")
        rig.captions.stop()
    }

    @Test
    fun `both kinds of cloud engine keep a good answer for a start and drop it when told to`() = runTest {
        val http = FakeCloudHTTP(timeSource = testScheduler.timeSource)
        val engines = listOf(
            SonioxEngine(http = http, connector = Dialer(emptyList()), timeSource = testScheduler.timeSource, apiKey = { "sx-test" }),
            CloudSpeechEngine(http = http, timeSource = testScheduler.timeSource, apiKey = { "or-test" }),
        )
        for (engine in engines) {
            val before = http.requests.size
            assertEquals(EngineAvailability.Available, engine.checkAvailability("he"))
            assertEquals(EngineAvailability.Available, engine.checkAvailability("he"))
            assertEquals(before + 1, http.requests.size)
            engine.forgetAvailability()
            assertEquals(EngineAvailability.Available, engine.checkAvailability("he"))
            assertEquals(before + 2, http.requests.size)
        }
    }

    @Test
    fun `a connection that keeps dropping is not hurried back by the network returning`() = runTest {
        val rig = Rig(this)
        rig.start()
        rig.speakLineAThenHalfOfLineB()
        rig.level = 0f
        for ((socket, wait) in listOf(rig.first to 1.0, rig.second to 121.0)) {
            rig.loseNetwork()
            socket.drop(IOException("Software caused connection abort"))
            assertTrue(eventually(30.0) { rig.onPhone }, "no handover")
            delay(5_000)
            val back = rig.seconds
            rig.regainNetwork()
            assertTrue(eventually(400.0) { rig.onCloud }, "never back on the cloud")
            val returned = rig.seconds - back
            println("drop answered with $returned s")
            assertTrue(returned <= wait && returned >= wait - 21.0, "back on the cloud after $returned s")
        }
        rig.captions.stop()
    }
}
