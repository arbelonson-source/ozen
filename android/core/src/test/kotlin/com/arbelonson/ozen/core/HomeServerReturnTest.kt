package com.arbelonson.ozen.core

import java.net.URI
import java.util.UUID
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.delay
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.withContext

/** Room noise: exact zeros read as a dead microphone. */
private const val QUIET = 0.0002f

private class RestartingComputer : HomeServerConnecting {
    var isUp = true
    var asked = 0
        private set
    /** How long a computer that is off takes to be given up on. */
    var timeoutSeconds = 0
    var onAsked: () -> Unit = {}
    var holdNextOpen: CompletableDeferred<Unit>? = null
    private var live: ScriptedSocket? = null

    override suspend fun open(url: URI): HomeServerSocket {
        asked += 1
        onAsked()
        val held = holdNextOpen
        holdNextOpen = null
        if (held != null) withContext(NonCancellable) { held.await() }
        if (!isUp) delay(timeoutSeconds.seconds)
        return if (isUp) ScriptedSocket(SCRIPTED_READY).also { live = it } else throw ScriptedClosed()
    }

    fun says(utterance: Int, words: String) = checkNotNull(live).deliver(scriptedText(utterance, words, final = true))

    fun dropConnection() = live!!.drop()

    fun kill() {
        isUp = false
        dropConnection()
    }
}

class HomeServerReturnTest {
    private val computer = RestartingComputer()
    private val phone = FakeEngine(kind = TranscriptionEngineKind.WhisperKit).also { it.reportsSpeechPositions = true }
    private val audio = FakeAudioCapturer()
    private val online = NetworkConditions(isConnected = true, isExpensive = false, isConstrained = false)
    private val network = FakeNetworkMonitor(online)

    private suspend fun TestScope.captionsAtHome(now: () -> Double = { virtualNow() }): CaptionPipeline {
        val captions = captionPipeline(
            audio = audio,
            engineFactory = { settings ->
                if (settings.engine == TranscriptionEngineKind.HomeServer) {
                    HomeServerEngine(settings.homeServerAddress, { "code" }, computer, timeSource = testScheduler.timeSource)
                } else {
                    phone
                }
            },
            embedder = FakeEmbedder(),
            network = network,
            recovery = AutoRecoveryPolicy.disabled(),
            now = now,
            timeSource = testScheduler.timeSource,
        )
        val settings = AppSettings.default
        settings.engine = TranscriptionEngineKind.HomeServer
        settings.homeServerAddress = "10.0.0.5"
        captions.start(settings)
        talk(1.0, QUIET)
        talk(3.0)
        return captions
    }

    private suspend fun talk(seconds: Double, level: Float = 0.3f) = repeat((seconds * 10).toInt()) {
        audio.push(FloatArray(1_600) { i -> if (i % 2 == 0) level else -level })
        delay(100.milliseconds)
    }

    /** A finished line of the phone's model, ending at [end] in what it was given: by default, all of it. */
    private fun TestScope.phoneSays(words: String, end: Int = phone.samplesSeen.size) = phone.emit(
        TranscriptToken(utteranceID = UUID.randomUUID(), text = words, isFinal = true, timestamp = virtualNow(), speechEndSample = end),
    )

    private val CaptionPipeline.onPhone get() = activeEngineKind == TranscriptionEngineKind.WhisperKit && phase == PipelinePhase.Listening
    private val CaptionPipeline.onComputer get() = activeEngineKind == TranscriptionEngineKind.HomeServer && phase == PipelinePhase.Listening

    private suspend fun CaptionPipeline.waitForThePhone() {
        assertTrue(eventually { onPhone }, "$phase on $activeEngineKind")
        talk(0.5, QUIET)
    }

    private suspend fun TestScope.secondsUntilBack(captions: CaptionPipeline): Double {
        val from = testScheduler.currentTime
        assertTrue(eventually(600.seconds) { captions.onComputer }, "never back on the computer")
        return (testScheduler.currentTime - from) / 1000.0
    }

    /** Talk whose only pauses are breaths, each phrase written by the phone's model; seconds until captions are back. */
    private suspend fun TestScope.secondsUntilBackWhileTalking(captions: CaptionPipeline): Double {
        val from = testScheduler.currentTime
        while (!captions.onComputer && testScheduler.currentTime - from < 600_000) {
            talk(2.5)
            talk(0.6, QUIET)
            if (captions.onPhone) phoneSays("more words")
        }
        return (testScheduler.currentTime - from) / 1000.0
    }

    @Test
    fun `a computer back soon after dying has the captions again within seconds`() = runTest {
        val captions = captionsAtHome()
        computer.kill()
        captions.waitForThePhone()
        phoneSays("one two")
        delay(20.seconds)
        computer.isUp = true
        val back = secondsUntilBack(captions)
        println("dead 20 s, quiet room: back on the computer $back s after it answers")
        assertTrue(back <= 8.0, "back after $back s")
        captions.stop()
    }

    @Test
    fun `talk with only short breaths still goes back soon`() = runTest {
        val captions = captionsAtHome()
        computer.kill()
        captions.waitForThePhone()
        computer.isUp = true
        val back = secondsUntilBackWhileTalking(captions)
        println("talk with breaths only: back on the computer $back s after it answers")
        assertTrue(back <= 25.0, "back after $back s")
        captions.stop()
    }

    @Test
    fun `an early check waits for the phone's model to write what it was given`() = runTest {
        val captions = captionsAtHome()
        computer.dropConnection()
        captions.waitForThePhone()
        talk(8.0, QUIET)
        assertTrue(captions.onPhone, "went back before the phone's model wrote the replayed sentence")
        phoneSays("one two")
        val back = secondsUntilBack(captions)
        println("connection dropped, computer fine: back $back s after the phone's model wrote")
        assertTrue(back <= 8.0, "back after $back s")
        assertEquals(listOf("one two"), captions.segments.map { it.text })
        captions.stop()
    }

    @Test
    fun `a line that ends before the replayed sentence does not let an early check switch back`() = runTest {
        val captions = captionsAtHome()
        computer.dropConnection()
        captions.waitForThePhone()
        phoneSays("earlier", end = 1_600)
        talk(8.0, QUIET)
        assertTrue(captions.onPhone, "went back with the cut-off sentence still unwritten")
        phoneSays("the cut off sentence")
        val back = secondsUntilBack(captions)
        assertTrue(back <= 8.0, "back after $back s")
        assertEquals(listOf("earlier", "the cut off sentence"), captions.segments.map { it.text })
        captions.stop()
    }

    @Test
    fun `the quick checks start when the phone's model is ready, however long it takes to load`() = runTest {
        val captions = captionsAtHome()
        val loading = PrepareGate()
        phone.prepareGate = loading
        computer.kill()
        assertTrue(eventually { phone.heldPrepares == 1 })
        delay(90.seconds)
        computer.isUp = true
        loading.open()
        captions.waitForThePhone()
        phoneSays("one two")
        val back = secondsUntilBack(captions)
        println("model loaded in 90 s: back on the computer $back s after it")
        assertTrue(back <= 8.0, "back after $back s")
        captions.stop()
    }

    @Test
    fun `a computer that stays off is asked often for a minute and then once a minute`() = runTest {
        val captions = captionsAtHome()
        computer.kill()
        captions.waitForThePhone()
        val first = computer.asked
        delay(60.seconds)
        val inTheFirstMinute = computer.asked - first
        delay(300.seconds)
        val inTheNextFive = computer.asked - first - inTheFirstMinute
        println("off: asked $inTheFirstMinute times in the first minute, $inTheNextFive times in the next five")
        assertTrue(inTheFirstMinute in 10..14, "$inTheFirstMinute in the first minute")
        assertTrue(inTheNextFive <= 6, "$inTheNextFive in the next five")
        captions.stop()
    }

    @Test
    fun `checks that each wait out a timeout still start every five seconds, for one minute`() = runTest {
        val captions = captionsAtHome()
        computer.timeoutSeconds = 5
        val checks = ArrayList<Long>()
        computer.kill()
        captions.waitForThePhone()
        val fellBack = testScheduler.currentTime - 500
        computer.onAsked = { checks.add((testScheduler.currentTime - fellBack) / 1000) }
        delay(200.seconds)
        println("slow checks started $checks s after the fall-back")
        val soon = checks.filter { it <= 61 }
        assertTrue(soon.size >= 11 && soon.zipWithNext().all { (a, b) -> b - a in 4..6 }, "$checks")
        assertTrue(checks.none { it in 66..115 }, "still hurrying after a minute: $checks")
        assertTrue(checks.size > soon.size, "no check at the usual pace: $checks")
        captions.stop()
    }

    @Test
    fun `a computer that dies again right after the return is not asked early`() = runTest {
        val captions = captionsAtHome()
        computer.kill()
        captions.waitForThePhone()
        phoneSays("one")
        computer.isUp = true
        secondsUntilBack(captions)
        talk(3.0)
        computer.kill()
        captions.waitForThePhone()
        phoneSays("two")
        computer.isUp = true
        val asked = computer.asked
        delay(110.seconds)
        assertEquals(asked, computer.asked, "asked early after a second death")
        val back = 110.0 + secondsUntilBack(captions)
        println("second death: back on the computer after $back s")
        assertTrue(back in 115.0..125.0, "back after $back s")
        captions.stop()
    }

    private suspend fun TestScope.offTheNetworkOnThePhone(captions: CaptionPipeline) {
        network.change(NetworkConditions.offline)
        computer.kill()
        captions.waitForThePhone()
        phoneSays("one two")
        delay(100.seconds)
    }

    private fun backOnTheNetwork() {
        computer.isUp = true
        network.change(online)
    }

    @Test
    fun `a phone back on its network goes back to the computer at once`() = runTest {
        val captions = captionsAtHome()
        offTheNetworkOnThePhone(captions)
        backOnTheNetwork()
        val back = secondsUntilBack(captions)
        println("network back, quiet room: back on the computer after $back s")
        assertTrue(back <= 1.0, "back after $back s")
        captions.stop()
    }

    @Test
    fun `a phone back on its network goes back at a breath while talk goes on`() = runTest {
        val captions = captionsAtHome()
        offTheNetworkOnThePhone(captions)
        talk(2.5)
        backOnTheNetwork()
        val back = secondsUntilBackWhileTalking(captions)
        println("network back, talk with breaths only: back on the computer after $back s")
        assertTrue(back <= 16.0, "back after $back s")
        captions.stop()
    }

    @Test
    fun `a network back with the computer still off asks once and then keeps the schedule`() = runTest {
        val captions = captionsAtHome()
        offTheNetworkOnThePhone(captions)
        val before = computer.asked
        repeat(3) { network.change(online) }
        delay(1.seconds)
        val atOnce = computer.asked - before
        delay(60.seconds)
        val inTheFirstMinute = computer.asked - before - atOnce
        delay(300.seconds)
        val inTheNextFive = computer.asked - before - atOnce - inTheFirstMinute
        println("network back, computer off: $atOnce at once, $inTheFirstMinute in the next minute, $inTheNextFive in the five after")
        assertEquals(1, atOnce)
        assertTrue(inTheFirstMinute in 10..14, "$inTheFirstMinute in the first minute")
        assertTrue(inTheNextFive <= 6, "$inTheNextFive in the next five")
        captions.stop()
    }

    @Test
    fun `a network return does not replace a home computer stream that keeps captioning`() = runTest {
        val captions = captionsAtHome()
        try {
            val asked = computer.asked
            computer.says(0, "one two")
            assertTrue(eventually { captions.segments.map { it.text } == listOf("one two") })

            network.change(NetworkConditions.offline)
            talk(0.3)
            network.change(online)
            talk(0.3)
            computer.says(1, "three four")
            assertTrue(eventually { captions.segments.map { it.text } == listOf("one two", "three four") })
            assertEquals(TranscriptionEngineKind.HomeServer, captions.activeEngineKind)
            assertEquals(PipelinePhase.Listening, captions.phase)
            assertTrue(phone.samplesSeen.isEmpty())
            assertEquals(asked, computer.asked)
        } finally {
            captions.stop()
        }
    }

    @Test
    fun `a network return before the old home stream fails still prompts a check`() = runTest {
        val captions = captionsAtHome()
        try {
            captions.homeServerReturnSeconds = 0.0
            network.change(NetworkConditions.offline)
            delay(1.seconds)
            network.change(online)
            delay(1.seconds)
            assertEquals(TranscriptionEngineKind.HomeServer, captions.activeEngineKind)
            val asked = computer.asked

            computer.kill()
            captions.waitForThePhone()
            phoneSays("one two")
            assertTrue(eventually(2.0) { computer.asked > asked })
        } finally {
            captions.stop()
        }
    }

    @Test
    fun `an expired network return does not hurry the next home computer retry`() = runTest {
        var clockOffset = 0.0
        val captions = captionsAtHome(now = { virtualNow() + clockOffset })
        try {
            captions.homeServerReturnSeconds = 0.0
            captions.homeServerRecheckSeconds = 12.0
            network.change(NetworkConditions.offline)
            delay(1.seconds)
            network.change(online)
            delay(1.seconds)
            clockOffset = captions.homeServerRecheckSeconds + 1
            val asked = computer.asked

            computer.kill()
            captions.waitForThePhone()
            phoneSays("one two")
            computer.isUp = true
            delay(2.seconds)
            assertEquals(TranscriptionEngineKind.WhisperKit, captions.activeEngineKind)
            assertEquals(asked, computer.asked)
            assertTrue(eventually(15.0) {
                captions.activeEngineKind == TranscriptionEngineKind.HomeServer && captions.phase == PipelinePhase.Listening
            })
        } finally {
            captions.stop()
        }
    }

    @Test
    fun `a second network return does not start a parallel home computer check`() = runTest {
        val captions = captionsAtHome()
        val reply = CompletableDeferred<Unit>()
        try {
            captions.homeServerReturnSeconds = 0.0
            network.change(NetworkConditions.offline)
            computer.kill()
            captions.waitForThePhone()
            phoneSays("one two")

            val asked = computer.asked
            computer.holdNextOpen = reply
            backOnTheNetwork()
            assertTrue(eventually(2.0) { computer.asked == asked + 1 })

            network.change(NetworkConditions.offline)
            delay(100.milliseconds)
            network.change(online)
            delay(200.milliseconds)
            assertEquals(TranscriptionEngineKind.WhisperKit, captions.activeEngineKind)
            assertEquals(asked + 1, computer.asked)
            captions.homeServerSwitchBackQuietSeconds = 0.0
            reply.complete(Unit)

            assertTrue(eventually(3.0) {
                captions.activeEngineKind == TranscriptionEngineKind.HomeServer && captions.phase == PipelinePhase.Listening
            })
            val askedAfterHandoff = computer.asked
            delay(200.milliseconds)
            assertEquals(askedAfterHandoff, computer.asked)
        } finally {
            reply.complete(Unit)
            captions.stop()
        }
    }

    @Test
    fun `stopping captions during an immediate home check leaves captions stopped`() = runTest {
        val captions = captionsAtHome()
        val reply = CompletableDeferred<Unit>()
        try {
            captions.homeServerReturnSeconds = 0.0
            network.change(NetworkConditions.offline)
            computer.kill()
            captions.waitForThePhone()
            phoneSays("one two")

            val asked = computer.asked
            computer.holdNextOpen = reply
            backOnTheNetwork()
            assertTrue(eventually(2.0) { computer.asked == asked + 1 })
            captions.stop()
            reply.complete(Unit)

            delay(2.seconds)
            assertEquals(PipelinePhase.Idle, captions.phase)
            assertEquals(asked + 1, computer.asked)
        } finally {
            reply.complete(Unit)
            captions.stop()
        }
    }

    @Test
    fun `an old home computer check cannot change a newly started phone session`() = runTest {
        val captions = captionsAtHome()
        val reply = CompletableDeferred<Unit>()
        try {
            captions.homeServerReturnSeconds = 0.0
            network.change(NetworkConditions.offline)
            computer.kill()
            captions.waitForThePhone()
            phoneSays("one two")

            val asked = computer.asked
            computer.holdNextOpen = reply
            backOnTheNetwork()
            assertTrue(eventually(2.0) { computer.asked == asked + 1 })
            captions.stop()

            val settings = AppSettings.default
            settings.engine = TranscriptionEngineKind.WhisperKit
            captions.start(settings)
            talk(0.3)
            phoneSays("new conversation")
            assertTrue(eventually { captions.segments.lastOrNull()?.text == "new conversation" })
            reply.complete(Unit)
            delay(200.milliseconds)

            assertEquals(TranscriptionEngineKind.WhisperKit, captions.activeEngineKind)
            assertEquals(PipelinePhase.Listening, captions.phase)
            assertEquals("new conversation", captions.segments.lastOrNull()?.text)
            assertEquals(asked + 1, computer.asked)
        } finally {
            reply.complete(Unit)
            captions.stop()
        }
    }

    @Test
    fun `a network back while the phone's model is still getting ready is not forgotten`() = runTest {
        val captions = captionsAtHome()
        val gate = PrepareGate()
        phone.prepareGate = gate
        network.change(NetworkConditions.offline)
        computer.kill()
        assertTrue(eventually { phone.heldPrepares == 1 })
        delay(1.seconds)
        backOnTheNetwork()
        delay(1.seconds)
        val asked = computer.asked
        gate.open()
        captions.waitForThePhone()
        val atOnce = computer.asked - asked
        phoneSays("one two")
        val back = secondsUntilBack(captions)
        println("network back while loading: asked $atOnce times once the phone took over, back $back s after its model wrote")
        assertEquals(1, atOnce)
        assertTrue(back <= 6.0, "back after $back s")
        captions.stop()
    }

    @Test
    fun `a computer that keeps dropping is not hurried back by the network returning`() = runTest {
        val captions = captionsAtHome()
        computer.kill()
        captions.waitForThePhone()
        phoneSays("one")
        computer.isUp = true
        secondsUntilBack(captions)
        talk(3.0)
        network.change(NetworkConditions.offline)
        computer.kill()
        captions.waitForThePhone()
        phoneSays("two")
        delay(10.seconds)
        val asked = computer.asked
        backOnTheNetwork()
        delay(60.seconds)
        assertEquals(asked, computer.asked, "asked early after a second death")
        captions.stop()
    }
}
