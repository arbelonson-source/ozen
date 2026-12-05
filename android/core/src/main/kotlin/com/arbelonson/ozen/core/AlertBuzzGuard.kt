package com.arbelonson.ozen.core

/**
 * Keeps a second sound's buzz from cutting a pattern that is playing: the
 * phone's vibrator replaces the running pattern, so a doorbell heard during
 * a smoke alarm would end its long buzz part-way. A sound buzzes only when
 * nothing is buzzing or it is more important than what is. Time comes from
 * a monotonic clock, so setting the phone's date back never ends a buzz early.
 */
class AlertBuzzGuard(private val clock: () -> Double = { System.nanoTime() / 1_000_000_000.0 }) {
    private var importance: SoundEvent.Importance = SoundEvent.Importance.Low
    private var from = 0.0
    private var until = 0.0

    fun mayBuzz(importance: SoundEvent.Importance, at: Double = clock()): Boolean =
        at !in from..<until || importance > this.importance

    fun started(importance: SoundEvent.Importance, vibration: AlertVibration, at: Double = clock()) {
        this.importance = importance
        from = at
        until = at + vibration.totalSeconds
    }

    fun play(importance: SoundEvent.Importance, vibration: AlertVibration, buzz: (AlertVibration) -> Unit): Boolean {
        val at = clock()
        if (!mayBuzz(importance, at)) return false
        started(importance, vibration, at)
        buzz(vibration)
        return true
    }
}
