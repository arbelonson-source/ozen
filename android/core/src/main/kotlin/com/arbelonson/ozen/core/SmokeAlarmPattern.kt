package com.arbelonson.ozen.core

import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.log10
import kotlin.math.sin

/**
 * Hears a smoke or fire alarm by its beat rather than by how it sounds:
 * the "temporal-three" evacuation signal, three half-second beeps a second
 * apart and then a pause, over and over, at the beeper's pitch (2-4.5 kHz).
 *
 * The sound classifier knows a smoke alarm in a quiet room, but under a TV,
 * talk or kitchen noise as loud as the alarm it mostly scores it below the
 * alert floor, the same scores it gives kitchen timers and alarm clocks, so
 * no floor can be lowered without false fire alarms. A narrow tone stays
 * well above broadband noise, and the beat is the alarm's own: a microwave
 * beeps three times once, a reversing truck or an alarm clock beeps evenly.
 *
 * Feed it 16 kHz mono audio as it arrives; an empty chunk is a break in
 * the sound and starts the count again. It answers true once it has heard
 * two rounds, then needs two new rounds to answer true again.
 */
class SmokeAlarmPattern {
    private val window = FloatArray(FRAME) { (0.5 - 0.5 * cos(2 * PI * it / FRAME)).toFloat() }
    private val real = DoubleArray(FRAME)
    private val imaginary = DoubleArray(FRAME)
    private val context = DoubleArray(CONTEXT_LAST - CONTEXT_FIRST + 1)
    private var pending = FloatArray(0)
    private var frame = 0L
    private val levels = ArrayDeque<Double>()
    private var runStart = -1L
    private var lastOn = -1L
    private val runBins = mutableListOf<Int>()
    private val beeps = ArrayDeque<Beep>()

    private class Beep(val start: Double, val bin: Int)

    fun add(chunk: FloatArray): Boolean {
        if (chunk.isEmpty()) {
            reset()
            return false
        }
        pending += chunk
        var offset = 0
        var heard = false
        while (pending.size - offset >= FRAME) {
            if (step(pending, offset)) heard = true
            offset += HOP
        }
        pending = pending.copyOfRange(offset, pending.size)
        return heard
    }

    private fun reset() {
        pending = FloatArray(0)
        frame = 0
        levels.clear()
        runStart = -1
        lastOn = -1
        runBins.clear()
        beeps.clear()
    }

    private fun step(samples: FloatArray, offset: Int): Boolean {
        for (i in 0 until FRAME) {
            real[i] = (samples[offset + i] * window[i]).toDouble()
            imaginary[i] = 0.0
        }
        fft()
        var peak = 0.0
        var peakBin = BAND_FIRST
        for (bin in BAND_FIRST..BAND_LAST) {
            val power = real[bin] * real[bin] + imaginary[bin] * imaginary[bin]
            if (power > peak) {
                peak = power
                peakBin = bin
            }
        }
        for (bin in CONTEXT_FIRST..CONTEXT_LAST) context[bin - CONTEXT_FIRST] = real[bin] * real[bin] + imaginary[bin] * imaginary[bin]
        context.sort()
        val prominence = 10 * log10((peak + TINY) / (context[context.size / 2] + TINY))
        val level = 10 * log10(peak + TINY)
        levels.addLast(level)
        if (levels.size > LEVEL_FRAMES) levels.removeFirst()
        // Within reach of the loudest of the last few seconds: a beep's
        // echo stays a clear tone in the gaps, but far quieter.
        val on = prominence > PROMINENCE_DB && level > levels.max() - LEVEL_DROP_DB
        val now = frame
        frame++
        if (on) {
            if (runStart < 0) runStart = now
            lastOn = now
            runBins += peakBin
        } else if (runStart >= 0 && now - lastOn >= 2) {
            closeRun()
        }
        return heardTwoRounds(now * SECONDS_PER_HOP)
    }

    private fun closeRun() {
        val seconds = (lastOn - runStart + 1) * SECONDS_PER_HOP
        if (seconds in BEEP_SECONDS) beeps.addLast(Beep(runStart * SECONDS_PER_HOP, runBins.sorted()[runBins.size / 2]))
        runStart = -1
        runBins.clear()
    }

    private fun heardTwoRounds(now: Double): Boolean {
        while (beeps.isNotEmpty() && now - beeps.first().start > KEPT_SECONDS) beeps.removeFirst()
        var previousRound = Double.NEGATIVE_INFINITY
        for (k in 0..beeps.size - 3) {
            val (a, b, c) = Triple(beeps[k], beeps[k + 1], beeps[k + 2])
            if (b.start - a.start !in SPACING_SECONDS || c.start - b.start !in SPACING_SECONDS) continue
            val bins = listOf(a.bin, b.bin, c.bin)
            if (bins.max().toDouble() / bins.min() > SAME_PITCH) continue
            val before = if (k > 0) beeps[k - 1].start else Double.NEGATIVE_INFINITY
            val after = if (k + 3 < beeps.size) beeps[k + 3].start else now
            if (a.start - before < PAUSE_SECONDS || after - c.start < PAUSE_SECONDS) continue
            if (a.start - previousRound <= ROUNDS_WITHIN_SECONDS) {
                beeps.clear()
                return true
            }
            previousRound = a.start
        }
        return false
    }

    private fun fft() {
        var j = 0
        for (i in 1 until FRAME) {
            var bit = FRAME shr 1
            while (j and bit != 0) {
                j = j xor bit
                bit = bit shr 1
            }
            j = j xor bit
            if (i < j) {
                real[i] = real[j].also { real[j] = real[i] }
                imaginary[i] = imaginary[j].also { imaginary[j] = imaginary[i] }
            }
        }
        var length = 2
        while (length <= FRAME) {
            val angle = -2 * PI / length
            for (start in 0 until FRAME step length) {
                for (k in 0 until length / 2) {
                    val wr = cos(angle * k)
                    val wi = sin(angle * k)
                    val p = start + k
                    val q = p + length / 2
                    val tr = real[q] * wr - imaginary[q] * wi
                    val ti = real[q] * wi + imaginary[q] * wr
                    real[q] = real[p] - tr
                    imaginary[q] = imaginary[p] - ti
                    real[p] += tr
                    imaginary[p] += ti
                }
            }
            length = length shl 1
        }
    }

    companion object {
        private const val RATE = 16_000
        private const val FRAME = 512
        private const val HOP = 256
        private const val SECONDS_PER_HOP = HOP.toDouble() / RATE
        private const val BAND_FIRST = 2_000 * FRAME / RATE
        private const val BAND_LAST = 4_500 * FRAME / RATE
        private const val CONTEXT_FIRST = 1_000 * FRAME / RATE
        private const val CONTEXT_LAST = 7_000 * FRAME / RATE
        private const val PROMINENCE_DB = 20.0
        private const val LEVEL_DROP_DB = 10.0
        private const val LEVEL_FRAMES = 250
        private const val TINY = 1e-12
        private val BEEP_SECONDS = 0.25..1.0
        private val SPACING_SECONDS = 0.8..1.25
        private const val SAME_PITCH = 1.06
        private const val PAUSE_SECONDS = 1.8
        private const val ROUNDS_WITHIN_SECONDS = 6.0
        private const val KEPT_SECONDS = 14.0
    }
}
