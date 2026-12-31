package com.arbelonson.ozen.core

import java.io.File
import java.nio.file.Files
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlin.math.round
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class SettingsFilesSharedCasesTest {
    private val table: JsonObject =
        Json.parseToJsonElement(File(System.getProperty("ozen.fixtures"), "logic/settings-files.json").readText(Charsets.UTF_8)).jsonObject

    private fun rate(value: Float) = round(value.toDouble() * 10_000) / 10_000

    private fun seen(settings: AppSettings, setAside: Boolean): Map<String, Any> = mapOf(
        "engine" to settings.engine.rawValue,
        "languageCode" to settings.languageCode,
        "cloudProvider" to settings.cloudProvider.rawValue,
        "soundEnabled" to settings.soundAlerts.isEnabled,
        "soundMinimum" to settings.soundAlerts.minimumImportance.rawValue.toDouble(),
        "soundMuted" to settings.soundAlerts.mutedIdentifiers.sorted(),
        "soundSensitive" to settings.soundAlerts.sensitiveIdentifiers.sorted(),
        "keywords" to settings.keywordAlerts.map { listOf(it.id.toString(), it.phrase, it.isEnabled) },
        "quietHours" to listOf(settings.quietHours.isEnabled, settings.quietHours.startHour.toDouble(), settings.quietHours.endHour.toDouble()),
        "haptic" to settings.hapticOnSpeechResume,
        "notifyInBackground" to settings.notifyWhenInBackground,
        "onboarding" to settings.hasCompletedOnboarding,
        "saveHistory" to settings.saveHistory,
        "threshold" to rate(settings.speakerSimilarityThreshold),
        "speechRate" to rate(settings.speechRate),
        "retention" to settings.historyRetention.rawValue,
        "appLanguage" to settings.appLanguage.rawValue,
        "fontSize" to settings.display.fontSize,
        "theme" to settings.display.theme.rawValue,
        "setAside" to setAside,
        "flash" to settings.flashCameraLight,
    )

    private fun plain(element: JsonElement): Any? = when (element) {
        is JsonNull -> null
        is JsonArray -> element.map { plain(it) }
        is JsonObject -> element.mapValues { plain(it.value) }
        is JsonPrimitive -> if (element.isString) element.content else element.content.toBooleanStrictOrNull() ?: element.content.toDouble()
    }

    @Test
    fun `every settings file is read into the same settings on this platform`() {
        val defaults = table.getValue("defaults").jsonObject
        val cases = table.getValue("cases").jsonArray.map { it.jsonObject }
        val failures = mutableListOf<String>()
        for (item in cases) {
            val dir = Files.createTempDirectory("ozen-settings-files").toFile()
            val file = File(dir, "ozen-settings.json")
            file.writeText(item["raw"]?.jsonPrimitive?.content ?: item.getValue("file").toString(), Charsets.UTF_8)
            val store = SettingsStore(file)
            val got = seen(store.load(), store.damagedCopy.exists())
            if ((item["ios"] != null || item["android"] != null) && item["why"] == null) failures += "${item.getValue("note").jsonPrimitive.content}: phones differ, say why"
            val wanted = (defaults + (item["expect"]?.jsonObject ?: emptyMap()) + (item["android"]?.jsonObject ?: emptyMap()))
            for ((key, value) in wanted) {
                if (plain(value) != got[key]) failures += "${item.getValue("note").jsonPrimitive.content}: $key is ${got[key]}, table says ${plain(value)}"
            }
            dir.deleteRecursively()
        }
        assertTrue(cases.size > 50)
        assertEquals(emptyList(), failures, failures.joinToString("\n"))
    }
}
