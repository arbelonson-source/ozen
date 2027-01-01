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
    private val journal: SessionJournal?,
    private val clips: ProblemAudioStore?,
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

    private val recovery = File(file.parentFile, "${file.name}.recovery")
    private val pending: List<Target>

    init {
        var closedWindow = false
        fun read(source: File): List<Target> {
            val saved = Json.parseToJsonElement(String(Files.readAllBytes(source.toPath()), Charsets.UTF_8)).jsonArray
            return saved.mapNotNull { element ->
                val value = element.jsonObject
                val stem = requireNotNull(value["stem"]).jsonPrimitive.content
                val id = try {
                    UUID.fromString(stem)
                } catch (_: IllegalArgumentException) {
                    return@mapNotNull null
                }
                if (!id.toString().equals(stem, ignoreCase = true)) return@mapNotNull null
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
        }
        pending = try {
            read(file)
        } catch (_: NoSuchFileException) {
            emptyList()
        } catch (_: IllegalArgumentException) {
            read(recovery)
        }
        // Persist a legacy bound before another failed rewrite can lose it.
        if (adding.isNotEmpty() || closedWindow) {
            save(file, pending + adding)
        }
    }

    private fun save(destination: File, targets: List<Target>) {
        val json = JsonArray(targets.map { it.json() })
        PrivateFileWrites.write(destination, json.toString().toByteArray(Charsets.UTF_8))
    }

    companion object {
        fun clean(targets: Collection<Target>, journal: SessionJournal?, clips: ProblemAudioStore?, checkOnlyBefore: Double? = null): Boolean {
            val ids = targets.mapTo(mutableSetOf()) { UUID.fromString(it.stem) }
            val windows = targets.mapNotNullTo(mutableListOf()) { it.window }
            if (checkOnlyBefore != null && windows.size < targets.size) {
                windows += TranscriptSessionSummary.JournalWindow(Double.NEGATIVE_INFINITY, checkOnlyBefore)
            }
            val linesGone = journal?.removeCaptionLines(ids, windows, checkOnly = checkOnlyBefore != null) ?: true
            if (clips == null) return linesGone
            return (if (checkOnlyBefore == null) clips.deleteClips(of = ids) else !clips.hasClips(of = ids)) && linesGone
        }
    }

    fun finish(deleted: List<Target>, log: (String) -> Unit): Boolean {
        if (clean(pending + deleted, journal, clips)) {
            recovery.delete()
            file.delete()
            return true
        }
        try {
            save(recovery, pending + deleted)
        } catch (_: Exception) {
            log("could not save a second copy of pending cleanup")
        }
        log("journal cleanup will retry")
        return false
    }
}
