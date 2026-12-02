package com.arbelonson.ozen.core

import java.util.UUID
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotEquals
import kotlin.test.assertTrue
import kotlin.time.Duration.Companion.milliseconds
import kotlinx.coroutines.delay
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest

private val whisper = TranscriptionEngineKind.WhisperKit

private fun token(id: UUID, text: String, final: Boolean = false) =
    TranscriptToken(utteranceID = id, text = text, isFinal = final, timestamp = 1_000.0)

private suspend fun FakeAudioCapturer.window(voice: Float) {
    push(FloatArray(24_000) { voice })
    delay(200.milliseconds)
}

private suspend fun FakeEngine.say(id: UUID, text: String, final: Boolean = false) {
    emit(token(id, text, final))
    delay(50.milliseconds)
}

class CaptionPipelineSpeakerSplitTest {
    private val voiceA = 0.5f
    private val voiceB = -0.5f

    private fun TestScope.start(): Triple<CaptionPipeline, FakeAudioCapturer, FakeEngine> {
        val engine = FakeEngine()
        val (pipeline, audio, _) = makePipeline(engines = mapOf(whisper to engine))
        return Triple(pipeline, audio, engine)
    }

    @Test
    fun `an answer straight after a question with no pause becomes its own line for the other person`() = runTest {
        val (pipeline, audio, engine) = start()
        pipeline.start(AppSettings.default)
        val id = UUID.randomUUID()

        engine.say(id, "are you coming tonight")
        audio.window(voiceA)
        engine.say(id, "are you coming tonight yes I will")
        audio.window(voiceB)
        engine.say(id, "are you coming tonight yes I will be there")
        audio.window(voiceB)
        engine.say(id, "are you coming tonight yes I will be there at eight", final = true)

        val lines = pipeline.segments
        assertEquals(listOf("are you coming tonight", "yes I will be there at eight"), lines.map { it.text })
        assertTrue(lines.all { it.isCommitted })
        assertNotEquals(lines[0].speakerClusterID, lines[1].speakerClusterID)
        assertNotEquals(pipeline.displayName(lines[0]), pipeline.displayName(lines[1]))
    }

    @Test
    fun `someone cutting in mid sentence ends that line and starts theirs`() = runTest {
        val (pipeline, audio, engine) = start()
        pipeline.start(AppSettings.default)
        val id = UUID.randomUUID()

        engine.say(id, "I was going to tell you that")
        audio.window(voiceA)
        engine.say(id, "I was going to tell you that the")
        audio.window(voiceA)
        engine.say(id, "I was going to tell you that the wait stop")
        audio.window(voiceB)
        engine.say(id, "I was going to tell you that the wait stop that is wrong")
        audio.window(voiceB)
        engine.say(id, "I was going to tell you that the wait stop that is wrong", final = true)

        val lines = pipeline.segments
        assertEquals(2, lines.size)
        assertEquals("I was going to tell you that the", lines[0].text)
        assertEquals("wait stop that is wrong", lines[1].text)
        assertNotEquals(pipeline.displayName(lines[0]), pipeline.displayName(lines[1]))
    }

    @Test
    fun `one stray window of another voice neither splits the line nor renames it`() = runTest {
        val (pipeline, audio, engine) = start()
        pipeline.start(AppSettings.default)
        val id = UUID.randomUUID()

        engine.say(id, "this is one long sentence")
        audio.window(voiceA)
        engine.say(id, "this is one long sentence from one person")
        audio.window(voiceB)
        engine.say(id, "this is one long sentence from one person only")
        audio.window(voiceA)
        engine.say(id, "this is one long sentence from one person only really", final = true)

        val lines = pipeline.segments
        assertEquals(1, lines.size)
        assertEquals("this is one long sentence from one person only really", lines[0].text)
        assertEquals(pipeline.speakerClusters.minOf { it.id }, lines[0].speakerClusterID)
    }
}
