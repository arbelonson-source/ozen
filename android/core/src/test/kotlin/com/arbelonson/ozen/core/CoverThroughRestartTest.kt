package com.arbelonson.ozen.core

import java.io.File
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.async
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive

class CoverThroughRestartTest {
    private val cases = Json.parseToJsonElement(
        File(System.getProperty("ozen.fixtures"), "logic/cover-through-restart.json").readText(Charsets.UTF_8),
    ).jsonObject.getValue("cases").jsonArray.map { it.jsonObject }

    private fun chosen(language: UILanguage) = AppSettings.default.apply {
        engine = TranscriptionEngineKind.WhisperKit
        spokenLanguage = language
    }

    private fun refusal() = EngineAvailability.unavailable(EngineUnavailability.Kind.LanguageNotSupportedOnDevice, "not on this phone")

    @Test
    fun `every shared case of captions starting again behind the cover`() = runTest {
        assertTrue(cases.size >= 6)
        for (entry in cases) run(entry, this)
    }

    private suspend fun run(entry: JsonObject, scope: TestScope) {
        val name = entry.getValue("name").jsonPrimitive.content
        val cover = entry.getValue("cover").jsonPrimitive.content
        val onWiFi = entry.getValue("network").jsonPrimitive.content == "wifi"
        val language = UILanguage.fromRawValue(entry.getValue("language").jsonPrimitive.content)!!
        val expect = entry.getValue("expect").jsonObject
        val builtIn = FakeEngine(TranscriptionEngineKind.AppleSpeech, availability = if (cover == "starter") refusal() else EngineAvailability.Available)
        val gate = PrepareGate()
        val model = FakeEngine(TranscriptionEngineKind.WhisperKit).apply {
            pendingDownload = 574
            duringPrepare = { pendingDownload = null }
            prepareGate = gate
        }
        val starter = FakeEngine(TranscriptionEngineKind.WhisperKit)
        val network = FakeNetworkMonitor(if (onWiFi) NetworkConditions.wifi else NetworkConditions.cellular)
        val pipeline = scope.captionPipeline(
            audio = FakeAudioCapturer(),
            engineFactory = { settings ->
                when {
                    settings.engine == TranscriptionEngineKind.AppleSpeech -> builtIn
                    settings.phoneModel.file == StarterModel.BASE_FILE -> starter
                    else -> model
                }
            },
            recovery = AutoRecoveryPolicy.disabled(),
            network = network,
        )
        pipeline.networkFirstReportWaitSeconds = 0.3
        pipeline.handOverCheckSeconds = 0.02
        pipeline.switchBackBreathWaitSeconds = 0.3
        pipeline.builtInCoversFirstDownload = true
        pipeline.starterCoversFirstDownload = true

        pipeline.start(chosen(UILanguage.English))
        if (!onWiFi) pipeline.captionWithBuiltInWhileWaiting(chosen(UILanguage.English))
        val held = if (onWiFi) 1 else 0
        assertTrue(eventually { pipeline.phase == PipelinePhase.Listening && pipeline.isCoveringForCloud && model.heldPrepares == held }, "$name: the cover never captioned")
        assertEquals(cover == "starter", pipeline.coversWithStarter, "$name: the wrong cover")
        if (entry["builtInRefuses"]?.jsonPrimitive?.boolean == true) builtIn.availability = refusal()

        val restarting = scope.async { pipeline.restart(chosen(language)) }
        assertTrue(eventually { pipeline.stats.engineRestarts >= 1 }, "$name: captions never started again")
        val captions = eventually(3.seconds) {
            pipeline.phase == PipelinePhase.Listening && pipeline.isCoveringForCloud && pipeline.activeSettings?.spokenLanguage == language
        }
        when (expect.getValue("during").jsonPrimitive.content) {
            "builtIn" -> {
                assertTrue(captions, "$name: captions went off until the download ends: ${pipeline.phase}")
                assertTrue(pipeline.activeEngineKind == TranscriptionEngineKind.AppleSpeech && !pipeline.coversWithStarter, "$name: not the built-in recognition")
            }
            "starter" -> {
                assertTrue(captions, "$name: captions went off until the download ends: ${pipeline.phase}")
                assertTrue(pipeline.coversWithStarter && pipeline.activeSettings?.phoneModel?.file == StarterModel.BASE_FILE, "$name: not the starter model")
            }
            else -> assertFalse(captions || pipeline.phase.isListening, "$name: expected captions to wait for the download: ${pipeline.phase}")
        }
        assertEquals(expect.getValue("modelPrepares").jsonPrimitive.int, model.prepareCount, "$name: how often the model was prepared")
        assertTrue(model.heldPrepares <= 1, "$name: the same model was prepared twice at once")

        if (!onWiFi) network.change(NetworkConditions.wifi)
        assertTrue(eventually { model.heldPrepares == 1 }, "$name: the model never began to get ready")
        gate.open()
        restarting.await()
        val handedOver = eventually {
            pipeline.phase == PipelinePhase.Listening && !pipeline.isCoveringForCloud && pipeline.activeEngineKind == TranscriptionEngineKind.WhisperKit &&
                pipeline.activeSettings?.phoneModel?.file != StarterModel.BASE_FILE && pipeline.activeSettings?.spokenLanguage == language
        }
        assertTrue(handedOver, "$name: the chosen model never took over in the new language: ${pipeline.phase}")
        pipeline.stop()
    }
}
