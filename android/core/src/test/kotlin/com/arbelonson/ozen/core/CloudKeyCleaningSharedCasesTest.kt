package com.arbelonson.ozen.core

import java.io.File
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class CloudKeyCleaningSharedCasesTest {
    private val rows = Json.parseToJsonElement(File(System.getProperty("ozen.fixtures"), "logic/cloud-key-cleaning.json").readText(Charsets.UTF_8))
        .jsonObject.getValue("cases").jsonArray.map { it.jsonObject }

    @Test
    fun `a pasted key is cleaned the same way on both phones`() {
        assertTrue(rows.size > 10)
        val failed = rows.filter {
            CloudKeyCheck.cleanedKey(it.getValue("pasted").jsonPrimitive.content) != it.getValue("key").jsonPrimitive.contentOrNull
        }.map { it.getValue("note").jsonPrimitive.content }
        assertEquals(emptyList<String>(), failed)
    }

    @Test
    fun `the check sends the cleaned key`() = runBlocking<Unit> {
        for (service in CloudProvider.entries) {
            val http = FakeCloudHTTP()
            CloudKeyCheck.result(service, "Demo-\u00a0Ab\u00019", http)
            assertEquals(listOf(service.keyCheckRequest("Demo-Ab9")), http.requests)
        }
    }
}
