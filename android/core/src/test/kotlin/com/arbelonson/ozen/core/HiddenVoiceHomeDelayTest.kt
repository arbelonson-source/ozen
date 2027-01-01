package com.arbelonson.ozen.core

import java.io.File
import java.net.URI
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import kotlinx.coroutines.delay
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive

class HiddenVoiceHomeDelayTest {
    @Test
    fun `late words are judged by the audio sent before and after five seconds`() = runTest {
        val file = File(System.getProperty("ozen.fixtures"), "logic/home-history.json")
        val failures = mutableListOf<String>()
        for (item in Json.parseToJsonElement(file.readText()).jsonArray.map { it.jsonObject }) {
            lateinit var socket: ScriptedSocket
            val computer = object : HomeServerConnecting {
                override suspend fun open(url: URI): HomeServerSocket = ScriptedSocket(SCRIPTED_READY).also { socket = it }
            }
            val audio = FakeAudioCapturer()
            val pipeline = captionPipeline(
                audio = audio,
                engineFactory = { HomeServerEngine(it.homeServerAddress, { "code" }, computer, timeSource = testScheduler.timeSource) },
                embedder = FakeEmbedder(),
                recovery = AutoRecoveryPolicy.disabled(),
                audioWatchdog = AudioStallWatchdog.disabled,
            )
            val settings = AppSettings.default
            settings.engine = TranscriptionEngineKind.HomeServer
            settings.homeServerAddress = "10.0.0.5"
            if (item["hide"]?.jsonPrimitive?.boolean == true) {
                val reader = SpeakerProfile(name = "Reader", embedding = floatArrayOf(1f, 0f, 0f), hidden = true)
                settings.speakerProfiles = listOf(reader)
                pipeline.enroll(reader)
            }
            val privateLines = mutableSetOf<java.util.UUID>()
            pipeline.onPrivateLine = { privateLines.add(it) }
            pipeline.start(settings)
            try {
                repeat(90) { tick ->
                    if (tick == 50) {
                        when {
                            item["clear"]?.jsonPrimitive?.boolean == true -> pipeline.clearTranscript()
                            item["new"]?.jsonPrimitive?.boolean == true -> pipeline.startNewConversation()
                            else -> pipeline.historySavingResumed()
                        }
                    }
                    audio.push(FloatArray(1_600) { if (tick >= 70) -0.5f else 0f })
                    delay(100)
                }
                assertEquals(288_000, socket.sentBytes)
                val words = "The train leaves tomorrow morning"
                val base = Json.parseToJsonElement(scriptedText(0, words, final = true)).jsonObject
                for ((i, frame) in item.getValue("frames").jsonArray.withIndex()) {
                    socket.deliver(JsonObject(base + frame.jsonObject).toString())
                    assertTrue(eventually { pipeline.stats.tokensReceived == i + 1 })
                }
                if (!eventually { pipeline.segments.map { it.text } == listOf(words) }) {
                    failures.add("${item["name"]} shown=${pipeline.segments.map { it.text }}")
                    continue
                }
                val saved = pipeline.segments.single().id !in privateLines
                if (saved != item.getValue("save").jsonPrimitive.boolean) failures.add("${item["name"]} saved=$saved")
            } finally {
                pipeline.stop()
            }
        }
        assertTrue(failures.isEmpty(), failures.toString())
    }

    @Test
    fun `a late guest caption keeps its own voice when the reader spoke next`() = runTest {
        delayedFinals(readerFirst = false)
    }

    @Test
    fun `a late reader caption never borrows the guest voice that followed it`() = runTest {
        delayedFinals(readerFirst = true)
    }

    @Test
    fun `a delayed private sentence stays out of history when no reader is hidden`() = runTest {
        delayedFinals(readerFirst = true, resumeSaving = true)
    }

    @Test
    fun aTimedReaderFinalStillHasItsVoiceAfterLongSilence() = runTest {
        delayedFinals(readerFirst = true, extraQuiet = 310)
    }

    private suspend fun TestScope.delayedFinals(readerFirst: Boolean, resumeSaving: Boolean = false, extraQuiet: Int = 0) {
        lateinit var socket: ScriptedSocket
        val computer = object : HomeServerConnecting {
            override suspend fun open(url: URI): HomeServerSocket = ScriptedSocket(SCRIPTED_READY).also { socket = it }
        }
        val audio = FakeAudioCapturer()
        val pipeline = captionPipeline(
            audio = audio,
            engineFactory = { HomeServerEngine(it.homeServerAddress, { "code" }, computer, timeSource = testScheduler.timeSource) },
            embedder = FakeEmbedder(),
            recovery = AutoRecoveryPolicy.disabled(),
        )
        val reader = SpeakerProfile(name = "Dana", embedding = floatArrayOf(1f, 0f, 0f), hidden = !resumeSaving)
        val settings = AppSettings.default
        settings.engine = TranscriptionEngineKind.HomeServer
        settings.homeServerAddress = "10.0.0.5"
        settings.speakerProfiles = listOf(reader)
        settings.keywordAlerts = listOf(KeywordAlert(phrase = "Avi"))
        val shown = mutableListOf<List<String>>()
        val alerts = mutableListOf<String>()
        val privateLines = mutableSetOf<java.util.UUID>()
        pipeline.onPrivateLine = { privateLines.add(it) }
        pipeline.onCaptionsChanged = { shown.add(pipeline.segments.map { it.text }) }
        pipeline.onKeywordHits = { _, line -> alerts.add(line.text) }
        pipeline.enroll(reader)
        pipeline.start(settings)
        try {
            val first = if (readerFirst) 0.5f else -0.5f
            repeat(80 + extraQuiet) { tick ->
                if (resumeSaving && tick == 33) pipeline.historySavingResumed()
                val level = when (tick) {
                    in 0..29 -> first
                    in (40 + extraQuiet)..(74 + extraQuiet) -> -first
                    else -> if (extraQuiet > 0) 0.0001f else 0f
                }
                audio.push(FloatArray(1_600) { level })
                delay(100)
            }
            assertEquals((80 + extraQuiet) * 1_600 * 2, socket.sentBytes)
            assertEquals(80 + extraQuiet, pipeline.stats.audioChunksReceived)
            val guest = "The train leaves tomorrow morning"
            val hidden = "Avi has the tickets for tonight"
            val lines = if (readerFirst) listOf(hidden, guest) else listOf(guest, hidden)
            for ((index, end) in listOf(3.3, 7.8 + extraQuiet / 10.0).withIndex()) {
                socket.deliver("""{"type":"text","utterance":$index,"text":"${lines[index]}","final":true,"end_s":$end}""")
                assertTrue(eventually { pipeline.stats.tokensReceived == index + 1 })
            }
            delay(4_100)
            if (resumeSaving) {
                assertEquals(lines, pipeline.segments.map { it.text })
                assertEquals(setOf(pipeline.segments.first().id), privateLines)
                return
            }
            assertEquals(listOf(guest), pipeline.segments.map { it.text })
            assertTrue(pipeline.segments.single().isSettled)
            assertEquals(1, pipeline.committedLineCount)
            assertTrue(shown.any { it == listOf(guest) })
            assertTrue(shown.all { it.isEmpty() || it == listOf(guest) }, "Caption snapshots: $shown")
            assertTrue(alerts.isEmpty(), "Reader triggered a keyword alert: $alerts")
            assertTrue(pipeline.keywordHits.isEmpty())
        } finally {
            pipeline.stop()
        }
    }
}
