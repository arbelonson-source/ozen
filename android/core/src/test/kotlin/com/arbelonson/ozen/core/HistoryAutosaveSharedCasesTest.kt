package com.arbelonson.ozen.core

import java.io.File
import java.util.UUID
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class HistoryAutosaveSharedCasesTest {
    private val temporary = TemporaryFolders()

    @AfterTest
    fun deleteTemporaryFolders() {
        temporary.deleteAll()
    }

    private fun uuid(high: Int, low: Int) = UUID.fromString("00000000-0000-0000-%04d-%012d".format(high, low))

    private fun record(item: JsonObject): TranscriptSessionRecord {
        val number = item.getValue("id").jsonPrimitive.int
        val starred = item["starred"]?.jsonArray?.map { it.jsonPrimitive.int }.orEmpty()
        return TranscriptSessionRecord(
            id = uuid(0, number),
            startedAt = 100.0,
            endedAt = if (item["ended"]?.jsonPrimitive?.boolean == true) 200.0 else null,
            engine = TranscriptionEngineKind.WhisperKit,
            modelVariant = null,
            inputName = null,
            segments = item.getValue("lines").jsonArray.mapIndexed { index, text ->
                SavedSegment(uuid(number, index), text.jsonPrimitive.content, null, null, 100.0 + index, true, isStarred = index in starred)
            },
            title = item["title"]?.jsonPrimitive?.content,
            titleIsAutomatic = item["automatic"]?.jsonPrimitive?.boolean ?: false,
        )
    }

    @Test
    fun `a conversation is saved, named, kept and deleted the same on this platform`() {
        val text = File(System.getProperty("ozen.fixtures"), "logic/history-autosave.json").readText(Charsets.UTF_8)
        val cases = Json.parseToJsonElement(text).jsonObject.getValue("cases").jsonArray.map { it.jsonObject }
        val failures = mutableListOf<String>()
        for (item in cases) {
            val writer = TranscriptHistoryWriter(TranscriptHistoryStore(File(temporary.make("ozen-autosave-shared-"), "history")))
            for (op in item.getValue("ops").jsonArray.map { it.jsonObject }) {
                when {
                    "save" in op -> writer.saveInBackground(record(op.getValue("save").jsonObject))
                    "saveNow" in op -> writer.saveNow(record(op.getValue("saveNow").jsonObject))
                    "rename" in op -> {
                        val rename = op.getValue("rename").jsonObject
                        writer.renameNow(uuid(0, rename.getValue("id").jsonPrimitive.int), rename.getValue("title").jsonPrimitive.content)
                    }
                    "delete" in op -> writer.deleteNow(uuid(0, op.getValue("delete").jsonPrimitive.int))
                }
            }
            for ((key, wanted) in item.getValue("loaded").jsonObject) {
                val loaded = writer.loadNow(uuid(0, key.toInt()))
                val note = "${item.getValue("note").jsonPrimitive.content}, conversation $key"
                if (wanted is JsonNull) {
                    if (loaded != null) failures += "$note: table nothing, Kotlin a conversation"
                    continue
                }
                if (loaded == null) {
                    failures += "$note: table a conversation, Kotlin nothing"
                    continue
                }
                val table = wanted.jsonObject
                val actual = mutableMapOf<String, Any?>("title" to loaded.title, "lines" to loaded.segments.map { it.text })
                if ("automatic" in table) actual["automatic"] = loaded.titleIsAutomatic
                if ("starred" in table) actual["starred"] = loaded.segments.indices.filter { loaded.segments[it].isStarred }
                val expected = mutableMapOf<String, Any?>(
                    "title" to table.getValue("title").let { if (it is JsonNull) null else it.jsonPrimitive.content },
                    "lines" to table.getValue("lines").jsonArray.map { it.jsonPrimitive.content },
                )
                table["automatic"]?.let { expected["automatic"] = it.jsonPrimitive.boolean }
                table["starred"]?.let { expected["starred"] = it.jsonArray.map { index -> index.jsonPrimitive.int } }
                if (actual != expected) failures += "$note: table $expected, Kotlin $actual"
            }
        }
        assertTrue(cases.size > 10)
        assertEquals(emptyList(), failures, failures.joinToString("\n"))
    }

    @Test
    fun retryCacheDelete() {
        val file = File(System.getProperty("ozen.fixtures"), "logic/history-cache-delete.json")
        val cases = Json.parseToJsonElement(file.readText()).jsonObject.getValue("cases").jsonArray
        val failures = mutableListOf<String>()
        for (item in cases.map { it.jsonObject }) {
            val dir = temporary.make("ozen-cache-delete-")
            val store = TranscriptHistoryStore(dir)
            val saved = record(Json.parseToJsonElement("""{"id":1,"lines":["needle"]}""").jsonObject)
            store.save(saved)
            val kept = record(Json.parseToJsonElement("""{"id":2,"lines":["other"],"title":"kept"}""").jsonObject)
            val action = item.getValue("delete").jsonPrimitive.content
            if (action != "all") store.save(kept)
            val cache = File(dir, "summaries")
            val paths = listOf(".json", ".search-v8.txt", ".search-v1.txt").map { File(cache, "${saved.id}$it") }
            paths[1].copyTo(paths[2])
            val newer = dir.listFiles().orEmpty().maxOf { it.lastModified() } + 5_000
            paths.drop(1).forEach { assertTrue(it.setLastModified(newer)) }
            assertEquals(1, store.search("needle").size)
            assertTrue(cache.setWritable(false, false))
            try {
                when (action) {
                    "one" -> store.delete(saved.id)
                    "all" -> store.deleteAll()
                    "expired" -> assertEquals(1, store.deleteConversations(200.0))
                    else -> error("unknown delete case")
                }
                assertTrue(store.search("needle").isEmpty())
                assertEquals(0, store.deleteConversations(200.0))
                assertTrue(paths.all { it.exists() })
            } finally {
                assertTrue(cache.setWritable(true))
            }
            if (item.getValue("retry").jsonPrimitive.content == "launch") {
                TranscriptHistoryStore(dir)
            } else {
                assertEquals(0, store.deleteConversations(200.0))
            }
            if (action != "all") {
                assertTrue(File(cache, "${kept.id}.json").exists())
                assertTrue(File(cache, "${kept.id}.search-v8.txt").exists())
            }
            for (path in paths) {
                if (path.exists()) failures += "left behind after $item: ${path.name}"
            }
        }
        assertEquals(emptyList(), failures, failures.joinToString("\n"))
    }
}
