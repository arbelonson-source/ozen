package com.arbelonson.ozen.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue
import kotlinx.coroutines.async
import kotlinx.coroutines.test.runTest

class CaptionPipelineEnrollmentSettingsTest {
    @Test
    fun `choosing local captions before the sample ends keeps the queued request off the cloud`() = runTest {
        for (paused in listOf(false, true)) {
            val cloud = FakeEngine(kind = TranscriptionEngineKind.Cloud)
            val (pipeline, audio, _) = makePipeline(engines = mapOf(TranscriptionEngineKind.Cloud to cloud))
            if (paused) {
                pipeline.start(AppSettings.default)
                pipeline.pause()
            }

            var current = AppSettings.default.apply { engine = TranscriptionEngineKind.Cloud }
            pipeline.settingsAfterVoiceSample = { current }
            val recording = async { pipeline.captureEnrollmentSamples(0.5) }
            assertTrue(eventually { pipeline.isRecordingVoice && audio.isCapturing })
            if (paused) pipeline.resume(current) else pipeline.start(current)
            assertTrue(pipeline.startsAfterVoiceSample)
            assertFalse(pipeline.isOff)
            current = AppSettings.default.apply { languageCode = "de" }
            if (paused) pipeline.settingsChangedWhilePaused()
            audio.push(FloatArray(8_000) { 0.1f })

            assertEquals(8_000, recording.await().size)
            assertFalse(pipeline.startsAfterVoiceSample)
            assertEquals(PipelinePhase.Listening, pipeline.phase)
            assertEquals(TranscriptionEngineKind.WhisperKit, pipeline.activeEngineKind)
            assertEquals("de", pipeline.activeSettings?.languageCode)
            assertEquals(0, cloud.prepareCount)
        }
    }
}
