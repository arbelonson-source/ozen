package com.arbelonson.ozen

import android.os.SystemClock
import kotlinx.coroutines.delay

internal object AnnouncementHold {
    var now: () -> Long = { SystemClock.elapsedRealtime() }

    @Volatile
    private var turnEnds = 0L

    @Volatile
    var heldUntil = 0L
        set(value) {
            if (value == 0L) turnEnds = 0L
            field = value
        }

    fun holdFor(millis: Long) {
        heldUntil = maxOf(heldUntil, now() + millis)
    }

    fun remaining(): Long = (maxOf(heldUntil, turnEnds) - now()).coerceAtLeast(0)

    fun spokenMillis(text: CharSequence): Long = (800L + 70L * text.length).coerceAtMost(12_000L)

    suspend fun waitOut(say: () -> CharSequence? = { null }) {
        var waited = false
        while (true) {
            val wait = remaining()
            if (wait <= 0) break
            waited = true
            delay(wait)
        }
        val said = say() ?: return
        if (waited) turnEnds = now() + spokenMillis(said)
    }
}
