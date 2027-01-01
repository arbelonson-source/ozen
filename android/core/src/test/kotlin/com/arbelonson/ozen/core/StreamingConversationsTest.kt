package com.arbelonson.ozen.core

import kotlin.random.Random
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import kotlin.time.Duration.Companion.minutes
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.runTest

class StreamingConversationsTest {
    @Test
    fun randomizedLinesKeepEverySpokenSampleOnceInOrder() = runTest(timeout = 4.minutes) {
        val random = Random(1420)
        var wanted = FloatArray(0)
        var position = 0
        var opens = 0
        var closes = 0
        var warmup = true
        val ends = mutableListOf<Int>()
        val passes = StreamingPasses {
            opens++
            object : RecognitionLine {
                var closed = false
                var started = false
                override fun accept(audio: FloatArray, finish: Boolean): String {
                    check(!closed)
                    if (warmup) return ""
                    if (finish) {
                        check(audio.size == 24000 && audio.all { it == 0f })
                        ends.add(position)
                    } else {
                        for (sample in audio) {
                            if (!started) {
                                val index = sample.toRawBits() and 0xfffff
                                check(index >= position && (position until index).all { wanted[it] < 0.001f })
                                position = index
                                started = true
                            }
                            check(sample == wanted[position]) { "changed sample at $position" }
                            position++
                        }
                    }
                    return "word $position"
                }
                override fun close() {
                    check(!closed)
                    closed = true
                    closes++
                }
            }
        }
        val loader = object : WhisperModelLoader {
            override suspend fun load(languageCode: String, cellularDownloadAllowed: Boolean, progress: (EnginePreparationProgress) -> Unit) =
                WhisperLoadedModel(passes)
        }
        val engine = OnDeviceWhisperEngine("test", loader, passDispatcher = StandardTestDispatcher(testScheduler))
        assertEquals(EngineAvailability.Available, engine.prepare("he") {})
        warmup = false
        repeat(2000) { trial ->
            position = 0
            ends.clear()
            val pieces = buildList {
                add(-random.nextInt(25))
                if (trial % 10 != 0) repeat(random.nextInt(1, 5)) { part ->
                    add(if (part == 0 && trial % 23 == 1) 300 else random.nextInt(2, 32))
                    add(-random.nextInt(16))
                }
                if (trial % 3 == 1) add(random.nextInt(3, 20))
            }
            wanted = FloatArray(pieces.sumOf { kotlin.math.abs(it) } * 1600)
            var at = 0
            for (piece in pieces) repeat(kotlin.math.abs(piece) * 1600) {
                wanted[at] = Float.fromBits((if (piece > 0) 0x3f100000 else 0x33000000) + at)
                at++
            }
            val finals = engine.stream("he", flow {
                var sent = 0
                while (sent < wanted.size) {
                    val burst = if (trial % 4 == 0) random.nextInt(1, 90) else random.nextInt(1, 6)
                    val end = minOf(wanted.size, sent + burst * 1600)
                    emit(wanted.copyOfRange(sent, end))
                    sent = end
                    delay(random.nextLong(50, 500))
                }
            }).toList().filter { it.isFinal }
            assertEquals(opens, closes)
            assertEquals(ends, finals.map { it.speechEndSample })
            assertEquals(ends.map { "word $it" }, finals.map { it.text })
            assertTrue((position until wanted.size).all { wanted[it] < 0.001f }, "trial $trial")
        }
        engine.release()
    }
}
