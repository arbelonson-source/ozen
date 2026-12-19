package com.arbelonson.ozen.core

import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.PI
import kotlin.math.sin
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class SoundAlertReplayTest {
    private val rate = 16_000

    private fun tone(hertz: Double, seconds: Double) =
        ShortArray((rate * seconds).toInt()) { (0.3 * 32767 * sin(2 * PI * hertz * it / rate)).toInt().toShort() }

    private fun quiet(seconds: Double) = ShortArray((rate * seconds).toInt())

    private fun carbonMonoxideAlarm(): ShortArray {
        var sound = ShortArray(0)
        repeat(6) {
            repeat(4) { sound += tone(3_100.0, 0.1) + quiet(0.1) }
            sound += quiet(4.9)
        }
        return sound
    }

    private fun write(file: File, samples: ShortArray) {
        val bytes = ByteBuffer.allocate(samples.size * 2).order(ByteOrder.LITTLE_ENDIAN)
        samples.forEach { bytes.putShort(it) }
        file.writeBytes(bytes.array())
    }

    @Test
    fun `the replay says whether the carbon monoxide alert fired, apart from the smoke alert`() {
        val folder = java.nio.file.Files.createTempDirectory("replay").toFile()
        try {
            write(File(folder, "co-alarm.pcm"), carbonMonoxideAlarm())
            write(File(folder, "silence.pcm"), quiet(30.0))
            val scores = File(folder, "scores.tsv")
            scores.writeText("name\tstart\tsmoke\tfire_alarm\n" + listOf("co-alarm", "silence").joinToString("") { "$it\t0.0\t0.0\t0.0\n" })
            val out = File(folder, "out.tsv")
            SoundAlertReplay.main(arrayOf(folder.path, scores.path, out.path))
            val rows = out.readLines().map { it.split("\t") }
            assertTrue("co_alerted" in rows.first(), "no co_alerted column in ${rows.first()}")
            val column = rows.first().indexOf("co_alerted")
            val found = rows.drop(1).associate { it[0] to it }
            assertEquals("1", found.getValue("co-alarm")[column])
            assertEquals("0", found.getValue("silence")[column])
            assertEquals("0", found.getValue("co-alarm")[rows.first().indexOf("alerted")])
        } finally {
            folder.deleteRecursively()
        }
    }
}
