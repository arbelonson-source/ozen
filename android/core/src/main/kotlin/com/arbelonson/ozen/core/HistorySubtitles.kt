package com.arbelonson.ozen.core

object HistorySubtitles {
    private const val LONGEST_CUE_SECONDS = 7.0
    private const val LAST_CUE_SECONDS = 3.0

    fun lines(record: TranscriptSessionRecord): List<TranscribedLine> {
        val spoken = record.segments.filter { it.text.isNotBlank() }
        val starts = ArrayList<Double>()
        for (segment in spoken) {
            val previous = starts.lastOrNull() ?: 0.0
            val timed = segment.startTimestamp.isFinite() && segment.startTimestamp > 0
            starts += if (timed) maxOf(segment.startTimestamp - record.startedAt, previous) else previous
        }
        return spoken.indices.map { index ->
            val start = starts[index]
            val next = if (index + 1 < starts.size) starts[index + 1] else lastEnd(record, start)
            TranscribedLine(start, minOf(maxOf(next, start), start + LONGEST_CUE_SECONDS), said(spoken[index]))
        }
    }

    fun srt(record: TranscriptSessionRecord, languageCode: String): String =
        TranscriptFormats.srt(lines(record), record.languageCode ?: languageCode)

    private fun lastEnd(record: TranscriptSessionRecord, start: Double): Double {
        val endedAt = record.endedAt
        return if (endedAt != null && endedAt.isFinite() && endedAt - record.startedAt > start) endedAt - record.startedAt else start + LAST_CUE_SECONDS
    }

    private fun said(segment: SavedSegment): String {
        val name = segment.speakerName
        return if (name.isNullOrEmpty() || TranscriptSessionSummary.isUnknownSpeakerLabel(name)) segment.text else "$name: ${segment.text}"
    }
}
