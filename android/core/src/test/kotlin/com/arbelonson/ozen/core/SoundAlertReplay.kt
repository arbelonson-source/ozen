package com.arbelonson.ozen.core

import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder

object SoundAlertReplay {
    private const val CHUNK = 1600
    private const val RATE = 16_000.0
    private const val SMOKE = "smoke_detector"
    private const val MONOXIDE = "carbon_monoxide_alarm"
    private const val BEAT_CONFIDENCE = 0.9

    private class Window(val start: Double, val scores: FloatArray)

    private fun windows(file: File): Map<String, List<Window>> {
        val lines = file.readLines()
        val header = lines.first().split("\t")
        require(YamnetSounds.labels[SMOKE] == listOf("Smoke detector, smoke alarm", "Fire alarm")) {
            "the app's smoke labels changed: make replay-yamnet.py write a column for each"
        }
        val columns = listOf("smoke", "fire_alarm").map { header.indexOf(it) }
        require(columns.none { it < 0 }) { "no smoke scores in ${file.name}" }
        return lines.drop(1).map { it.split("\t") }.groupBy({ it[0] }) { cells ->
            Window(cells[1].toDouble(), FloatArray(columns.size) { cells[columns[it]].toFloat() })
        }
    }

    private fun alerts(observations: List<SoundObservation>, identifier: String = SMOKE): Boolean {
        val policy = SoundEventPolicy()
        return observations.sortedBy { it.timestamp }.any { observation ->
            val event = policy.evaluate(observation)?.event
            event?.identifier == identifier && event.importance == SoundEvent.Importance.Critical
        }
    }

    private fun beats(samples: FloatArray, identifier: String, add: (FloatArray) -> Boolean): List<SoundObservation> =
        (samples.indices step CHUNK).mapNotNull { start ->
            val end = minOf(start + CHUNK, samples.size)
            if (add(samples.copyOfRange(start, end))) SoundObservation(identifier, BEAT_CONFIDENCE, end / RATE) else null
        }

    @JvmStatic
    fun main(args: Array<String>) {
        val folder = File(args[0])
        val scores = windows(File(args[1]))
        val indices = mapOf(SMOKE to listOf(0, 1))
        val files = folder.listFiles { file -> file.name.endsWith(".pcm") }!!.sortedBy { it.name }
        File(args[2]).printWriter().use { writer ->
            writer.println("name\tclassifier\tbeat\talerted\tco_alerted")
            for (file in files) {
                val bytes = ByteBuffer.wrap(file.readBytes()).order(ByteOrder.LITTLE_ENDIAN)
                val samples = FloatArray(bytes.remaining() / 2) { bytes.short / 32768f }
                val name = file.nameWithoutExtension
                val classified = requireNotNull(scores[name]) { "no classifier scores for $name" }.flatMap { window ->
                    val time = window.start + YamnetSounds.SAMPLES_PER_WINDOW / RATE
                    SoundEventCatalog.matchingObservations(YamnetSounds.candidates(window.scores, indices), 0.3, time)
                }
                val smokePattern = SmokeAlarmPattern()
                val monoxidePattern = CarbonMonoxideAlarmPattern()
                val beat = beats(samples, SMOKE, smokePattern::add)
                val monoxide = beats(samples, MONOXIDE, monoxidePattern::add)
                val cells = listOf(alerts(classified), alerts(beat), alerts(classified + beat), alerts(monoxide, MONOXIDE))
                writer.println(name + cells.joinToString("") { if (it) "\t1" else "\t0" })
            }
        }
    }
}
