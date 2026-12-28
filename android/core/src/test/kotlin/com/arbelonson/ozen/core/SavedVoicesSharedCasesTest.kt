package com.arbelonson.ozen.core

import java.io.File
import java.nio.file.Files
import java.nio.file.attribute.PosixFilePermissions
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class SavedVoicesSharedCasesTest {
    private val table: JsonObject =
        Json.parseToJsonElement(File(System.getProperty("ozen.fixtures"), "logic/saved-voices.json").readText(Charsets.UTF_8)).jsonObject

    private fun apply(steps: JsonArray, settings: AppSettings) {
        for (step in steps.map { step -> step.jsonArray.map { it.jsonPrimitive.content } }) {
            val voices = settings.speakerProfiles
            when (step[0]) {
                "save" -> settings.languageCode = "en"
                "hide", "show" -> settings.speakerProfiles = voices.map { if (it.name == step[1]) it.copy(hidden = step[0] == "hide") else it }
                "rename" -> settings.speakerProfiles = voices.map { if (it.name == step[1]) it.copy(name = step[2]) else it }
                "delete" -> settings.speakerProfiles = voices.filter { it.name != step[1] }
                "newPrint" -> settings.speakerProfiles = voices + SpeakerProfile.another(step[1], floatArrayOf(0.5f, 0.5f), voices)
                else -> error("no such step ${step[0]}")
            }
        }
    }

    @Test
    fun `a saved voice and the choice not to caption the person outlive old files, newer files, a rename, a merge, a delete and a second recording`() {
        val cases = table.getValue("cases").jsonArray.map { it.jsonObject }
        val failures = mutableListOf<String>()
        for (item in cases) {
            val note = item.getValue("note").jsonPrimitive.content
            val dir = Files.createTempDirectory("ozen-saved-voices").toFile()
            val file = File(dir, "ozen-settings.json")
            file.writeText(JsonObject(mapOf("speakerProfiles" to item.getValue("file"))).toString(), Charsets.UTF_8)
            val store = SettingsStore(file)
            val locked = "locked" in item
            if (locked) Files.setPosixFilePermissions(file.toPath(), emptySet())
            val settings = store.load()
            if (locked) {
                if (settings.speakerProfiles.isNotEmpty()) failures += "$note: the file was read though locked"
                Files.setPosixFilePermissions(file.toPath(), PosixFilePermissions.fromString("rw-------"))
            }
            apply(item.getValue("ops").jsonArray, settings)
            store.save(settings)
            item["then"]?.jsonArray?.let {
                apply(it, settings)
                store.save(settings)
            }
            val wanted = item.getValue("prints").jsonArray.map { it.jsonArray[0].jsonPrimitive.content to it.jsonArray[1].jsonPrimitive.boolean }
            val hiddenPeople = item.getValue("hiddenPeople").jsonArray.map { it.jsonPrimitive.content }
            for (round in listOf("first save", "second save")) {
                val voices = Json.parseToJsonElement(file.readText(Charsets.UTF_8)).jsonObject.getValue("speakerProfiles").jsonArray.map { it.jsonObject }
                val written = voices.map { it.getValue("name").jsonPrimitive.content to (it["hidden"]?.toString() ?: "absent") }
                val wantedText = wanted.map { (name, hidden) -> name to if (hidden) "true" else "absent" }
                if (written != wantedText) failures += "$note ($round): written $written, table $wantedText"
                val again = SettingsStore(file)
                val loaded = again.load()
                val people = SavedSpeaker.grouping(loaded.speakerProfiles).filter { it.isHidden }.map { it.name }
                if (people != hiddenPeople) failures += "$note ($round): people not captioned $people, table $hiddenPeople"
                again.save(loaded)
            }
            dir.deleteRecursively()
        }
        assertTrue(cases.size >= 25)
        assertEquals(emptyList(), failures, failures.joinToString("\n"))
    }
}
