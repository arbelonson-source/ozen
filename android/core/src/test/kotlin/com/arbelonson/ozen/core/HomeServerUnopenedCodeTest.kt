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
