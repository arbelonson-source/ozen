package com.arbelonson.ozen.core

import java.util.UUID

enum class HistoryRetention(val rawValue: String) {
    Forever("forever"),
    Year("year"),
    ThreeMonths("threeMonths"),
    Month("month"),
    Week("week");

    val days: Int?
        get() = when (this) {
            Forever -> null
            Year -> 365
            ThreeMonths -> 90
            Month -> 30
            Week -> 7
        }

    fun cutoff(now: Double): Double? = days?.let { now - it.toDouble() * 86_400 }

    fun expiringCount(conversations: List<TranscriptSessionSummary>?, now: Double, damagedDates: List<Double> = emptyList()): Int? {
        val cutoff = cutoff(now) ?: return 0
        if (conversations == null) return null
        return conversations.count { it.lastActiveAt < cutoff && !it.isKeptByChoice } + damagedDates.count { it < cutoff }
    }

    companion object {
        fun fromRawValue(rawValue: String): HistoryRetention =
            entries.firstOrNull { it.rawValue == rawValue } ?: Forever
    }
}

val TranscriptSessionSummary.lastActiveAt: Double get() = maxOf(startedAt, endedAt ?: startedAt, lastLineAt ?: startedAt)

val TranscriptSessionSummary.isKeptByChoice: Boolean get() = starredCount > 0 || (title != null && !titleIsAutomatic)

fun TranscriptHistoryStore.deleteConversations(
    inactiveBefore: Double,
    protecting: Set<UUID> = emptySet(),
    journal: SessionJournal? = null,
    clips: ProblemAudioStore? = null,
    log: (String) -> Unit = {},
): Int {
    sweepStrayTemporaries()
    return deleteExpiredFiles(inactiveBefore, protecting, onlyDamaged = false, journal, clips, log)
}
