package com.arbelonson.ozen.core

import java.io.File
import java.nio.file.Files
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.double
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.long
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class RecentAudioSharedCasesTest {
    private val table: JsonObject =
        Json.parseToJsonElement(File(System.getProperty("ozen.fixtures"), "logic/recent-audio.json").readText(Charsets.UTF_8)).jsonObject

    private val failures = mutableListOf<String>()

    private fun <T> same(expected: T, actual: T, note: String) {
        if (expected != actual) failures += "$note: expected $expected, was $actual"
    }

    private fun done() = assertEquals(emptyList<String>(), failures, failures.joinToString("\n"))

    private fun rows(key: String) = table.getValue(key).jsonArray.map { it.jsonObject }

    private fun samples(values: JsonArray): List<Float> = values.map {
        val primitive = it.jsonPrimitive
        if (primitive.isString) {
            when (primitive.content) {
                "nan" -> Float.NaN
                "inf" -> Float.POSITIVE_INFINITY
                else -> Float.NEGATIVE_INFINITY
            }
        } else {
            primitive.content.toFloat()
        }
    }

    @Test
    fun `every ring keeps the same newest samples, count and total on this platform`() {
        val rows = rows("rings")
        assertTrue(rows.size > 10)
        for (row in rows) {
            val note = row.getValue("note").jsonPrimitive.content
            val audio = RecentAudio(row.getValue("seconds").jsonPrimitive.double, row.getValue("sampleRate").jsonPrimitive.double)
            same(row.getValue("capacity").jsonPrimitive.int, audio.capacity, note)
            for (op in row.getValue("ops").jsonArray.map { it.jsonObject }) {
                when {
                    "append" in op -> audio.append(samples(op.getValue("append").jsonArray).toFloatArray())
                    "clear" in op -> audio.clear()
                    "tail" in op -> {
                        val tail = op.getValue("tail").jsonArray.map { it.jsonPrimitive.long }
                        same(samples(op.getValue("expected").jsonArray), audio.tail(tail[0], tail[1].toInt()).toList(), "$note: tail $tail")
                    }
                }
            }
            same(samples(row.getValue("expectedSamples").jsonArray), audio.samples().toList(), note)
            same(row.getValue("expectedCount").jsonPrimitive.int, audio.count, note)
            same(row.getValue("expectedTotal").jsonPrimitive.long, audio.totalAppended, note)
        }
        done()
    }

    @Test
    fun `every clip store keeps and drops the same clips on this platform`() {
        val rows = rows("clips")
        assertTrue(rows.size > 8)
        val formatter = DateTimeFormatter.ofPattern("yyyy-MM-dd-HHmmss", Locale.ROOT)
        fun names(seconds: JsonArray) = seconds.map {
            "problem-${formatter.format(Instant.ofEpochSecond(it.jsonPrimitive.long).atZone(ZoneId.systemDefault()))}.wav"
        }
        for (row in rows) {
            val note = row.getValue("note").jsonPrimitive.content
            val directory = Files.createTempDirectory("ozen-recent-audio-cases").toFile()
            try {
                val store = ProblemAudioStore(File(directory, "clips"), row.getValue("keep").jsonPrimitive.int)
                for (save in row.getValue("saves").jsonArray.map { it.jsonObject }) {
                    val at = save.getValue("at").jsonPrimitive.double
                    store.save(FloatArray(save.getValue("samples").jsonPrimitive.int) { 0.1f }, 16_000, Instant.ofEpochMilli((at * 1000).toLong()))
                }
                same(names(row.getValue("expectedKept").jsonArray), store.clips().map { it.name }, note)
                val cutoff = row["olderThan"] as? JsonPrimitive
                if (cutoff != null) {
                    same(row.getValue("expectedDeleted").jsonPrimitive.int, store.deleteClips(cutoff.double), note)
                    same(names(row.getValue("expectedAfter").jsonArray), store.clips().map { it.name }, "$note: after")
                }
            } finally {
                directory.deleteRecursively()
            }
        }
        done()
    }
}
