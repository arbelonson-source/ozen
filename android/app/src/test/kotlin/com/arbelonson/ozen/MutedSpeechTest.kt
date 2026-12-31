package com.arbelonson.ozen

import com.arbelonson.ozen.core.CallSound
import com.arbelonson.ozen.core.RecordedTime
import kotlin.test.Test
import kotlin.test.assertTrue

class MutedSpeechTest {
    private val onItsWay = ArrayDeque<Short>()
    private var late = 0
    private val waiting = ArrayDeque<Short>()
    private val capacity = 6_400
    private var clock = 0L
    private var spoken: Short = MUTED
    private val sent = mutableListOf<Float>()
    private val call = CallSound(now = { clock }) { samples -> sent += samples.toList() }

    private fun pass(samples: Int) = repeat(samples) {
        clock += 62_500
        onItsWay.addLast(spoken)
        if (onItsWay.size <= late) return@repeat
        val next = onItsWay.removeFirst()
        if (waiting.size < capacity) waiting.addLast(next)
    }

    private fun run(reads: Int, afterRead: (Int) -> Unit) {
        val time = RecordedTime(AndroidAudioCapture.RATE, AndroidAudioCapture.mostOnItsWay(capacity))
        var done = 0
        CaptureLoop(
            first = "microphone",
            seen = 0,
            version = { 0 },
            serves = { true },
            open = { null },
            read = { _, buffer ->
                time.reading(clock)
                while (waiting.size < buffer.size) pass(1)
                for (at in buffer.indices) buffer[at] = waiting.removeFirst()
                done += 1
                afterRead(done)
                buffer.size
            },
            retire = {},
            adopted = {},
            heard = { _, buffer, count -> call.sendRoom(FloatArray(count) { buffer[it] / 32_768f }, time.began(clock, count, null)) },
            running = { done < reads },
            now = { clock / 1_000_000 },
        ).run()
    }

    private fun unmuteAndSleep() {
        call.sendsRoom = true
        spoken = OPEN
        pass(48_000)
    }

    @Test
    fun aReaderThatSleptAcrossTheUnmuteSendsNothingSaidBefore() {
        run(reads = 20) { if (it == 5) unmuteAndSleep() }
        assertTrue(sent.isNotEmpty() && sent.all { it == OPEN / 32_768f }, "sent ${sent.distinct()}")
    }

    @Test
    fun aFullBufferFromLongBeforeTheUnmuteIsNotSentEither() {
        run(reads = 20) {
            if (it != 5) return@run
            pass(160_000)
            unmuteAndSleep()
        }
        assertTrue(sent.isNotEmpty() && sent.all { it == OPEN / 32_768f }, "sent ${sent.distinct()}")
    }

    @Test
    fun aDelayNobodyCanKnowAboutLetsNothingOutEither() {
        late = 17_600
        run(reads = 60) {
            if (it != 20) return@run
            call.sendsRoom = true
            spoken = OPEN
        }
        assertTrue(sent.isNotEmpty() && sent.all { it == OPEN / 32_768f }, "sent ${sent.distinct()}")
    }

    private companion object {
        const val MUTED: Short = 8_192
        const val OPEN: Short = 16_384
    }
}
