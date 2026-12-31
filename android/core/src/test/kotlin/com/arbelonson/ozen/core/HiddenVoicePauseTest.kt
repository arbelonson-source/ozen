package com.arbelonson.ozen.core

import java.util.UUID
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import kotlinx.coroutines.test.runTest

/** A short silence after a hidden reader is shown again or deleted. */
class HiddenVoicePauseTest {
    private enum class Ending {
        /** The recognizer ends the reader's only line after the silence. */
        ENDPOINT,

        /** The edit comes before the end of the sentence has been checked. */
        UNCHECKED_END,

        /** The reader paused earlier too, so a second line carries the rest. */
        NEW_LINE,

        /** The first words were already waiting when the person made the edit. */
        HELD_PREVIEW,

        /** A guest's unfinished line is on screen and the reader's words join it. */
        GUEST_LINE,
    }

    @Test fun aTimedEndpointCannotBringBackTheReader() = everyWay(Ending.ENDPOINT, timed = true)

    @Test fun aTimedUncheckedEndCannotBringBackTheReader() = everyWay(Ending.UNCHECKED_END, timed = true)

    @Test fun anUntimedUncheckedEndCannotBringBackTheReader() = everyWay(Ending.UNCHECKED_END, timed = false)

    @Test fun aTimedNewLineCannotBringBackTheReader() = everyWay(Ending.NEW_LINE, timed = true)

    @Test fun aTimedPreviewCannotBringBackTheReader() = everyWay(Ending.HELD_PREVIEW, timed = true)

    @Test fun anUntimedEndpointCannotBringBackTheReader() = everyWay(Ending.ENDPOINT, timed = false)

    @Test fun anUntimedNewLineCannotBringBackTheReader() = everyWay(Ending.NEW_LINE, timed = false)

    @Test fun anUntimedPreviewCannotBringBackTheReader() = everyWay(Ending.HELD_PREVIEW, timed = false)

    @Test fun aTimedReaderCannotJoinAGuestLine() = everyWay(Ending.GUEST_LINE, timed = true)

    @Test fun anUntimedReaderCannotJoinAGuestLine() = everyWay(Ending.GUEST_LINE, timed = false)

    private fun everyWay(ending: Ending, timed: Boolean) {
        val failures = mutableListOf<String>()
        val starts = if (ending == Ending.GUEST_LINE) listOf(true) else listOf(false, true)
        for (delete in listOf(false, true)) for (guestFirst in starts) for (noisy in listOf(false, true)) {
            try {
                check(ending, timed, delete, guestFirst, noisy)
            } catch (error: AssertionError) {
                failures.add("delete $delete, guest first $guestFirst, noisy $noisy: ${error.message}")
            }
        }
        assertTrue(failures.isEmpty(), failures.joinToString("\n"))
    }

    private fun check(ending: Ending, timed: Boolean, delete: Boolean, guestFirst: Boolean, noisy: Boolean) = runTest {
        val audio = FakeAudioCapturer()
        val engine = FakeEngine()
        engine.reportsSpeechPositions = timed
        val pipeline = captionPipeline(audio, { engine })
        val reader = SpeakerProfile(name = "Reader", embedding = floatArrayOf(1f, 0f, 0f), hidden = true)
        pipeline.enroll(reader)
        val states = mutableListOf<List<String>>()
        val alerts = mutableListOf<String>()
        pipeline.onCaptionsChanged = { states.add(pipeline.segments.map { it.text }) }
        pipeline.onKeywordHits = { _, line -> alerts.add(line.text) }
        pipeline.start(AppSettings.default.apply {
            speakerProfiles = listOf(reader)
            keywordAlerts = listOf(KeywordAlert(phrase = "Dana"))
        })
        var position = 0
        var received = 0

        fun hear(times: Int, chunk: () -> FloatArray) {
            repeat(times) {
                val next = chunk()
                position += next.size
                audio.push(next)
                testScheduler.runCurrent()
            }
            assertEquals(position, engine.samplesSeen.size)
        }

        fun speak(level: Float): IntRange {
            val start = position
            val before = pipeline.speakerClusters.sumOf { it.sampleCount }
            hear(2) { FloatArray(24_000) { level } }
            assertEquals(before + 2, pipeline.speakerClusters.sumOf { it.sampleCount })
            return start until position
        }

        // Quiet enough that nobody is talking, with the odd louder sample every
        // real microphone has. A silence of exact zeros hides mistakes here.
        // Below zero, because the fake voice model takes the rest for the reader.
        fun silence() = hear(8) { FloatArray(1_600) { if (!noisy) 0f else if (it % 10 == 0) -0.002f else -0.0003f } }

        fun write(text: String, speech: IntRange, id: UUID = UUID.randomUUID(), final: Boolean = true) {
            // The phone's recognizer ends a line 0.3 s into the silence after it.
            val end = minOf(speech.last + 1 + 4_800, position)
            engine.emit(TranscriptToken(
                id, text, final, virtualNow(),
                speechStartSample = speech.first.takeIf { timed }, speechEndSample = end.takeIf { timed },
            ))
            testScheduler.runCurrent()
            assertEquals(++received, pipeline.stats.tokensReceived)
        }

        try {
            val line = UUID.randomUUID()
            val question = "When is Dana coming to see us"
            var expected = emptyList<String>()
            var earlier: IntRange? = null
            if (guestFirst) {
                val speech = speak(-0.5f)
                if (ending == Ending.GUEST_LINE) {
                    write(question, speech, line, final = false)
                    testScheduler.advanceTimeBy(4_100)
                    testScheduler.runCurrent()
                    earlier = speech
                } else {
                    silence()
                    write(question, speech)
                }
                expected = listOf(question)
            }
            assertEquals(expected, pipeline.segments.map { it.text })
            states.clear()

            var first = speak(0.5f)
            if (ending == Ending.UNCHECKED_END) {
                hear(1) { FloatArray(8_000) { 0.5f } }
                first = first.first until position
            }
            if (ending == Ending.HELD_PREVIEW) write("Dana is", first, line, final = false)
            var rest: IntRange? = null
            if (ending == Ending.NEW_LINE || ending == Ending.HELD_PREVIEW) {
                silence()
                rest = speak(0.5f)
            }
            if (delete) pipeline.forgetSpeakerName(reader.name)
            pipeline.setSpeakerProfiles(if (delete) emptyList() else listOf(reader.copy(hidden = false)))
            silence()
            if (earlier != null) {
                write("$question Dana is coming tomorrow", earlier.first..first.last, line)
            } else {
                write("Dana is coming tomorrow", first, line)
            }
            rest?.let { write("Dana will bring the cake", it) }
            assertEquals(expected, pipeline.segments.map { it.text })

            val reply = "Tell Dana that lunch is ready"
            val answer = speak(-0.5f)
            silence()
            write(reply, answer)
            val shown = expected + reply
            assertEquals(shown, pipeline.segments.map { it.text })
            pipeline.pause()
            assertTrue(states.all { it == expected || it == shown }, "$states")
            assertEquals(shown, alerts)
            assertEquals(pipeline.segments.map { it.id }, pipeline.keywordHits.map { it.segmentID })
            val record = TranscriptSessionRecord.make(
                from = pipeline.segments, speakerName = { null }, id = UUID.randomUUID(),
                startedAt = 0.0, endedAt = virtualNow(), engine = engine.kind, modelVariant = null, inputName = null,
            )
            assertEquals(shown, record.segments.map { it.text })
            assertEquals(shown.size, pipeline.committedLineCount)
        } finally {
            pipeline.stop()
        }
    }
}
