package com.arbelonson.ozen.core

import java.io.File
import java.util.UUID
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.double
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class SilencePhraseGuardSharedCasesTest {
    @Test
    fun `every case in the shared table shows the same lines on this platform`() {
        val text = File(System.getProperty("ozen.fixtures"), "logic/silence-phrase-guard.json").readText(Charsets.UTF_8)
        val cases = Json.parseToJsonElement(text).jsonObject.getValue("cases").jsonArray.map { it.jsonObject }
        val failures = cases.mapNotNull { item ->
            val guardian = SilencePhraseGuard()
            guardian.setListedWords(item.getValue("names").jsonArray.map { it.jsonPrimitive.content })
            val ids = HashMap<String, UUID>()
            val lines = item.getValue("lines").jsonArray.map { it.jsonObject }
            val shown = lines.map { line ->
                val id = line["line"]?.let { ids.getOrPut(it.jsonPrimitive.content) { UUID.randomUUID() } } ?: UUID.randomUUID()
                val at = line.getValue("at").jsonPrimitive.double
                val token = TranscriptToken(
                    utteranceID = id,
                    text = line.getValue("text").jsonPrimitive.content,
                    isFinal = line["live"]?.jsonPrimitive?.boolean != true,
                    timestamp = at,
                    voicedChunks = line["voicedChunks"]?.jsonPrimitive?.int,
                )
                guardian.admits(token, at)
            }
            val wanted = lines.map { it.getValue("shown").jsonPrimitive.boolean }
            if (shown == wanted) null else "${item.getValue("what").jsonPrimitive.content}: table $wanted, Kotlin $shown"
        }
        assertTrue(cases.size > 12)
        assertEquals(emptyList(), failures, failures.joinToString("\n"))
    }
}
