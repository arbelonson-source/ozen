package com.arbelonson.ozen.core

import java.io.File
import java.nio.file.Files
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class SettingsUnknownValuesSharedCasesTest {
    private val table: JsonObject =
        Json.parseToJsonElement(File(System.getProperty("ozen.fixtures"), "logic/settings-unknown-values.json").readText(Charsets.UTF_8)).jsonObject

    private fun reads(settings: AppSettings): Map<String, String> = mapOf(
        "engine" to settings.engine.rawValue,
        "cloudProvider" to settings.cloudProvider.rawValue,
        "retention" to settings.historyRetention.rawValue,
    )

    private fun change(settings: AppSettings, key: String, raw: String) {
        when (key) {
            "languageCode" -> settings.languageCode = raw
            "retention" -> settings.historyRetention = HistoryRetention.entries.first { it.rawValue == raw }
            "engine" -> settings.engine = TranscriptionEngineKind.entries.first { it.rawValue == raw }
            "cloudProvider" -> settings.cloudProvider = CloudProvider.entries.first { it.rawValue == raw }
            else -> error("unknown change $key")
        }
    }

    @Test
    fun `a value this version can't read is written back until the person changes it`() {
        val cases = table.getValue("cases").jsonArray.map { it.jsonObject }
        val failures = mutableListOf<String>()
        for (item in cases) {
            val note = item.getValue("note").jsonPrimitive.content
            val dir = Files.createTempDirectory("ozen-unknown-values").toFile()
            val file = File(dir, "ozen-settings.json")
            file.writeText(item.getValue("file").toString(), Charsets.UTF_8)
            val store = SettingsStore(file)
            val settings = store.load()
            val wantedReads = item.getValue("reads").jsonObject.mapValues { it.value.jsonPrimitive.content }
            if (reads(settings) != wantedReads) failures += "$note: reads ${reads(settings)}"
            for (pair in item.getValue("changes").jsonArray) {
                val (key, raw) = pair.jsonArray.map { it.jsonPrimitive.content }
                change(settings, key, raw)
            }
            store.save(settings)
            val wanted = item.getValue("saved").jsonObject.mapValues { it.value.jsonPrimitive.content }
            for (round in listOf("first save", "second save")) {
                val written = Json.parseToJsonElement(file.readText(Charsets.UTF_8)).jsonObject
                for ((key, value) in wanted) {
                    val got = (written[key] as? JsonPrimitive)?.takeIf { it.isString }?.content
                    if (got != value) failures += "$note ($round): $key written as ${written[key]}, table says $value"
                }
                val again = SettingsStore(file)
                again.save(again.load())
            }
            dir.deleteRecursively()
        }
        assertTrue(cases.size >= 10)
        assertEquals(emptyList(), failures, failures.joinToString("\n"))
    }
}
