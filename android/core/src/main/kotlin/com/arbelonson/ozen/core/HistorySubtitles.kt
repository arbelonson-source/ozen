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
            val recorded = spoken[index].recordingEndSeconds?.takeIf { record.fromRecording && it > start }
            val next = if (index + 1 < starts.size) starts[index + 1] else lastEnd(record, start, recorded)
            val end = minOf(maxOf(next, start), recorded ?: (start + LONGEST_CUE_SECONDS))
            TranscribedLine(start, end, spoken[index].text, speaker(spoken[index]))
        }
    }

    fun srt(record: TranscriptSessionRecord, languageCode: String): String =
        TranscriptFormats.srt(lines(record), record.languageCode ?: languageCode)

    private fun lastEnd(record: TranscriptSessionRecord, start: Double, recorded: Double?): Double {
        val endedAt = record.endedAt
        return if (endedAt != null && endedAt.isFinite() && endedAt - record.startedAt > start) endedAt - record.startedAt else recorded ?: (start + LAST_CUE_SECONDS)
    }

    private fun speaker(segment: SavedSegment): String? =
        segment.speakerName?.takeUnless { it.isEmpty() || TranscriptSessionSummary.isUnknownSpeakerLabel(it) }
}
