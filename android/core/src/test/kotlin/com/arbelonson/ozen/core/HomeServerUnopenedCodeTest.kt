package com.arbelonson.ozen.core

import java.net.URI
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertIs
import kotlin.test.assertTrue
import kotlin.time.Duration.Companion.milliseconds
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest

class HomeServerUnopenedCodeTest {
    private var opens = false
    private var hellos = 0
    private val phone = FakeEngine(kind = TranscriptionEngineKind.WhisperKit)
    private val audio = FakeAudioCapturer()

    private fun TestScope.engine(kept: Boolean) = HomeServerEngine(
        address = "10.0.0.5",
        token = { "1234".takeIf { opens } },
        connector = object : HomeServerConnecting {
            override suspend fun open(url: URI): HomeServerSocket {
                hellos += 1
                return ScriptedSocket(SCRIPTED_READY, emptyList(), testScheduler.timeSource)
            }
        },
        handshakeSeconds = 1.0,
        timeSource = testScheduler.timeSource,
        codeKept = { kept },
    )

    private suspend fun TestScope.captions(kept: Boolean): CaptionPipeline {
        val captions = captionPipeline(
            audio = audio,
            engineFactory = { if (it.engine == TranscriptionEngineKind.HomeServer) engine(kept) else phone },
            timeSource = testScheduler.timeSource,
        )
        val settings = AppSettings.default
        settings.engine = TranscriptionEngineKind.HomeServer
        settings.homeServerAddress = "10.0.0.5"
        captions.start(settings)
        return captions
    }

    private val CaptionPipeline.onComputer get() = activeEngineKind == TranscriptionEngineKind.HomeServer && phase == PipelinePhase.Listening

    private suspend fun CaptionPipeline.onComputerWithin(seconds: Int): Boolean {
        repeat(seconds * 10) {
            if (onComputer) return true
            audio.push(FloatArray(1_600) { i -> if (i % 2 == 0) 0.0002f else -0.0002f })
            delay(100.milliseconds)
        }
        return onComputer
    }

    private fun failure(why: EngineUnavailability) = PipelineFailure(PipelineFailure.Kind.EngineUnavailable, "", why)

    @Test
    fun `a saved code the phone could not open is tried again, where no saved code still needs the person`() = runTest {
        val unopened = assertIs<EngineAvailability.Unavailable>(engine(kept = true).checkAvailability("he")).why
        assertEquals(EngineUnavailability.Kind.HomeServerUnreachable, unopened.kind)
        assertEquals(AutoRecoveryPolicy.Schedule.Glitch, AutoRecoveryPolicy.schedule(failure(unopened)))
        assertEquals(HomeServerCheck.CodeNotOpened, HomeServerCheck.of(EngineAvailability.Unavailable(unopened), 0.0))
        val none = assertIs<EngineAvailability.Unavailable>(engine(kept = false).checkAvailability("he")).why
        assertEquals(EngineUnavailability.Kind.HomeServerRejected, none.kind)
        assertEquals(AutoRecoveryPolicy.Schedule.Never, AutoRecoveryPolicy.schedule(failure(none)))
        assertEquals(HomeServerCheck.NotSetUp, HomeServerCheck.of(EngineAvailability.Unavailable(none), 0.0))
        assertEquals(0, hellos)
    }

    @Test
    fun `captions whose saved code would not open reach the computer by themselves once it opens`() = runTest {
        val captions = captions(kept = true)
        assertFalse(captions.onComputerWithin(2), "on the computer with no code")
        opens = true
        assertTrue(captions.onComputerWithin(600), "never on the computer: ${captions.phase} on ${captions.activeEngineKind}")
        captions.stop()
    }

    @Test
    fun `captions with no saved code wait for the person, however long`() = runTest {
        val captions = captions(kept = false)
        assertFalse(captions.onComputerWithin(2), "on the computer with no code")
        opens = true
        assertFalse(captions.onComputerWithin(600), "went to the computer without the person")
        assertEquals(0, hellos)
        captions.stop()
    }

    @Test
    fun `a saved code that would not open at the hello is tried again, and a deleted one is still not sent`() = runTest {
        for (kept in listOf(true, false)) {
            val scripted = ScriptedSocket(SCRIPTED_READY, emptyList(), testScheduler.timeSource)
            val ready = CompletableDeferred<Unit>()
            val socket = object : HomeServerSocket by scripted {
                override suspend fun opened() = ready.await()

                override suspend fun send(text: String) {
                    ready.await()
                    scripted.send(text)
                }
            }
            var code: String? = "1234"
            val engine = HomeServerEngine(
                address = "10.0.0.5",
                token = { code },
                connector = object : HomeServerConnecting {
                    override suspend fun open(url: URI): HomeServerSocket = socket
                },
                timeSource = testScheduler.timeSource,
                codeKept = { kept },
            )
            val answer = async { engine.checkAvailability("he") }
            runCurrent()
            code = null
            ready.complete(Unit)
            val why = assertIs<EngineAvailability.Unavailable>(answer.await()).why
            assertTrue(scripted.sentTexts.none { it.contains("1234") }, "a code was sent: ${scripted.sentTexts}")
            val expected = if (kept) EngineUnavailability.Kind.HomeServerUnreachable else EngineUnavailability.Kind.HomeServerRejected
            assertEquals(expected, why.kind, "kept=$kept: ${why.detail}")
        }
    }

    private val unopened = EngineAvailability.unavailable(EngineUnavailability.Kind.HomeServerUnreachable, HomeServer.CODE_NOT_OPENED)
    private val refused = EngineAvailability.unavailable(EngineUnavailability.Kind.HomeServerRejected, "pairing code refused bad_token")

    private fun TestScope.waiting(server: FakeEngine, onPhone: FakeEngine): CaptionPipeline {
        val captions = captionPipeline(
            audio = audio,
            engineFactory = { if (it.engine == TranscriptionEngineKind.HomeServer) server else onPhone },
            recovery = AutoRecoveryPolicy(glitchDelays = listOf(0.01), downloadDelays = emptyList()),
            timeSource = testScheduler.timeSource,
        )
        captions.homeServerRecheckSeconds = 0.05
        captions.homeServerWaitSeconds = 0.05
        return captions
    }

    private fun AppSettings.onTheComputer() = apply {
        engine = TranscriptionEngineKind.HomeServer
        homeServerAddress = "10.0.0.5"
    }

    @Test
    fun `stopped captions waiting for a code to open hand over to the person once the computer refuses it`() = runTest {
        val server = FakeEngine(kind = TranscriptionEngineKind.HomeServer, availability = unopened)
        val onPhone = FakeEngine(kind = TranscriptionEngineKind.WhisperKit).apply { pendingDownload = 819 }
        val captions = waiting(server, onPhone)
        captions.start(AppSettings.default.onTheComputer())
        assertTrue(eventually { HomeServer.codeNotOpened(captions.phase.failure?.engineUnavailability) && captions.scheduledRetry == null })
        delay(200.milliseconds)
        server.availability = refused
        assertTrue(
            eventually { captions.phase.failure?.engineUnavailability?.kind == EngineUnavailability.Kind.HomeServerRejected },
            "still ${captions.phase.failure?.engineUnavailability}",
        )
        assertEquals(AutoRecoveryPolicy.Schedule.Never, AutoRecoveryPolicy.schedule(checkNotNull(captions.phase.failure)))
        val asked = server.prepareCount
        delay(500.milliseconds)
        assertEquals(asked, server.prepareCount, "the refused code was asked again by itself")
        captions.stop()
    }

    @Test
    fun `a refusal found while waiting for a code to open is shown even if the next connection fails`() = runTest {
        val server = FakeEngine(kind = TranscriptionEngineKind.HomeServer, availability = unopened)
        val onPhone = FakeEngine(kind = TranscriptionEngineKind.WhisperKit).apply { pendingDownload = 819 }
        val captions = waiting(server, onPhone)
        captions.start(AppSettings.default.onTheComputer())
        assertTrue(eventually { HomeServer.codeNotOpened(captions.phase.failure?.engineUnavailability) && captions.scheduledRetry == null })
        delay(200.milliseconds)
        var refusedOnce = false
        server.duringPrepare = {
            if (refusedOnce) {
                server.availability = EngineAvailability.unavailable(EngineUnavailability.Kind.HomeServerUnreachable, "connection reset")
            }
            refusedOnce = true
        }
        server.availability = refused
        assertTrue(
            eventually { captions.phase.failure?.engineUnavailability?.kind == EngineUnavailability.Kind.HomeServerRejected },
            "still ${captions.phase.failure?.engineUnavailability}",
        )
        val asked = server.prepareCount
        delay(500.milliseconds)
        assertEquals(EngineUnavailability.Kind.HomeServerRejected, captions.phase.failure?.engineUnavailability?.kind)
        assertEquals("pairing code refused bad_token", captions.phase.failure?.engineUnavailability?.detail)
        assertEquals(asked, server.prepareCount, "the refused code was asked again by itself")
        captions.stop()
    }

    @Test
    fun `the phone's model covering for a code that would not open says the computer refused it, and keeps captioning`() = runTest {
        val server = FakeEngine(kind = TranscriptionEngineKind.HomeServer)
        val onPhone = FakeEngine(kind = TranscriptionEngineKind.WhisperKit)
        val captions = waiting(server, onPhone)
        captions.start(AppSettings.default.onTheComputer())
        assertTrue(eventually { captions.onComputer })
        server.availability = unopened
        server.endStream(throwing = EngineUnavailability.homeServerUnreachable(HomeServer.CODE_NOT_OPENED))
        assertTrue(eventually { captions.activeEngineKind == TranscriptionEngineKind.WhisperKit && captions.phase == PipelinePhase.Listening })
        assertEquals(HomeServer.CODE_NOT_OPENED, captions.coverDetail)
        delay(200.milliseconds)
        server.availability = refused
        assertTrue(
            eventually { captions.coverReason == EngineUnavailability.Kind.HomeServerRejected },
            "still covering for ${captions.coverReason} ${captions.coverDetail}",
        )
        assertEquals("pairing code refused bad_token", captions.coverDetail)
        server.availability = EngineAvailability.Available
        delay(2_000.milliseconds)
        assertTrue(captions.isCoveringForCloud)
        assertEquals(TranscriptionEngineKind.WhisperKit, captions.activeEngineKind)
        assertEquals(PipelinePhase.Listening, captions.phase)
        captions.stop()
    }

    @Test
    fun `captions stopped over a code that would not open say so plainly, not to check the computer or pair again`() {
        val unopened = EngineUnavailability.homeServerUnreachable(HomeServer.CODE_NOT_OPENED)
        val cause = StoppedCaptionsNotice.Cause.Failed(failure(unopened))
        assertEquals(NoticeAction.OpenToContinue, StoppedCaptionsNotice.action(cause))
        Localization.withLanguage(UILanguage.English) {
            val body = StoppedCaptionsNotice.content(cause).body
            assertEquals("The phone couldn’t open its saved pairing code. If this keeps happening, restart the phone. Open Ozen to continue.", body)
        }
    }
}
