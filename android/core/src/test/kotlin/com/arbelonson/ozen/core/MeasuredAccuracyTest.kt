package com.arbelonson.ozen.core

import java.io.File
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertTrue
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.double
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive

class MeasuredAccuracyTest {
    private val fixtures = File(System.getProperty("ozen.fixtures"))
    private val byHand = MeasuredAccuracy(emptyList())
    private val speeds = listOf(null, 5.0, 20.0, 30.0, 60.0, 100.0, 200.0, 335.0, 400.0, 700.0, 1000.0, 5_000.0)
    private val memories = listOf(null, 1_500_000_000L, 2_800_000_000L, 3_600_000_000L, 8_000_000_000L)

    @Test
    fun `the table is the one the iPhone has too, and each number is in the document it cites`() {
        val shared = Json.parseToJsonElement(File(fixtures, "logic/measured-words-wrong.json").readText(Charsets.UTF_8))
            .jsonObject.getValue("measured").jsonArray.map { element ->
                val row = element.jsonObject
                MeasuredModel(
                    UILanguage.entries.first { it.rawValue == row.getValue("language").jsonPrimitive.content },
                    row.getValue("model").jsonPrimitive.content,
                    row.getValue("wordsWrong").jsonPrimitive.double,
                    row.getValue("source").jsonPrimitive.content,
                )
            }
        assertEquals(shared, MeasuredAccuracy.phones.entries)
        val root = fixtures.parentFile.parentFile
        for (entry in shared) {
            assertTrue("${entry.wordsWrong}%" in File(root, entry.source).readText(Charsets.UTF_8), "$entry")
        }
    }

    @Test
    fun `on today's measurements no phone is recommended a different model than by the hand-set ranks`() {
        for (language in UILanguage.entries) {
            for (speed in speeds) {
                for (memory in memories) {
                    assertEquals(
                        PhoneModelEstimate.recommend(language, speed, memory, byHand).variant,
                        PhoneModelEstimate.recommend(language, speed, memory).variant,
                        "$language at $speed with $memory",
                    )
                }
            }
        }
    }

    @Test
    fun `a model measured clearly better than a higher ranked one is recommended`() {
        val measured = MeasuredAccuracy(
            listOf(
                MeasuredModel(UILanguage.English, "turbo", 20.0, "test"),
                MeasuredModel(UILanguage.English, "small", 10.0, "test"),
            ),
        )
        assertEquals("large-v3-v20240930_626MB", PhoneModelEstimate.recommend(UILanguage.English, 5_000.0, null, byHand).variant)
        assertEquals("small", PhoneModelEstimate.recommend(UILanguage.English, 5_000.0, null, measured).variant)
        assertEquals("small", PhoneModelEstimate.recommend(UILanguage.English, null, 8_000_000_000L, measured).variant)
        assertEquals("large-v3-v20240930_626MB", PhoneModelEstimate.recommend(UILanguage.French, 5_000.0, null, measured).variant)
    }

    @Test
    fun `a difference of a point or less keeps the lighter model, so ivrit ai's 22,4 does not replace Ozen's 22,8`() {
        assertNotNull(MeasuredAccuracy.phones.wordsWrong("ivrit-large-v3-turbo-8bit", UILanguage.Hebrew))
        assertEquals("ozen-turbo-hebrew-a3-8bit", PhoneModelEstimate.recommend(UILanguage.Hebrew, 5_000.0).variant)
        fun hebrew(ivrit: Double) = MeasuredAccuracy(
            listOf(
                MeasuredModel(UILanguage.Hebrew, "ozen-hebrew", 22.8, "test"),
                MeasuredModel(UILanguage.Hebrew, "ivrit-hebrew", ivrit, "test"),
            ),
        )
        assertEquals("ozen-turbo-hebrew-a3-8bit", PhoneModelEstimate.recommend(UILanguage.Hebrew, 5_000.0, null, hebrew(21.8)).variant)
        assertEquals("ivrit-large-v3-turbo-8bit", PhoneModelEstimate.recommend(UILanguage.Hebrew, 5_000.0, null, hebrew(21.7)).variant)
    }

    @Test
    fun `an unmeasured model ahead of the measured ones keeps its place`() {
        assertEquals(listOf("large-v3-v20240930_626MB"), listOf(
            MeasuredAccuracy.phones.best(listOf("large-v3-v20240930_626MB", "small"), UILanguage.Hebrew) { it },
        ))
    }
}
