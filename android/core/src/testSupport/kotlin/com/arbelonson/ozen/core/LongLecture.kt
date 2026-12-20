package com.arbelonson.ozen.core

import java.io.File
import java.util.UUID
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive

class LongLecture private constructor(private val recipe: kotlinx.serialization.json.JsonObject) {
    val lines = recipe.getValue("lines").jsonPrimitive.int
    val startedAt = recipe.getValue("startedAt").jsonPrimitive.int.toDouble()
    val spanSeconds = recipe.getValue("spanSeconds").jsonPrimitive.int
    private val markers = recipe.getValue("markers").jsonObject
    val nearEndWord = marker("nearEndWord")
    val hebrewNearEndWord = marker("hebrewNearEndWord")
    val absentWord = marker("absentWord")
    val commonWord = marker("commonWord")
    val nearEndLine = markers.getValue("nearEndLine").jsonPrimitive.int
    val expectedCharacters = recipe.getValue("expected").jsonObject["characters"]?.jsonPrimitive?.int
    val expectedWords = recipe.getValue("expected").jsonObject["words"]?.jsonPrimitive?.int

    private fun marker(name: String) = markers.getValue(name).jsonPrimitive.content

    private fun words(name: String) = recipe.getValue(name).jsonArray.map { it.jsonPrimitive.content }

    fun record(lines: Int = this.lines): TranscriptSessionRecord {
        var state = recipe.getValue("seed").jsonPrimitive.int.toLong()
        fun draw(): Int {
            state = state * 6364136223846793005L + 1442695040888963407L
            return (state ushr 33).toInt()
        }
        val speakers = recipe.getValue("speakers").jsonArray.map { it.jsonObject }
        val vocabulary = mapOf("he" to words("hebrewWords"), "en" to words("englishWords"))
        val numbers = words("numbers")
        var speaker = -1
        var turnLeft = 0
        val segments = (0 until lines).map { index ->
            if (turnLeft == 0) {
                speaker = (speaker + 1) % speakers.size
                turnLeft = 1 + draw() % 4
            }
            turnLeft -= 1
            val who = speakers[speaker]
            val own = who.getValue("language").jsonPrimitive.content
            val language = if (draw() % 5 == 0) vocabulary.keys.first { it != own } else own
            var count = 5 + draw() % 10
            if (draw() % 4 == 0) count += draw() % 12
            val said = ArrayList<String>()
            repeat(count) { said += vocabulary.getValue(language)[draw() % vocabulary.getValue(language).size] }
            if (draw() % 10 == 0) said += numbers[draw() % numbers.size]
            if (index == nearEndLine) said += nearEndWord
            if (index == markers.getValue("hebrewNearEndLine").jsonPrimitive.int) said += hebrewNearEndWord
            val mark = if (draw() % 8 == 0) "?" else "."
            val jitter = draw() % 2000
            SavedSegment(
                UUID(7, index.toLong()),
                said.joinToString(" ") + mark,
                who.getValue("name").jsonPrimitive.content,
                who.getValue("clusterID").jsonPrimitive.int,
                startedAt + (index.toLong() * spanSeconds * 1000 / this.lines + jitter) / 1000.0,
                true,
                confidence = 0.8f,
                languageCode = language,
            )
        }
        return TranscriptSessionRecord(
            id = UUID(7, 0xFFFF),
            startedAt = startedAt,
            endedAt = startedAt + spanSeconds,
            engine = TranscriptionEngineKind.HomeServer,
            modelVariant = "home server",
            inputName = null,
            segments = segments,
            languageCode = "he",
        )
    }

    companion object {
        fun load(fixtures: String = System.getProperty("ozen.fixtures")): LongLecture =
            parse(File(fixtures, "logic/long-lecture.json").readText(Charsets.UTF_8))

        fun parse(recipe: String): LongLecture = LongLecture(Json.parseToJsonElement(recipe).jsonObject)
    }
}
