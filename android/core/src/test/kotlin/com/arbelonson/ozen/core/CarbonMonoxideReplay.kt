package com.arbelonson.ozen.core

import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder

object CarbonMonoxideReplay {
    private const val CHUNK = 1600
    private const val RATE = 16_000.0

    @JvmStatic
    fun main(args: Array<String>) {
        val files = File(args[0]).listFiles { file -> file.name.endsWith(".pcm") }!!.sortedBy { it.name }
        File(args[1]).printWriter().use { writer ->
            writer.println("name\talerted\tfirst_second")
            for (file in files) {
                val bytes = ByteBuffer.wrap(file.readBytes()).order(ByteOrder.LITTLE_ENDIAN)
                val samples = FloatArray(bytes.remaining() / 2) { bytes.short / 32768f }
                val pattern = CarbonMonoxideAlarmPattern()
                var first = -1.0
                var start = 0
                while (start < samples.size) {
                    val end = minOf(start + CHUNK, samples.size)
                    if (pattern.add(samples.copyOfRange(start, end)) && first < 0) first = end / RATE
                    start = end
                }
                writer.println("%s\t%d\t%.1f".format(file.nameWithoutExtension, if (first >= 0) 1 else 0, first))
            }
        }
    }
}
