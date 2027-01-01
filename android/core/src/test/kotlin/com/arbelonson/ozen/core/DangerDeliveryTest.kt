package com.arbelonson.ozen.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlinx.coroutines.test.runTest

class DangerDeliveryTest {
    @Test fun releasedDangerAlertsSurvive() = runTest {
        val ids = listOf("gunshot_gunfire", "artillery_fire", "siren", "smoke_detector", "civil_defense_siren", "glass_breaking", "ambulance_siren", "screaming", "police_siren", "fire", "fire_engine_siren", "carbon_monoxide_alarm")
        val scores = listOf(0.29, 0.4, 0.59, 0.6, 0.79, 0.849, 0.85, 0.95)
        var seed = 490L
        fun draw(n: Int): Int {
            seed = seed * 48271 % 2147483647
            return (seed % n).toInt()
        }
        var failures = 0
        var expectedCount = 0
        var awayCount = 0
        repeat(2048) {
            val (pipeline, _, _) = makePipeline()
            val released = SoundEventPolicy()
            val oldNotes = BackgroundAlertPolicy()
            val newNotes = BackgroundAlertPolicy()
            val delivered = mutableListOf<SoundAlert>()
            pipeline.onSoundAlert = { delivered.add(it) }
            val prefs = SoundAlertPreferences(mutedIdentifiers = setOf(ids[draw(ids.size)]), sensitiveIdentifiers = setOf(ids[draw(ids.size)]))
            released.preferences = prefs
            pipeline.soundPolicy.preferences = prefs
            val first = draw(2)
            val cooldown = SoundEventPolicy.DEFAULT_COOLDOWN_SECONDS
            for (offset in listOf(0.0, 1.0, 1.5, 3.0, cooldown - 0.1, cooldown, cooldown + 1, 45.0)) {
                val time = 1000 + offset
                val active = draw(2) == 0
                val index = if (offset == 0.0 || offset == cooldown) first else draw(ids.size)
                val raw = mutableListOf(ids[index] to scores[draw(scores.size)])
                if (draw(2) == 0) raw.add(ids[(index + 1) % ids.size] to scores[draw(scores.size)])
                raw.add(listOf("motor", "door", "door_slam", "motor")[draw(4)] to scores[draw(scores.size)])
                val expected = raw.filter { it.first in ids && it.second >= 0.3 }.sortedByDescending { it.second }.mapNotNull {
                    released.evaluate(SoundObservation(it.first, it.second, time))
                }
                delivered.clear()
                pipeline.handleSoundReading(SoundEventCatalog.matchingObservations(raw, 0.3, time))
                val actual = delivered.filter { it.event.importance == SoundEvent.Importance.Critical }
                expectedCount += expected.size
                val before = expected.mapNotNull { oldNotes.notification(it, active, time)?.identifier }
                awayCount += before.size
                val after = actual.mapNotNull { newNotes.notification(it, active, time)?.identifier }
                if (expected.map { it.event.identifier } != actual.map { it.event.identifier } ||
                    actual.any { it.timestamp != time } || before != after) failures++
            }
        }
        assertEquals(9919, expectedCount)
        assertEquals(4980, awayCount)
        assertEquals(0, failures)
    }
}
