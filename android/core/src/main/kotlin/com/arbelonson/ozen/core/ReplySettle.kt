package com.arbelonson.ozen.core

object ReplySettle {
    const val MAX_SECONDS: Double = 2.0
    private const val BLUETOOTH_EXTRA_SECONDS = 0.5

    fun seconds(spoken: Boolean, kind: SpeakingOutput.Kind, latencyMillis: Int? = null): Double {
        if (!spoken) return 0.0
        val route = when (kind) {
            SpeakingOutput.Kind.Bluetooth, SpeakingOutput.Kind.HearingAid, SpeakingOutput.Kind.Car -> BLUETOOTH_EXTRA_SECONDS
            else -> 0.0
        }
        val reported = (latencyMillis ?: 0).coerceAtLeast(0) / 1_000.0
        return (SpeechPauseCoordinator.SETTLE_SECONDS + route + reported).coerceAtMost(MAX_SECONDS)
    }
}
