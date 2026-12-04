package com.arbelonson.ozen.core

import java.io.IOException
import java.net.SocketTimeoutException
import java.net.UnknownHostException
import java.security.cert.CertificateException
import javax.net.ssl.SSLHandshakeException
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue
import kotlinx.coroutines.test.runTest

class CloudSecureLinkTest {
    @Test
    fun `a failed secure handshake or an untrusted certificate is its own failure, other network errors stay as they were`() {
        assertEquals(CloudSpeechError.SecureLinkFailed, CloudSpeechError.classifying(SSLHandshakeException("handshake failed")))
        assertEquals(CloudSpeechError.SecureLinkFailed, CloudSpeechError.classifying(IOException("wrapped", SSLHandshakeException("x", CertificateException("untrusted")))))
        assertEquals(CloudSpeechError.TimedOut, CloudSpeechError.classifying(SocketTimeoutException()))
        assertEquals(CloudSpeechError.Offline, CloudSpeechError.classifying(UnknownHostException()))
        assertEquals(CloudSpeechError.Offline, CloudSpeechError.classifying(IOException("not connected")))
    }

    @Test
    fun `it still lets the phone's own model take over, and is told apart from a lost internet`() {
        val blocked = CloudSpeechError.SecureLinkFailed.unavailability
        assertEquals(EngineUnavailability.Kind.NoInternet, blocked.kind)
        assertTrue(blocked.cloudSecureLinkFailed)
        assertFalse(blocked.cloudTimedOut)
        assertFalse(CloudSpeechError.Offline.unavailability.cloudSecureLinkFailed)
        assertFalse(CloudSpeechError.SecureLinkFailed.needsPerson)
    }

    @Test
    fun `a key check that fails on the secure handshake says so`() = runTest {
        val engine = CloudSpeechEngine(http = { throw SSLHandshakeException("handshake failed") }, apiKey = { "sk-test" })
        val result = engine.prepare("he") {}
        assertTrue((result as EngineAvailability.Unavailable).why.cloudSecureLinkFailed)
    }

    @Test
    fun `the stopped-captions text names the secure connection instead of the internet`() {
        val blocked = PipelineFailure(PipelineFailure.Kind.EngineUnavailable, "", CloudSpeechError.SecureLinkFailed.unavailability)
        Localization.withLanguage(UILanguage.English) {
            val body = StoppedCaptionsNotice.content(StoppedCaptionsNotice.Cause.Failed(blocked)).body
            assertTrue(body.contains("secure connection"))
            assertFalse(body.contains("no internet"))
        }
    }
}
