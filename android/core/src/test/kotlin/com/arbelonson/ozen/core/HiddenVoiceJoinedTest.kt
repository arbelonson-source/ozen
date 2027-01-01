package com.arbelonson.ozen.core

import java.util.UUID
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import kotlinx.coroutines.test.runTest

class HiddenVoiceJoinedTest {
    @Test fun aReplyJoinsAReadersDraftBeforeOrAfterHidingEnds() = runTest {
        for (seed in 29 downTo 0) {
            val audio = FakeAudioCapturer()
            val engine = FakeEngine().apply { reportsSpeechPositions = true }
            val pipeline = captionPipeline(audio, { engine })
            val reader = SpeakerProfile(name = "Reader", embedding = floatArrayOf(1f, 0f, 0f), hidden = true)
            pipeline.enroll(reader)
            pipeline.start(AppSettings.default.apply { speakerProfiles = listOf(reader) })
            val id = UUID.randomUUID()
            var end = 0
            fun hear(level: Float, count: Int) {
                audio.push(FloatArray(count) { level })
                end += count
                testScheduler.runCurrent()
                assertEquals(end, engine.samplesSeen.size)
            }
            fun write(words: String, final: Boolean) {
                engine.emit(TranscriptToken(id, words, final, virtualNow(), speechStartSample = 0, speechEndSample = end))
                testScheduler.runCurrent()
            }
            fun edit() {
                if (seed % 2 == 0) {
                    pipeline.setSpeakerProfiles(listOf(reader.copy(hidden = false)))
                } else {
                    pipeline.forgetSpeakerName(reader.name)
                    pipeline.setSpeakerProfiles(emptyList())
                }
            }
            hear(0.5f, 24_000)
            hear(0.5f, 24_000)
            val draft = "Lunch is ready"
            write(draft, false)
            if (seed % 4 < 2) edit()
            val reply = seed < 16 || seed in 26..27
            if (seed < 20 || seed >= 24) hear(0f, 1_600 * (1 + seed * 7 % 6))
            val length = listOf(3, 8, 14, 15, 20, 40)[seed * 5 % 6]
            if (reply || seed >= 20) hear(if (reply || seed >= 28) -0.5f else 0.5f, length * 1_600)
            if (seed % 4 >= 2) edit()
            assertTrue(pipeline.segments.isEmpty())
            hear(0f, 4_800)
            val final = when (seed) {
                28, 29 -> "Lunch is served Yes please"
                26, 27 -> "Dinner is ready Yes please"
                24, 25 -> draft
                else -> if (reply) "$draft Yes please" else "$draft now"
            }
            write(final, true)
            assertEquals(if (reply) listOf("Yes please") else emptyList(), pipeline.segments.map { it.text }, "seed $seed")
            assertEquals(if (reply) 1 else 0, pipeline.committedLineCount)
            pipeline.stop()
        }
    }
}
