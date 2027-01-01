package com.arbelonson.ozen.core

import java.io.File
import java.text.Bidi
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class CaptionLayoutSharedCasesTest {
    @Test
    fun groupedCodeReadsInSpokenOrder() {
        fun visualDigits(text: String): String {
            val bidi = Bidi(text, Bidi.DIRECTION_RIGHT_TO_LEFT)
            val levels = ByteArray(text.length) { bidi.getLevelAt(it).toByte() }
            val characters = text.toList().toTypedArray()
            Bidi.reorderVisually(levels, 0, characters, 0, characters.size)
            return characters.filter { it.isDigit() }.joinToString("")
        }
        val line = "קוד 12 34 56 עבור Zoom"
        assertEquals("563412", visualDigits(line))
        assertEquals("123456", visualDigits(CaptionLayout.displayText(line, "he")))
        assertEquals("123456", visualDigits(CaptionLayout.copiedText(line)))
        val subtitles = TranscriptFormats.srt(listOf(TranscribedLine(1.0, 2.0, line)), "he")
        assertEquals("123456", visualDigits(subtitles.lines()[2]))
    }

    private fun perLanguage(element: JsonElement): List<Pair<String, JsonElement>> =
        element.jsonObject.flatMap { (key, value) -> key.split(",").map { it to value } }

    @Test
    fun `every case in the shared table gives the same answer on this platform`() {
        val file = File(System.getProperty("ozen.fixtures"), "logic/caption-layout.json")
        val cases = Json.parseToJsonElement(file.readText(Charsets.UTF_8)).jsonObject.getValue("cases").jsonArray
        val failures = mutableListOf<String>()
        fun check(label: String, expected: Any, actual: Any) {
            if (expected != actual) failures += "$label: table $expected, Kotlin $actual"
        }
        for (element in cases) {
            val item = element.jsonObject
            val kind = item.getValue("kind").jsonPrimitive.content
            val input = item.getValue("input").jsonPrimitive.content
            val expected = item["android"] ?: item.getValue("expected")
            when (kind) {
                "readableText" -> check("$kind \"$input\"", expected.jsonPrimitive.content, CaptionLayout.readableText(input))
                "copiedText" -> check("$kind \"$input\"", expected.jsonPrimitive.content, CaptionLayout.copiedText(input))
                "displayText" -> perLanguage(expected).forEach { (language, value) ->
                    check("$kind $language \"$input\"", value.jsonPrimitive.content, CaptionLayout.displayText(input, language))
                }
                "directed" -> perLanguage(expected).forEach { (language, value) ->
                    check("$kind $language \"$input\"", value.jsonPrimitive.content, CaptionLayout.directed(input, language))
                }
                "readsRightToLeft" -> perLanguage(expected).forEach { (language, value) ->
                    check("$kind $language \"$input\"", value.jsonPrimitive.boolean, CaptionLayout.readsRightToLeft(input, language))
                }
                else -> failures += "bad case: $kind"
            }
        }
        assertTrue(cases.size > 500)
        assertEquals(emptyList(), failures, failures.joinToString("\n"))
    }
}
