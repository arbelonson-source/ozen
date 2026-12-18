package com.arbelonson.ozen.core

import java.io.File
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class LocalizationPhrasesSharedCasesTest {
    private val table: JsonObject =
        Json.parseToJsonElement(File(System.getProperty("ozen.fixtures"), "logic/localization-phrases.json").readText(Charsets.UTF_8)).jsonObject
    private val languages = table.getValue("languages").jsonArray.map { name -> UILanguage.entries.first { it.rawValue == name.jsonPrimitive.content } }

    private val failures = mutableListOf<String>()

    private fun <T> same(expected: T, actual: T, note: String) {
        if (expected != actual) failures += "$note: expected $expected, was $actual"
    }

    private fun done() = assertEquals(emptyList<String>(), failures, failures.joinToString("\n"))

    private fun rows(key: String) = table.getValue(key).jsonArray.map { it.jsonObject }

    private fun JsonObject.answer(key: String, language: UILanguage): String =
        (this["android"]?.jsonObject?.get(key)?.jsonObject ?: getValue(key).jsonObject).getValue(language.rawValue).jsonPrimitive.content

    @Test
    fun `the fixture lists every app language exactly once`() {
        val listed = table.getValue("languages").jsonArray.map { it.jsonPrimitive.content }
        assertEquals(UILanguage.entries.map { it.rawValue }.sorted(), listed.sorted())
    }

    @Test
    fun `every count falls in the same plural category in every language on this platform`() {
        val rows = rows("plurals")
        assertTrue(rows.size > 30)
        for (row in rows) {
            val count = row.getValue("count").jsonPrimitive.int
            for (language in languages) {
                same(row.answer("categories", language), pluralCategory(count, language).name.lowercase(), "$count in ${language.rawValue}")
            }
        }
        done()
    }

    @Test
    fun `a time ago reads the same in every language on this platform`() {
        val rows = rows("ago")
        assertTrue(rows.size > 20)
        for (row in rows) {
            val minutes = row.getValue("minutes").jsonPrimitive.int
            for (language in languages) {
                same(row.answer("expected", language), Localization.withLanguage(language) { HebrewTime.minutesAgo(minutes) }, "$minutes minutes in ${language.rawValue}")
            }
        }
        done()
    }

    @Test
    fun `the phone's language tags pick the same app language on this platform`() {
        val rows = rows("resolve")
        assertTrue(rows.size > 30)
        for (row in rows) {
            val app = AppLanguage.fromRawValue(row.getValue("app").jsonPrimitive.content)!!
            val expected = row["android"]?.jsonObject?.get("expected") ?: row.getValue("expected")
            val preferred = row.getValue("preferred").jsonArray.map { it.jsonPrimitive.content }
            same(expected.jsonPrimitive.content, app.resolved(preferred).rawValue, row.getValue("note").jsonPrimitive.content)
        }
        done()
    }

    @Test
    fun `a phrase gives the same text in every language, with its values put in, on this platform`() {
        val rows = rows("tr")
        assertTrue(rows.size > 20)
        for (row in rows) {
            val hebrew = row.getValue("hebrew").jsonPrimitive.content
            val english = row.getValue("english").jsonPrimitive.content
            val args = row["args"].let { if (it == null || it is JsonNull) null else (it as JsonArray).map { arg -> arg.jsonPrimitive.content } }
            for (language in languages) {
                val text = if (args != null) tr(hebrew, english, args, language) else tr(hebrew, english, language)
                same(row.answer("expected", language), text, "$english in ${language.rawValue}")
            }
        }
        done()
    }
}
