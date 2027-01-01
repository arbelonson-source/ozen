package com.arbelonson.ozen.core

import java.io.File
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import java.io.IOException
import kotlin.coroutines.cancellation.CancellationException
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertTrue
import kotlinx.coroutines.runBlocking

class CloudKeyCheckTest {
    private fun cases(group: String) = Json.parseToJsonElement(
        File(System.getProperty("ozen.fixtures"), "logic/cloud-checks.json").readText(),
    ).jsonObject.getValue(group).jsonArray.map { it.jsonObject }

    @Test
    fun listingPermission() {
        val results = mapOf("rejected" to CloudKeyCheck.Rejected, "unreachable" to CloudKeyCheck.Unreachable)
        for (row in cases("listing")) {
            for (provider in listOf(CloudProvider.OpenAI, CloudProvider.Groq)) {
                val actual = check(provider, status(row.getValue("status").jsonPrimitive.int))
                assertEquals(results.getValue(row.getValue("expect").jsonPrimitive.content), actual, provider.rawValue)
            }
        }
    }

    @Test
    fun sameCloseCodeDifferentReasons() {
        val results = mapOf("credit" to CloudSpeechError.OutOfCredit, "key" to CloudSpeechError.KeyRejected, "busy" to CloudSpeechError.RateLimited)
        for (row in cases("close1008")) {
            val reason = row.getValue("reason").jsonPrimitive.content
            assertEquals(results.getValue(row.getValue("expect").jsonPrimitive.content), AssemblyAISpeech.failure(1008, reason), reason)
        }
    }

    @Test
    fun `only a key the service turned down, or one without credit, counts as refused`() {
        assertEquals(setOf(CloudKeyCheck.Rejected, CloudKeyCheck.NoCredit), CloudKeyCheck.entries.filter { it.refusesKey }.toSet())
    }

    @Test
    fun `each service's key page is the one the cloud services guide gives`() {
        val root = File(System.getProperty("ozen.fixtures")).parentFile.parentFile
        val guide = File(root, "docs/cloud-services.md").readText(Charsets.UTF_8)
        for (service in CloudProvider.entries) {
            assertTrue(service.keyPage.startsWith("https://") && service.keyPage in guide, "${service.displayName}: ${service.keyPage}")
        }
    }

    @Test
    fun `a pasted key keeps its contents but loses direction marks before the check`() = runBlocking<Unit> {
        for (service in CloudProvider.entries) {
            val http = FakeCloudHTTP(keyChecks = listOf(status(401)))
            CloudKeyCheck.result(service, "\u2067 \tTe\u200Bst+\u2060\uFEFF9/\u200F_-\u061C.=\u202A~:Z\u202C \n\u2069", http)
            assertTrue(http.requests == listOf(service.keyCheckRequest("Test+9/_-.=~:Z")))
        }
    }

    @Test
    fun `a key with only direction marks and whitespace makes no request`() = runBlocking<Unit> {
        val http = FakeCloudHTTP(keyChecks = listOf(status(200)))
        assertEquals(CloudKeyCheck.Rejected, CloudKeyCheck.result(CloudProvider.entries.first(), "\u200F \u200B\u2060\uDB40\uDC01\uFEFF\u2066\u2069", http))
        assertTrue(http.requests.isEmpty())
    }

    private fun check(provider: CloudProvider, answer: FakeCloudHTTP.Answer): CloudKeyCheck =
        runBlocking { CloudKeyCheck.result(provider, "fake-key", FakeCloudHTTP(keyChecks = listOf(answer))) }

    private fun status(code: Int, body: String = "{}") = FakeCloudHTTP.Answer.Status(code, body)

    @Test
    fun `a key the service accepts is accepted`() {
        assertEquals(CloudKeyCheck.Accepted, check(CloudProvider.Deepgram, status(200)))
        assertEquals(CloudKeyCheck.Accepted, check(CloudProvider.OpenRouter, status(200, """{"data":{"limit":3,"limit_remaining":2.5}}""")))
    }

    @Test
    fun `an accepted key on an account with nothing left is no credit`() {
        assertEquals(CloudKeyCheck.NoCredit, check(CloudProvider.OpenRouter, status(200, """{"data":{"limit":3,"limit_remaining":0}}""")))
    }

    @Test
    fun `401 and 403 mean the key is rejected`() {
        assertEquals(CloudKeyCheck.Rejected, check(CloudProvider.Deepgram, status(401)))
        assertEquals(CloudKeyCheck.Rejected, check(CloudProvider.Deepgram, status(403)))
    }

    @Test
    fun `an out of credit answer is no credit`() {
        assertEquals(CloudKeyCheck.NoCredit, check(CloudProvider.Deepgram, status(402)))
    }

    @Test
    fun `a busy or broken service is unreachable`() {
        assertEquals(CloudKeyCheck.Unreachable, check(CloudProvider.Deepgram, status(429)))
        assertEquals(CloudKeyCheck.Unreachable, check(CloudProvider.Deepgram, status(500)))
        assertEquals(CloudKeyCheck.Unreachable, check(CloudProvider.Deepgram, status(503)))
    }

    @Test
    fun `no connection is unreachable`() {
        assertEquals(CloudKeyCheck.Unreachable, check(CloudProvider.Deepgram, FakeCloudHTTP.Answer.Offline))
        val broken = CloudHTTP { throw IOException("reset") }
        assertEquals(CloudKeyCheck.Unreachable, runBlocking { CloudKeyCheck.result(CloudProvider.Soniox, "k", broken) })
    }

    @Test
    fun `cancelling the check is not hidden as unreachable`() {
        val cancelled = CloudHTTP { throw CancellationException("stopped") }
        assertFailsWith<CancellationException> { runBlocking { CloudKeyCheck.result(CloudProvider.Deepgram, "k", cancelled) } }
    }

    @Test
    fun `the request carries the key to the chosen service`() {
        val http = FakeCloudHTTP(keyChecks = listOf(status(200)))
        runBlocking { CloudKeyCheck.result(CloudProvider.Deepgram, "fake-key", http) }
        assertEquals(listOf(CloudProvider.Deepgram.keyCheckRequest("fake-key")), http.requests)
    }
}
