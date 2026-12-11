package com.arbelonson.ozen

import com.arbelonson.ozen.core.ConversationStats
import com.arbelonson.ozen.core.TimeArticle
import com.arbelonson.ozen.core.tr
import java.time.ZoneId

object ListeningCut {
    const val LEAST_GAP_SECONDS = 300.0
    const val MOST_GAP_SECONDS = 86_400.0
    private const val TAG = "listening"
    private const val LATEST_SECONDS = 32_503_680_000.0

    data class Record(val startedAt: Double, val aliveAt: Double, val version: Long)

    data class Notice(val stoppedAt: Double, val offSeconds: Double) {
        fun title(): String = tr("ההאזנה הייתה כבויה לזמן מה", "Listening was off for a while")

        fun text(zone: ZoneId = ZoneId.systemDefault()): String {
            val time = clockTime(stoppedAt, zone)
            val text = tr(
                "ההאזנה נעצרה בערך ב־%1 והייתה כבויה במשך %2. בזמן הזה לא יכלו להגיע התראות.",
                "Listening stopped at about %1 and was off for %2. No alerts could come through during that time.",
                listOf(time, ConversationStats.minutesText(offSeconds)),
            )
            return TimeArticle.agreeing(text, time)
        }
    }

    fun encode(record: Record): String = "$TAG ${record.startedAt} ${record.aliveAt} ${record.version}"

    fun parse(raw: String?): Record? {
        val parts = raw?.trim()?.split(' ') ?: return null
        if (parts.size != 4 || parts[0] != TAG) return null
        val started = parts[1].toDoubleOrNull()
        val alive = parts[2].toDoubleOrNull()
        val version = parts[3].toLongOrNull()
        if (started == null || alive == null || version == null) return null
        if (!started.isFinite() || !alive.isFinite() || started < 0 || alive < started) return null
        if (alive > LATEST_SECONDS) return null
        return Record(started, alive, version)
    }

    fun notice(record: Record?, now: Double, version: Long = record?.version ?: 0L): Notice? {
        if (record == null) return null
        val gap = now - record.aliveAt
        if (!gap.isFinite() || gap < 0) return null
        if (gap > MOST_GAP_SECONDS) return null
        if (record.version == version && gap <= LEAST_GAP_SECONDS) return null
        return Notice(record.aliveAt, gap)
    }
}
