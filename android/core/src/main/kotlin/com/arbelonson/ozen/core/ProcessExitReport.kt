package com.arbelonson.ozen.core

import java.time.Instant
import java.time.ZoneOffset
import java.time.format.DateTimeFormatter
import java.util.Locale

data class ProcessExit(
    val reason: String,
    val importance: String,
    val atEpochMillis: Long,
    val pssKilobytes: Long,
    val rssKilobytes: Long,
    val description: String,
)

object ProcessExitReport {
    const val limit = 10
    private const val descriptionLimit = 60
    private val time = DateTimeFormatter.ofPattern("MM-dd HH:mm", Locale.ROOT)

    fun lines(exits: List<ProcessExit>, utcOffsetAt: (Long) -> Int): List<String> =
        exits.sortedByDescending { it.atEpochMillis }.take(limit).map { line(it, utcOffsetAt(it.atEpochMillis)) }

    fun importance(code: Int): String = when {
        code <= 100 -> "foreground"
        code <= 125 -> "foreground service"
        code <= 200 -> "visible"
        code <= 300 -> "service"
        code <= 400 -> "cached"
        else -> "gone"
    }

    private fun line(exit: ProcessExit, utcOffsetSeconds: Int): String {
        val at = time.format(Instant.ofEpochMilli(exit.atEpochMillis).atOffset(ZoneOffset.ofTotalSeconds(utcOffsetSeconds)))
        val note = safe(exit.description).let { if (it.isEmpty()) "" else ": $it" }
        return "$at ${exit.reason} importance: ${exit.importance} pss ${megabytes(exit.pssKilobytes)} rss ${megabytes(exit.rssKilobytes)}$note"
    }

    private fun megabytes(kilobytes: Long): String = if (kilobytes <= 0) "-" else "${kilobytes / 1_024} MB"

    private fun safe(text: String): String {
        val words = text.trim().split(Regex("\\s+")).filter { it.isNotEmpty() && '/' !in it && '@' !in it && '\\' !in it }
        val joined = words.joinToString(" ")
        return if (joined.length <= descriptionLimit) joined else joined.take(descriptionLimit).trimEnd() + "…"
    }
}
