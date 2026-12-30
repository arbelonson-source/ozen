package com.arbelonson.ozen.core

import java.io.File
import java.nio.file.Files
import java.nio.file.NoSuchFileException
import java.util.UUID
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.double
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive

internal class PendingCaptionRemovals(
    directory: File,
    private val journal: SessionJournal,
    adding: List<Target>,
    private val file: File = File(directory, ".pending-caption-removals"),
    boundOpenWindow: (Double) -> TranscriptSessionSummary.JournalWindow?,
) {
    class Target(val stem: String, val window: TranscriptSessionSummary.JournalWindow?) {
        fun json() = buildJsonObject {
            put("stem", JsonPrimitive(stem))
            window?.let {
                put("start", JsonPrimitive(it.start))
                put("end", JsonPrimitive(it.end))
            }
        }
    }

    private val pending: List<Target>

    init {
        val saved = try {
            Json.parseToJsonElement(String(Files.readAllBytes(file.toPath()), Charsets.UTF_8)).jsonArray
        } catch (_: NoSuchFileException) {
            JsonArray(emptyList())
        }
        var closedWindow = false
        pending = saved.mapNotNull { element ->
            val value = element.jsonObject
            val stem = value.getValue("stem").jsonPrimitive.content
            require(UUID.fromString(stem).toString().equals(stem, ignoreCase = true))
            try {
                Files.getLastModifiedTime(File(directory, "$stem.json").toPath())
                return@mapNotNull null
            } catch (_: NoSuchFileException) {
                val window = value["start"]?.let {
                    val start = it.jsonPrimitive.double
                    val end = value["end"]?.takeUnless { it is JsonNull }?.jsonPrimitive?.double
                    if (end == null) {
                        closedWindow = true
                        boundOpenWindow(start)
                    } else {
                        TranscriptSessionSummary.JournalWindow(start, end)
                    }
                }
                Target(stem, window)
            }
        }
        // Persist a legacy bound before another failed rewrite can lose it.
        if (adding.isNotEmpty() || closedWindow) {
            val json = JsonArray((pending + adding).map { it.json() })
            PrivateFileWrites.write(file, json.toString().toByteArray(Charsets.UTF_8))
        }
    }

    companion object {
        fun clean(targets: Collection<Target>, journal: SessionJournal, checkOnly: Boolean = false): Boolean {
            val ids = targets.mapTo(mutableSetOf()) { UUID.fromString(it.stem) }
            return journal.removeCaptionLines(ids, targets.mapNotNull { it.window }, checkOnly)
        }
    }

    fun finish(deleted: List<Target>, log: (String) -> Unit): Boolean {
        if (clean(pending + deleted, journal)) {
            file.delete()
            return true
        }
        log("journal cleanup will retry")
        return false
    }
}
