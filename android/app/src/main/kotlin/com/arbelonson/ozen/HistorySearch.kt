package com.arbelonson.ozen

import com.arbelonson.ozen.core.TranscriptSessionSummary

internal class HistorySearch(query: String, private val speaker: String?, loadedQuery: String?) {
    val query = query.trim()
    val isCurrent = this.query == loadedQuery
    val showsAll = isCurrent && this.query.isEmpty() && speaker == null

    fun results(sessions: List<TranscriptSessionSummary>): List<TranscriptSessionSummary> = when {
        !isCurrent -> emptyList()
        speaker == null -> sessions
        else -> sessions.filter { speaker in it.speakerNames }
    }

    fun speakers(sessions: List<TranscriptSessionSummary>): List<String> {
        if (!isCurrent) return emptyList()
        val top = TranscriptSessionSummary.topSpeakerNames(sessions)
        return if (speaker == null) top else listOf(speaker) + top.filter { it != speaker }
    }
}
