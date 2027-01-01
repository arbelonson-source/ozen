package com.arbelonson.ozen.core

import java.io.File
import kotlin.test.Test
import kotlin.test.assertEquals

class FinishedLinesTest {
    // One row per conversation, in 43 ms blocks: speech, gap, speech, soft tail.
    // Android remembers a 15-block gap on resumption. A row can yield two lines.
    // Each run starts cool, with no measured speed. All previews return words.
    // Private assumes an instant stop. Reserved budgets the full final window.
    private enum class Mode { Current, Interrupt, Private, Reserved, Wake }
    private class Times {
        val first = mutableListOf<Int>()
        val final = mutableListOf<Int>()
        var passes = 0
        var hits = 0
        var conflicts = 0
        fun report(): String {
            fun List<Int>.stats() = sorted().let { "${it[15]}/${it[29]}" }
            return "final=${final.stats()} first=${first.stats()} passes=$passes hits=$hits conflicts=$conflicts"
        }
    }

    @Test
    fun compare() {
        val cases = File(System.getProperty("ozen.fixtures"), "logic/finished-lines.txt").readLines()
        for (cost in listOf(100, 300, 1000, 3000)) {
            val before = Times()
            for (mode in Mode.entries) {
                val times = if (mode == Mode.Current) before else Times()
                for (row in cases) play(row.split(" ").map(String::toInt), cost, mode, times)
                assertEquals(31, times.final.size)
                assertEquals(31, times.first.size)
                val gains = before.final.zip(times.final) { x, y -> x - y }.sorted()
                println("timing $cost $mode ${times.report()} gain=${gains[15]} worse=${gains.count { it < 0 }}")
                if (mode == Mode.Reserved) assertEquals(0, times.conflicts)
            }
        }
    }

    private fun play(parts: List<Int>, cost: Int, mode: Mode, times: Times) {
        val (a, gap, b, soft) = parts + listOf(0, 0, 0)
        val length = a + gap + b + soft
        val starts = if (gap >= 15) listOf(0, a + gap) else listOf(0)
        val ends = if (gap >= 15) listOf(a, length) else listOf(length)
        val intake = AudioIntake(FramedVoiceScorer { input ->
            FloatArray(8) { frame -> if (input[64 + frame * 512 + 256] > 0f) 1f else 0f }
        }, 11200)
        val window = FinalPassWindow()
        var line = 0
        var next = 0
        var busyUntil = 0
        var finishing = 0
        var shown = false
        var last = 0
        var cached = 0
        var ready = 0
        var attempted = 0
        for (now in 0..(length * 43 + 20000)) {
            val arrival = now > 0 && now % 43 == 0
            if (arrival) {
                val i = now / 43 - 1
                val level = when {
                    i < a || i in a + gap until a + gap + b -> 0.2f
                    i in length - soft until length -> 0.0008f
                    else -> 0f
                }
                intake.append(FloatArray(688) { level })
            }
            if (busyUntil > now && !(arrival && mode == Mode.Interrupt && shown && finishing == 0)) continue
            if (busyUntil == 0 && now < next && !(arrival && mode == Mode.Wake)) continue
            if (busyUntil != 0 && now >= busyUntil) {
                if (!shown) times.first.add(now - starts[line] * 43)
                shown = true
                busyUntil = 0
                if (finishing > 0) {
                    times.final.add(now - ends[line] * 43)
                    if (++line == ends.size) return
                    intake.drop(finishing)
                    finishing = 0
                    shown = false
                    last = 0
                    cached = 0
                    attempted = 0
                }
            }
            val s = intake.status()
            next = now + 80
            val end = s.lastSpeechEnd ?: run {
                if (s.count > 8000) intake.drop(s.count - 8000)
                null
            } ?: continue
            next = now + 50
            val cut = UtteranceCut.lineEndAtPause(s.pauses, end, s.count, 11200, 4800, 412000, 2)
            if (cut != null) {
                if (intake.holdForQuietVoice(cut, 4800, 48000)) continue
                if (busyUntil > now) times.hits++
                finishing = UtteranceCut.finishedLine(s.count, cut, 4800, 412000, false).end
                if (cached == finishing) {
                    times.hits++
                    busyUntil = maxOf(now + 1, ready)
                } else {
                    times.passes++
                    busyUntil = now + cost
                }
                continue
            }
            if (busyUntil > now) continue
            val spacing = InferenceCadence.secondsBetweenLivePasses(DeviceHeat.Nominal, false, if (last == 0) null else cost / 1000.0)
            if (s.count - last >= (spacing * 16000).toInt() && end - (s.firstSpeechStart ?: end) >= 16000) {
                if (ready > now) {
                    times.conflicts++
                    cached = 0
                }
                window.recordLivePass(WhisperAudioContext.frames(s.count, false), cost / 1000.0)
                last = s.count
                times.passes++
                busyUntil = now + cost
            } else if (cost <= 300 && s.count - end >= 4800 && attempted != end && ready <= now) {
                val room = spacing - (s.count - last) / 16000.0
                val fits = shown && (window.fullWindowSeconds ?: Double.MAX_VALUE) <= room
                if (mode != Mode.Private && !(mode == Mode.Reserved && fits)) continue
                attempted = end
                cached = end + 4800
                ready = now + cost
                times.passes++
            }
        }
        error("unfinished $parts")
    }
}
