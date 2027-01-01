package com.arbelonson.ozen.core

import java.io.File
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive

class HighContrastButtonsTest {
    @Test
    fun sharedCasesAndBackup() {
        val file = File(System.getProperty("ozen.fixtures"), "logic/high-contrast-buttons.json")
        val cases = Json.parseToJsonElement(file.readText()).jsonArray
        assertTrue(cases.size >= 7)
        for (item in cases) {
            val row = item.jsonObject
            fun flag(key: String) = row.getValue(key).jsonPrimitive.boolean
            val display = DisplayPreferences.fromElement(row.getValue("display"))
            assertEquals(flag("saved"), display.highContrastButtons)
            assertEquals(flag("effective"), display.usesHighContrastButtons(flag("system")))
            assertFalse(display.colorEachSpeaker)
            val settings = AppSettings.default
            settings.display = display.copy(colorEachSpeaker = true)
            assertEquals(settings.display, AppSettings.fromJson(settings.toJson()).display)
        }
    }
}
