package com.arbelonson.ozen.core

object ReplySettle {
    const val MAX_SECONDS: Double = 2.0
    private const val BLUETOOTH_EXTRA_SECONDS = 0.5
    private val SLOW_ROUTES = setOf(SpeakingOutput.Kind.Bluetooth, SpeakingOutput.Kind.HearingAid, SpeakingOutput.Kind.Car)

    fun routeKind(playing: List<SpeakingOutput.Kind>?, connected: List<SpeakingOutput.Kind>): SpeakingOutput.Kind {
        val kinds = if (playing.isNullOrEmpty()) connected else playing
        return kinds.firstOrNull { it in SLOW_ROUTES } ?: kinds.firstOrNull() ?: SpeakingOutput.Kind.PhoneSpeaker
    }

    fun seconds(spoken: Boolean, kind: SpeakingOutput.Kind, latencyMillis: Int? = null): Double {
        if (!spoken) return 0.0
        val route = if (kind in SLOW_ROUTES) BLUETOOTH_EXTRA_SECONDS else 0.0
        val reported = (latencyMillis ?: 0).coerceAtLeast(0) / 1_000.0
        return (SpeechPauseCoordinator.SETTLE_SECONDS + route + reported).coerceAtMost(MAX_SECONDS)
    }
}
