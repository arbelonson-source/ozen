package com.arbelonson.ozen.core

import java.io.File
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

class HelperContactTest {
    private val table: JsonObject =
        Json.parseToJsonElement(File(System.getProperty("ozen.fixtures"), "logic/helper-contact.json").readText(Charsets.UTF_8)).jsonObject

    private fun rows(name: String): JsonArray = table.getValue(name).jsonArray

    private fun JsonObject.text(key: String): String? = getValue(key).jsonPrimitive.contentOrNull

    @Test
    fun `a phone number is taken however it is typed, and anything else is not one`() {
        for (row in rows("numbers").map { it.jsonObject }) {
            assertEquals(row.text("number"), HelperContact.dialable(row.text("typed")!!), row.text("typed"))
        }
    }

    @Test
    fun `only the problems that call for help offer to write the message`() = Localization.withLanguage(UILanguage.English) {
        for (row in rows("problems").map { it.jsonObject }) {
            val kind = EngineUnavailability.Kind.entries.single { it.rawValue == row.text("kind") }
            assertEquals(row.text("says"), HelperContact.problem(EngineUnavailability(kind, row.text("detail")!!)), "$kind")
        }
        assertNull(HelperContact.problem(null))
        assertEquals("The address or code is missing", HelperContact.problem(EngineUnavailability(EngineUnavailability.Kind.HomeServerUnreachable, HomeServer.NO_ADDRESS)))
        assertEquals("The language model isn’t on this phone yet", HelperContact.problem(EngineUnavailability(EngineUnavailability.Kind.ModelNotOnDevice, "")))
    }

    @Test
    fun `the button opens a message to that number with the problem in it, and there is none without a number`() {
        Localization.withLanguage(UILanguage.English) {
            assertEquals(
                "sms:0501234567?body=Can%20you%20help%20me%20with%20Ozen%20on%20my%20phone%3F%20It%20says%3A%2050%25%20%26%20more%3F",
                HelperContact.messageUrl("050-123 4567", "50% & more?"),
            )
            assertNull(HelperContact.messageUrl("", "x"))
        }
    }

    @Test
    fun `the number is kept with the settings, and a file from before it has none`() {
        val settings = AppSettings.default.copy()
        settings.helperPhone = "050-123-4567"
        kotlin.test.assertFalse(settings.toString().contains(settings.helperPhone))
        assertEquals("050-123-4567", AppSettings.fromJson(settings.toJson()).helperPhone)
        assertEquals("", AppSettings.fromJson("{}").helperPhone)
    }
}
