package com.arbelonson.ozen

import android.os.SystemClock

internal class FirstTouches(private val now: () -> Long = SystemClock::elapsedRealtime) {
    private val appeared = now()

    fun counts(): Boolean = now() - appeared >= UNHEARD_MILLIS

    companion object {
        const val UNHEARD_MILLIS = 2_000L
    }
}
