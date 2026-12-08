package com.arbelonson.ozen.core

import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.log10
import kotlin.math.sin

/**
 * Hears a smoke or fire alarm by its beat rather than by how it sounds:
 * the "temporal-three" evacuation signal, three half-second beeps a second
 * apart and then a pause, a new round every four seconds, at the beeper's
 * pitch (2-4.5 kHz).
 *
 * The sound classifier knows a smoke alarm in a quiet room, but under a TV,
 * talk or kitchen noise as loud as the alarm it mostly scores it below the
 * alert floor, the same scores it gives kitchen timers and alarm clocks, so
 * no floor can be lowered without false fire alarms. A narrow tone stays
 * well above broadband noise, and the beat is the alarm's own: a microwave
 * beeps three times once, a reversing truck or an alarm clock beeps evenly.
 *
 * The timing is held close to the standard signal (beeps and gaps of half a
 * second, rounds four seconds apart, each within about 10%; an echo lengthens
 * a beep and shortens the gap after it, so beeps up to 0.72 s and gaps of
 * 0.3 to 0.65 s are kept; some alarms run up to about 20% fast, beeps 0.8 s
 * apart and rounds 3.2 s apart, as two recorded alarms do), and every other
 * clear tone counts: three beeps followed by a long tone, a short blip or a
 * low chime (down to 300 Hz) are not three beeps and a pause.
 *
 * Feed it 16 kHz mono audio as it arrives; an empty chunk is a break in
 * the sound and starts the count again. It answers true once it has heard
 * two rounds, then needs two new rounds to answer true again.
 */
class SmokeAlarmPattern {
    private val window = DoubleArray(FRAME) { 0.5 - 0.5 * cos(2 * PI * it / FRAME) }
    private val cosines = DoubleArray(FRAME / 2) { cos(-2 * PI * it / FRAME) }
    private val sines = DoubleArray(FRAME / 2) { sin(-2 * PI * it / FRAME) }
    private val reversed = IntArray(FRAME) { Integer.reverse(it) ushr (Int.SIZE_BITS - FRAME_BITS) }
    private val real = DoubleArray(FRAME)
    private val imaginary = DoubleArray(FRAME)
    private val power = DoubleArray(FRAME / 2 + 1)
    private val context = DoubleArray(CONTEXT_LAST - CONTEXT_FIRST + 1)
    private val lowContext = DoubleArray(CONTEXT_FIRST - LOW_FIRST + 1)
    private val pending = FloatArray(FRAME)
    private var filled = 0
    private var frame = 0L
    private val levels = DoubleArray(LEVEL_FRAMES)
    private val beepRun = Run(MAXIMUM_BEEP_FRAMES, OTHER_SOUND_SECONDS)
    private val toneRun = Run(0, OTHER_SOUND_SECONDS)
    private val lowRun = Run(0, LOW_SOUND_SECONDS)
    private val sounds = ArrayList<Sound>()

    private class Sound(val start: Double, val end: Double, val bin: Int, val beep: Boolean)

    private class Run(capacity: Int, val shortest: Double) {
        var start = -1L
        var last = -1L
        val bins = IntArray(capacity)
        var count = 0

        fun extend(now: Long, bin: Int) {
            if (start < 0) start = now
            last = now
            if (count < bins.size) bins[count] = bin
            count++
        }

        fun clear() {
            start = -1
            last = -1
            count = 0
        }
    }

    fun add(chunk: FloatArray): Boolean {
        if (chunk.isEmpty()) {
            reset()
            return false
        }
        var heard = false
        for (sample in chunk) {
            pending[filled++] = sample
            if (filled == FRAME) {
                if (step()) heard = true
                pending.copyInto(pending, 0, HOP, FRAME)
                filled = FRAME - HOP
            }
        }
        return heard
    }

    private fun reset() {
        filled = 0
        frame = 0
        levels.fill(Double.NEGATIVE_INFINITY)
        beepRun.clear()
        toneRun.clear()
        lowRun.clear()
        sounds.clear()
    }

    init {
        levels.fill(Double.NEGATIVE_INFINITY)
    }

    private fun step(): Boolean {
        for (i in 0 until FRAME) {
            val j = reversed[i]
            real[j] = pending[i] * window[i]
            imaginary[j] = 0.0
        }
        fft()
        for (bin in power.indices) power[bin] = real[bin] * real[bin] + imaginary[bin] * imaginary[bin] + TINY
        var bandBin = BAND_FIRST
        for (bin in BAND_FIRST..BAND_LAST) if (power[bin] > power[bandBin]) bandBin = bin
        var wideBin = CONTEXT_FIRST
        for (bin in CONTEXT_FIRST..CONTEXT_LAST) if (power[bin] > power[wideBin]) wideBin = bin
        var lowBin = LOW_FIRST
        for (bin in LOW_FIRST..CONTEXT_FIRST) if (power[bin] > power[lowBin]) lowBin = bin
        power.copyInto(context, 0, CONTEXT_FIRST, CONTEXT_LAST + 1)
        context.sort()
        val floor = context[context.size / 2]
        power.copyInto(lowContext, 0, LOW_FIRST, CONTEXT_FIRST + 1)
        lowContext.sort()
        val lowFloor = lowContext[lowContext.size / 2]
        val now = frame
        val level = 10 * log10(power[bandBin])
        val loudest = levels.max()
        levels[(now % LEVEL_FRAMES).toInt()] = level
        // Within reach of the loudest beep of the last few seconds: a beep's
        // echo stays a clear tone in the gaps, but far quieter. Another tone
        // must be about as loud as the beeps to break their pattern, so talk or
        // music under the alarm does not.
        val beep = isTone(bandBin, floor, PROMINENCE_DB) && level > loudest - LEVEL_DROP_DB
        val tone = !beep && isTone(wideBin, floor, PROMINENCE_DB) && 10 * log10(power[wideBin]) > loudest - OTHER_TONE_DROP_DB
        val low = !beep && isTone(lowBin, lowFloor, LOW_PROMINENCE_DB) && 10 * log10(power[lowBin]) > loudest - OTHER_TONE_DROP_DB
        frame++
        track(beepRun, beep, now, bandBin, true)
        track(toneRun, tone, now, wideBin, false)
        track(lowRun, low, now, lowBin, false)
        return heardTwoRounds(now * SECONDS_PER_HOP)
    }

    private fun isTone(bin: Int, floor: Double, prominence: Double) =
        10 * log10(power[bin] / floor) > prominence && power[bin] >= power[bin - 1] && power[bin] >= power[bin + 1]

    private fun track(run: Run, on: Boolean, now: Long, bin: Int, beeps: Boolean) {
        if (on) {
            run.extend(now, bin)
        } else if (run.start >= 0 && now - run.last >= BRIDGED_FRAMES) {
            close(run, beeps)
        }
    }

    private fun close(run: Run, beeps: Boolean) {
        val frames = (run.last - run.start + 1).toInt()
        val seconds = frames * SECONDS_PER_HOP
        val start = run.start * SECONDS_PER_HOP
        val steady = beeps && frames <= run.bins.size && steadyPitch(run)
        val beep = steady && seconds in BEEP_SECONDS
        if (beep || seconds >= run.shortest) {
            val sound = Sound(start, start + seconds, if (beep) median(run) else 0, beep)
            var at = sounds.size
            while (at > 0 && sounds[at - 1].start > start) at--
            sounds.add(at, sound)
        }
        run.clear()
    }

    private fun steadyPitch(run: Run): Boolean {
        val bins = run.bins.copyOf(run.count).also { it.sort() }
        val trim = bins.size / 3
        return bins[bins.size - 1 - trim].toDouble() / bins[trim] <= STEADY_PITCH
    }

    private fun median(run: Run) = run.bins.copyOf(run.count).also { it.sort() }[run.count / 2]

    private fun heardTwoRounds(now: Double): Boolean {
        while (sounds.isNotEmpty() && now - sounds.first().start > KEPT_SECONDS) sounds.removeAt(0)
        var previous: Sound? = null
        var previousAt = -1
        for (k in 0..sounds.size - 3) {
            val a = sounds[k]
            val b = sounds[k + 1]
            val c = sounds[k + 2]
            if (!a.beep || !b.beep || !c.beep) continue
            if (b.start - a.start !in SPACING_SECONDS || c.start - b.start !in SPACING_SECONDS) continue
            if (b.start - a.end !in GAP_SECONDS || c.start - b.end !in GAP_SECONDS) continue
            if (!samePitch(a.bin, b.bin, c.bin)) continue
            val after = if (k + 3 < sounds.size) minOf(sounds[k + 3].start, soundingSince(now)) else soundingSince(now)
            if (after - c.start < PAUSE_SECONDS) continue
            if (previous != null && previousAt + 3 == k && a.start - previous.start in CYCLE_SECONDS && samePitch(previous.bin, a.bin, a.bin)) {
                sounds.clear()
                return true
            }
            previous = a
            previousAt = k
        }
        return false
    }

    private fun samePitch(a: Int, b: Int, c: Int) = maxOf(a, b, c).toDouble() / minOf(a, b, c) <= SAME_PITCH

    private fun soundingSince(now: Double): Double {
        var since = now
        if (beepRun.start >= 0) since = minOf(since, beepRun.start * SECONDS_PER_HOP)
        if (toneRun.start >= 0) since = minOf(since, toneRun.start * SECONDS_PER_HOP)
        if (lowRun.start >= 0) since = minOf(since, lowRun.start * SECONDS_PER_HOP)
        return since
    }

    private fun fft() {
        var length = 2
        while (length <= FRAME) {
            val half = length / 2
            val stride = FRAME / length
            for (start in 0 until FRAME step length) {
                for (k in 0 until half) {
                    val wr = cosines[k * stride]
                    val wi = sines[k * stride]
                    val p = start + k
                    val q = p + half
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
        private const val FRAME_BITS = 9
        private const val FRAME = 1 shl FRAME_BITS
        private const val HOP = 256
        private const val SECONDS_PER_HOP = HOP.toDouble() / RATE
        private const val BAND_FIRST = 2_000 * FRAME / RATE
        private const val BAND_LAST = 4_500 * FRAME / RATE
        private const val LOW_FIRST = 300 * FRAME / RATE
        private const val CONTEXT_FIRST = 1_000 * FRAME / RATE
        private const val CONTEXT_LAST = 7_000 * FRAME / RATE
        private const val PROMINENCE_DB = 20.0
        private const val LOW_PROMINENCE_DB = 30.0
        private const val LEVEL_DROP_DB = 10.0
        private const val OTHER_TONE_DROP_DB = 3.0
        private const val LEVEL_FRAMES = 250
        private const val BRIDGED_FRAMES = 5
        private const val TINY = 1e-12
        private val BEEP_SECONDS = 0.38..0.72
        private const val MAXIMUM_BEEP_FRAMES = 64
        private const val OTHER_SOUND_SECONDS = 0.1
        private const val LOW_SOUND_SECONDS = 0.25
        private const val STEADY_PITCH = 1.1
        private val SPACING_SECONDS = 0.80..1.15
        private val GAP_SECONDS = 0.3..0.65
        private const val SAME_PITCH = 1.06
        private const val PAUSE_SECONDS = 1.6
        private val CYCLE_SECONDS = 3.2..4.6
        private const val KEPT_SECONDS = 14.0
    }
}
