package com.arbelonson.ozen.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.delay
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.runTest

class CloudVoiceTimingTest {
    @Test fun lateGuest() = replies(false)
    @Test fun lateReader() = replies(true)

    private fun replies(readerFirst: Boolean) = runTest {
        val guest = "Avi will bring the tickets"
        val results = mutableListOf<Triple<List<String>, Set<String>, List<String>>>()
        for (gap in listOf(10, 20, 40, 60)) {
            val reader = "Avi is reading the screen"
            val first = if (readerFirst) reader else guest
            val second = if (readerFirst) guest else reader
            val release = CompletableDeferred<Unit>()
            val http = FakeCloudHTTP(listOf(
                FakeCloudHTTP.Answer.Delayed {
                    release.await()
                    CloudHTTPResponse(200, """{"text":"$first"}""".toByteArray())
                },
                FakeCloudHTTP.Answer.Status(200, """{"text":"$second"}"""),
            ))
            val engine = CloudSpeechEngine(
                provider = CloudProvider.Groq, http = http, timeSource = testScheduler.timeSource,
                audioDispatcher = StandardTestDispatcher(testScheduler), apiKey = { "gsk-test" },
            )
            val audio = FakeAudioCapturer()
            val pipeline = captionPipeline(audio, { engine }, recovery = AutoRecoveryPolicy.disabled())
            val profile = SpeakerProfile(name = "Reader", embedding = floatArrayOf(1f, 0f, 0f), hidden = true)
            val alerts = mutableListOf<String>()
            val shown = mutableSetOf<String>()
            pipeline.onKeywordHits = { _, line -> alerts.add(line.text) }
            pipeline.onCaptionsChanged = { shown.addAll(pipeline.segments.map { it.text }) }
            pipeline.enroll(profile)
            pipeline.start(AppSettings.default.apply {
                this.engine = TranscriptionEngineKind.Cloud
                cloudProvider = CloudProvider.Groq
                speakerProfiles = listOf(profile)
                keywordAlerts = listOf(KeywordAlert(phrase = "Avi"))
            })
            try {
                suspend fun hear(level: Float, ticks: Int) = repeat(ticks) {
                    audio.push(FloatArray(1_600) { level })
                    delay(100)
                }
                val level = if (readerFirst) 0.5f else -0.5f
                hear(level, 30)
                hear(0f, gap)
                assertEquals(1, http.transcriptionRequests.size)
                hear(-level, 30)
                hear(0f, 2)
                release.complete(Unit)
                hear(0f, 10)
                assertTrue(eventually { pipeline.stats.tokensReceived == 2 })
                delay(4_100)
                results.add(Triple(pipeline.segments.map { it.text }, shown, alerts))
            } finally {
                release.complete(Unit)
                pipeline.stop()
            }
        }
        assertEquals(List(4) { Triple(listOf(guest), setOf(guest), listOf(guest)) }, results)
    }
}
