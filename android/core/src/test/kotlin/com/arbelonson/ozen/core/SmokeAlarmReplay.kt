package com.arbelonson.ozen.core

import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder

object SmokeAlarmReplay {
    private const val CHUNK = 1600
    private const val RATE = 16_000.0

    @JvmStatic
    fun main(args: Array<String>) {
        val folder = File(args[0])
        val out = File(args[1])
        val files = folder.listFiles { file -> file.name.endsWith(".pcm") }!!.sortedBy { it.name }
        out.printWriter().use { writer ->
            writer.println("name\talerted\tfirst_second")
            for (file in files) {
                val bytes = ByteBuffer.wrap(file.readBytes()).order(ByteOrder.LITTLE_ENDIAN)
                val samples = FloatArray(bytes.remaining() / 2) { bytes.short / 32768f }
                val pattern = SmokeAlarmPattern()
                var first = -1.0
                var start = 0
                while (start < samples.size) {
                    val end = minOf(start + CHUNK, samples.size)
                    if (pattern.add(samples.copyOfRange(start, end)) && first < 0) first = end / RATE
                    start = end
                }
                val alerted = if (first >= 0) 1 else 0
                writer.println("%s\t%d\t%.1f".format(file.nameWithoutExtension, alerted, first))
            }
        }
    }
}
