package com.arbelonson.ozen.core

import java.net.URI
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest

class HomeQuestionTest {
    @Test fun captionsWhileDeciding() = runTest { checkQuestion(true, true) }
    @Test fun waitingWithoutDownload() = runTest { checkQuestion(false, true) }
    @Test fun declineKeepsPhone() = runTest { checkQuestion(true, false) }
    @Test fun declineWithoutDownload() = runTest { checkQuestion(false, false) }

    @Test fun unreachableAfterApproval() = runTest { checkQuestion(false, true, offline = true) }
    @Test fun phoneWhileUnreachableAfterApproval() = runTest { checkQuestion(true, true, offline = true) }

    private suspend fun TestScope.checkQuestion(installed: Boolean, accept: Boolean, offline: Boolean = false) {
        val decision = CompletableDeferred<Boolean>()
        val asked = CompletableDeferred<Unit>()
        var opened = false
        val base = object : HomeServerConnecting {
            override suspend fun open(url: URI): HomeServerSocket {
                opened = true
                if (offline) throw java.io.IOException("offline")
                return ScriptedSocket(SCRIPTED_READY)
            }
        }
        val connection = HomeConnection(base, { null }, { asked.complete(Unit); decision.await() }, { _, _ -> false }, approved = { decision.isCompleted && accept })
        val settings = AppSettings.default
        settings.engine = TranscriptionEngineKind.HomeServer
        settings.homeServerAddress = "desktop.local"
        val home = HomeServerEngine(settings.homeServerAddress, { "example" }, connection)
        val phone = FakeEngine(kind = TranscriptionEngineKind.WhisperKit)
        if (!installed) phone.pendingDownload = 400
        val captions = captionPipeline(FakeAudioCapturer(), { if (it.engine == settings.engine) home else phone })
        fun reason() = captions.coverDetail ?: (captions.phase as? PipelinePhase.Failed)?.reason?.engineUnavailability?.detail
        val starting = launch { captions.start(settings) }
        try {
            assertTrue(eventually { asked.isCompleted })
            assertTrue(!opened)
            assertTrue(eventually { starting.isCompleted && reason() == "waiting for home connection approval" })
            assertEquals(installed, captions.phase.isListening)
            if (installed) assertEquals(TranscriptionEngineKind.WhisperKit, captions.activeEngineKind)
            decision.complete(accept)
            if (offline) {
                assertTrue(eventually { opened && reason()?.contains("offline") == true })
                assertEquals(installed, captions.phase.isListening)
            } else if (accept) {
                assertTrue(eventually { opened && captions.phase.isListening && captions.activeEngineKind == settings.engine })
            } else {
                assertTrue(eventually { reason() == "unencrypted home connection declined" })
                assertEquals(installed, captions.phase.isListening)
                assertTrue(!opened)
            }
        } finally {
            decision.complete(false)
            captions.stop()
            starting.cancel()
        }
    }

    @Test fun connectionCheckExplainsDecline() = runTest {
        val base = object : HomeServerConnecting {
            override suspend fun open(url: URI): HomeServerSocket = error("unexpected connection")
        }
        val connection = HomeConnection(base, { null }, { false }, { _, _ -> false })
        val home = HomeServerEngine("desktop.local", { "example" }, connection)
        val result = home.checkAvailability("en")
        assertEquals("unencrypted home connection declined", result.unavailability?.detail)
        assertEquals(HomeServerCheck.Declined, HomeServerCheck.of(result, 0.0))
        assertEquals(HomeServer.declinedText(), HomeServer.rejectionTitle(result.unavailability?.detail))
    }
}
