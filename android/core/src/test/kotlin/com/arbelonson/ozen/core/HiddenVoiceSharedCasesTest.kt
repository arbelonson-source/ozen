package com.arbelonson.ozen.core

import java.io.File
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.double
import kotlinx.serialization.json.float
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class HiddenVoiceSharedCasesTest {
    private val table: JsonObject =
        Json.parseToJsonElement(File(System.getProperty("ozen.fixtures"), "logic/hidden-voice.json").readText(Charsets.UTF_8)).jsonObject

    private fun cases(key: String) = table.getValue(key).jsonArray.map { it.jsonObject }

    private fun vector(value: JsonElement) = (value as JsonArray).let { list -> FloatArray(list.size) { list[it].jsonPrimitive.float } }

    private fun score(value: JsonElement?): Float? = when {
        value == null || value is JsonNull -> null
        value.jsonPrimitive.isString -> Float.NaN
        else -> value.jsonPrimitive.float
    }

    private fun prints(item: JsonObject) = item.getValue("saved").jsonArray.map { it.jsonObject }.map {
        SpeakerProfile(name = it.getValue("name").jsonPrimitive.content, embedding = vector(it.getValue("v")), hidden = it.getValue("hidden").jsonPrimitive.boolean)
    }

    @Test
    fun `both phones hold the same numbers`() {
        val bar = table.getValue("bar").jsonObject
        assertEquals(bar.getValue("hidden").jsonPrimitive.float, HiddenVoice.HIDDEN_FROM)
        assertEquals(bar.getValue("lead").jsonPrimitive.float, HiddenVoice.LEAD)
        assertEquals(bar.getValue("someoneElse").jsonPrimitive.float, HiddenVoice.SOMEONE_ELSE_BELOW)
        assertEquals(bar.getValue("windowsInARow").jsonPrimitive.int, HiddenVoice.WINDOWS_IN_A_ROW)
        assertEquals(bar.getValue("longestWait").jsonPrimitive.double, HiddenVoice.LONGEST_WAIT)
    }

    @Test
    fun `a window is the hidden person's only against their saved prints and with a clear lead`() {
        val failures = mutableListOf<String>()
        val cases = cases("windows")
        for (item in cases) {
            val note = item.getValue("note").jsonPrimitive.content
            val saved = prints(item)
            val unnamed = item["unnamed"]?.jsonArray.orEmpty().map(::vector)
            val window = vector(item.getValue("window"))
            val answer = HiddenVoice.window(window, saved, unnamed).key
            val expect = item.getValue("expect").jsonPrimitive.content
            if (answer != expect) failures += "$note: table $expect, Kotlin $answer"
            val named = item["named"]?.jsonPrimitive?.content ?: continue
            val clusterer = EmbeddingClusterer(0.45f)
            for (profile in saved) clusterer.enroll(profile.name, profile.embedding)
            val id = clusterer.assign(window)
            val name = clusterer.clusters.firstOrNull { it.id == id }?.name
            if (name != named) failures += "$note: the name on the line today, table $named, Kotlin $name"
        }
        assertTrue(failures.isEmpty(), failures.joinToString("\n"))
        assertTrue(cases.size >= 21)
    }

    @Test
    fun `the same answer from the two scores`() {
        val failures = mutableListOf<String>()
        val cases = cases("scores")
        for (item in cases) {
            val answer = HiddenVoice.window(score(item["hidden"])!!, score(item["other"])).key
            val expect = item.getValue("expect").jsonPrimitive.content
            if (answer != expect) failures += "${item.getValue("note").jsonPrimitive.content}: table $expect, Kotlin $answer"
        }
        assertTrue(failures.isEmpty(), failures.joinToString("\n"))
        assertTrue(cases.size >= 12)
    }

    @Test
    fun `a line is hidden only after two clear windows in a row and never once someone else was heard`() {
        val failures = mutableListOf<String>()
        val cases = cases("lines")
        for (item in cases) {
            val windows = item.getValue("windows").jsonArray.map { key -> HiddenVoice.Window.entries.first { it.key == key.jsonPrimitive.content } }
            val answer = HiddenVoice.line(windows, item.getValue("ended").jsonPrimitive.boolean, item.getValue("waited").jsonPrimitive.double).key
            val expect = item.getValue("expect").jsonPrimitive.content
            if (answer != expect) failures += "${item.getValue("note").jsonPrimitive.content}: table $expect, Kotlin $answer"
        }
        assertTrue(failures.isEmpty(), failures.joinToString("\n"))
        assertTrue(cases.size >= 23)
    }
}
