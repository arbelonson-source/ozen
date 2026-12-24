package com.arbelonson.ozen.core

import java.io.File
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotEquals
import kotlin.test.assertTrue
import kotlin.time.Duration.Companion.milliseconds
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
    private val table = Json.parseToJsonElement(
        File(System.getProperty("ozen.fixtures"), "logic/cover-through-restart.json").readText(Charsets.UTF_8),
    ).jsonObject
    private val cases = table.getValue("cases").jsonArray.map { it.jsonObject }
    private val duringTheCheck = table.getValue("duringTheCheck").jsonArray.map { it.jsonObject }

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

    @Test
    fun `every shared case of something happening while the restart asks the built-in recognition`() = runTest {
        assertTrue(duringTheCheck.size >= 6)
        for (entry in duringTheCheck) runDuringTheCheck(entry, this)
    }

    private suspend fun runDuringTheCheck(entry: JsonObject, scope: TestScope) {
        val name = entry.getValue("name").jsonPrimitive.content
        val language = UILanguage.fromRawValue(entry.getValue("language").jsonPrimitive.content)!!
        val meanwhile = entry.getValue("meanwhile").jsonPrimitive.content
        val expect = entry.getValue("expect").jsonObject
        val builtIn = FakeEngine(TranscriptionEngineKind.AppleSpeech)
        val modelGate = PrepareGate()
        val model = FakeEngine(TranscriptionEngineKind.WhisperKit).apply {
            pendingDownload = 574
            duringPrepare = { pendingDownload = null }
            prepareGate = modelGate
        }
        val audio = FakeAudioCapturer()
        val pipeline = scope.captionPipeline(
            audio = audio,
            engineFactory = { settings -> if (settings.engine == TranscriptionEngineKind.AppleSpeech) builtIn else model },
            recovery = AutoRecoveryPolicy.disabled(),
            network = FakeNetworkMonitor(NetworkConditions.wifi),
        )
        pipeline.networkFirstReportWaitSeconds = 0.3
        pipeline.handOverCheckSeconds = 0.02
        pipeline.switchBackBreathWaitSeconds = 0.3
        pipeline.builtInCoversFirstDownload = true

        pipeline.start(chosen(UILanguage.English))
        assertTrue(eventually { pipeline.phase == PipelinePhase.Listening && pipeline.isCoveringForCloud && model.heldPrepares == 1 }, "$name: the built-in recognition never covered")
        val checkGate = PrepareGate()
        builtIn.prepareGate = checkGate
        val request = chosen(language).apply {
            if (meanwhile == "soundAlertsOn") soundAlerts = SoundAlertPreferences(isEnabled = false)
            if (meanwhile == "cellularDownloadsOff") allowCellularModelDownload = true
        }
        val restarting = scope.async { pipeline.restart(request) }
        assertTrue(eventually { builtIn.heldPrepares == 1 }, "$name: the restart never asked the built-in recognition")
        builtIn.prepareGate = null
        var recording: kotlinx.coroutines.Deferred<FloatArray>? = null
        var restartsAtResume = -1
        var resuming: kotlinx.coroutines.Deferred<Unit>? = null
        when (meanwhile) {
            "pause" -> pipeline.pause()
            "voiceSample", "pauseThenVoiceSample", "voiceSampleThenChangedWhilePaused" -> {
                if (meanwhile == "pauseThenVoiceSample") pipeline.pause()
                val captures = audio.calls.count { it == "startCapture" }
                recording = scope.async { pipeline.captureEnrollmentSamples(0.5) }
                val started = eventually { pipeline.isRecordingVoice && audio.calls.count { it == "startCapture" } > captures }
                assertTrue(started, "$name: the recording never started")
            }
            "pauseGermanResume" -> {
                pipeline.pause()
                pipeline.settingsChangedWhilePaused()
                restartsAtResume = pipeline.stats.engineRestarts
                resuming = scope.async { pipeline.resume(chosen(UILanguage.fromRawValue("german")!!)) }
                assertTrue(eventually { pipeline.phase != PipelinePhase.Paused }, "$name: the resume never began")
            }
            "modelReady", "builtInStopsThenModelReady" -> {
                if (meanwhile == "builtInStopsThenModelReady") {
                    builtIn.endStream(IllegalStateException("the built-in recognition stopped with error 13"))
                    assertTrue(eventually { pipeline.phase.failure != null }, "$name: the built-in recognition never stopped")
                }
                modelGate.open()
                val handedOver = eventually {
                    pipeline.phase == PipelinePhase.Listening && !pipeline.isCoveringForCloud && pipeline.activeEngineKind == TranscriptionEngineKind.WhisperKit
                }
                assertTrue(handedOver, "$name: the model never took over while the check was held")
            }
            "soundAlertsOn" -> pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled = true))
            "cellularDownloadsOff" -> pipeline.setAllowCellularModelDownload(false)
            else -> {
                pipeline.restart(chosen(UILanguage.fromRawValue("german")!!))
                assertEquals("german", pipeline.activeSettings?.spokenLanguage?.rawValue, "$name: the newer change never ran")
            }
        }
        checkGate.open()
        if (resuming != null) {
            if (expect["resumedKept"]?.jsonPrimitive?.boolean == true) {
                val startedOver = eventually(500.milliseconds) { pipeline.stats.engineRestarts != restartsAtResume }
                assertFalse(startedOver, "$name: the resumed captions started over")
            }
            modelGate.open()
            resuming.await()
        }
        restarting.await()
        if (meanwhile == "voiceSampleThenChangedWhilePaused") {
            pipeline.settingsChangedWhilePaused()
            modelGate.open()
        }
        if (recording != null) {
            audio.push(FloatArray(8_000) { 0.1f })
            recording.await()
        }

        val after = expect.getValue("after").jsonPrimitive.content
        if (after == "paused") {
            assertEquals(PipelinePhase.Paused, pipeline.phase, "$name: the pause was undone")
        } else if (after == "model") {
            val wanted = expect.getValue("language").jsonPrimitive.content
            val onModel = eventually(3.seconds) {
                pipeline.phase == PipelinePhase.Listening && !pipeline.isCoveringForCloud && pipeline.activeEngineKind == TranscriptionEngineKind.WhisperKit &&
                    pipeline.activeSettings?.spokenLanguage?.rawValue == wanted
            }
            assertTrue(onModel, "$name: ${pipeline.phase}, ${pipeline.activeSettings?.spokenLanguage}")
            expect["modelStarts"]?.jsonPrimitive?.int?.let { starts ->
                assertEquals(starts, model.streamsStarted, "$name: the model started ${model.streamsStarted} times")
            }
        } else if (after == "listening") {
            val wanted = expect["language"]?.jsonPrimitive?.content
            val captions = eventually(3.seconds) {
                pipeline.phase == PipelinePhase.Listening && (wanted == null || pipeline.activeSettings?.spokenLanguage?.rawValue == wanted)
            }
            assertTrue(captions, "$name: ${pipeline.phase}, ${pipeline.activeSettings?.spokenLanguage}")
            expect["notLanguage"]?.jsonPrimitive?.content?.let { unwanted ->
                assertNotEquals(unwanted, pipeline.activeSettings?.spokenLanguage?.rawValue, "$name: captions came back in $unwanted")
            }
        } else {
            val wanted = expect.getValue("language").jsonPrimitive.content
            val captions = eventually(3.seconds) {
                pipeline.phase == PipelinePhase.Listening && pipeline.isCoveringForCloud &&
                    pipeline.activeEngineKind == TranscriptionEngineKind.AppleSpeech && pipeline.activeSettings?.spokenLanguage?.rawValue == wanted
            }
            assertTrue(captions, "$name: ${pipeline.phase}, ${pipeline.activeSettings?.spokenLanguage}")
        }
        assertTrue(model.heldPrepares <= 1, "$name: the same model was prepared twice at once")
        assertLiveChangesKept(expect, pipeline, "$name, on the built-in recognition")
        modelGate.open()
        if (expect.containsKey("soundAlerts") || expect.containsKey("cellularDownloads")) {
            val handedOver = eventually {
                pipeline.phase == PipelinePhase.Listening && !pipeline.isCoveringForCloud && pipeline.activeEngineKind == TranscriptionEngineKind.WhisperKit
            }
            assertTrue(handedOver, "$name: the model never took over")
            assertLiveChangesKept(expect, pipeline, "$name, on the chosen model")
        }
        pipeline.stop()
    }

    private fun assertLiveChangesKept(expect: JsonObject, pipeline: CaptionPipeline, name: String) {
        expect["soundAlerts"]?.jsonPrimitive?.boolean?.let { on ->
            assertEquals(on, pipeline.activeSettings?.soundAlerts?.isEnabled, "$name: the sound alerts switch went back")
        }
        expect["cellularDownloads"]?.jsonPrimitive?.boolean?.let { allowed ->
            assertEquals(allowed, pipeline.activeSettings?.allowCellularModelDownload, "$name: the mobile data download switch went back")
        }
    }

    @Test
    fun `the starter starting again for a new language holds off the chosen model's retry until it is done`() = runTest {
        val model = FakeEngine(
            TranscriptionEngineKind.WhisperKit,
            availability = EngineAvailability.unavailable(EngineUnavailability.Kind.ModelDownloadFailed, "the connection dropped"),
        ).apply { pendingDownload = 574 }
        val starter = FakeEngine(TranscriptionEngineKind.WhisperKit)
        val builtIn = FakeEngine(TranscriptionEngineKind.AppleSpeech, availability = refusal())
        val audio = FakeAudioCapturer()
        val pipeline = captionPipeline(
            audio = audio,
            engineFactory = { settings ->
                when {
                    settings.engine == TranscriptionEngineKind.AppleSpeech -> builtIn
                    settings.phoneModel.file == StarterModel.BASE_FILE -> starter
                    else -> model
                }
            },
            recovery = AutoRecoveryPolicy.disabled(),
            network = FakeNetworkMonitor(NetworkConditions.wifi),
        )
        pipeline.networkFirstReportWaitSeconds = 0.3
        pipeline.starterCoversFirstDownload = true
        pipeline.builtInCoversFirstDownload = true

        pipeline.start(chosen(UILanguage.English))
        val failed = eventually {
            pipeline.phase == PipelinePhase.Listening && pipeline.coversWithStarter &&
                pipeline.eventLog.events.any { (it.kind as? PipelineEvent.Kind.Note)?.text?.contains("the waiting model didn't get ready") == true }
        }
        assertTrue(failed, "the starter never covered a failed download: ${pipeline.phase}")
        assertEquals(1, model.prepareCount)
        model.availability = EngineAvailability.Available
        val gate = PrepareGate()
        model.prepareGate = gate
        audio.holdPrepare = true
        val restarting = async { pipeline.restart(chosen(UILanguage.French)) }
        assertTrue(eventually { audio.isHoldingPrepare }, "the starter never started again")
        pipeline.setAllowCellularModelDownload(false)
        val early = eventually(500.milliseconds) { model.prepareCount > 1 }
        assertFalse(early, "the chosen model began loading while the starter was still starting")
        audio.holdPrepare = false
        audio.releasePrepare()
        assertTrue(eventually { model.heldPrepares == 1 }, "the chosen model never got ready after the starter started")
        assertTrue(eventually { pipeline.phase == PipelinePhase.Listening && pipeline.coversWithStarter && pipeline.activeSettings?.spokenLanguage == UILanguage.French })
        gate.open()
        restarting.await()
        pipeline.stop()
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

        val restartsBefore = pipeline.stats.engineRestarts
        val restarting = scope.async { pipeline.restart(chosen(language)) }
        assertTrue(eventually { pipeline.stats.engineRestarts > restartsBefore }, "$name: captions never started again")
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
