package com.arbelonson.ozen.core

import java.io.File
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import kotlin.time.Duration.Companion.milliseconds
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.delay
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.int
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.long

class StarterRetryTest {
    private val table = Json.parseToJsonElement(
        File(System.getProperty("ozen.fixtures"), "logic/starter-retry.json").readText(Charsets.UTF_8),
    ).jsonObject

    private fun chosen(mobileData: Boolean) = AppSettings.default.apply {
        engine = TranscriptionEngineKind.WhisperKit
        spokenLanguage = UILanguage.English
        allowCellularModelDownload = mobileData
    }

    private fun cutOff() = EngineAvailability.Unavailable(EngineUnavailability(EngineUnavailability.Kind.ModelDownloadFailed, "the connection was lost", connectionLost = true))

    private fun conditions(name: String) = when (name) {
        "offline" -> NetworkConditions.offline
        "wifi" -> NetworkConditions.wifi
        "mobile" -> NetworkConditions.cellular
        else -> null
    }

    private suspend fun runCase(entry: JsonObject, scope: TestScope) {
        val name = entry.getValue("name").jsonPrimitive.content
        val monitor = FakeNetworkMonitor(NetworkConditions.wifi)
        val storage = FakeStorage(null)
        val builtIn = FakeEngine(
            TranscriptionEngineKind.AppleSpeech,
            availability = EngineAvailability.unavailable(EngineUnavailability.Kind.LanguageNotSupportedOnDevice, "not on this phone"),
        )
        val starter = FakeEngine(TranscriptionEngineKind.WhisperKit).apply { pendingDownload = table.getValue("starterMegabytes").jsonPrimitive.int }
        val model = FakeEngine(TranscriptionEngineKind.WhisperKit).apply { pendingDownload = table.getValue("chosenMegabytes").jsonPrimitive.int }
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
            network = monitor,
            availableStorageBytes = { storage.available() },
        )
        pipeline.networkFirstReportWaitSeconds = 0.3
        pipeline.handOverCheckSeconds = 0.02
        pipeline.switchBackBreathWaitSeconds = 0.3
        pipeline.builtInCoversFirstDownload = true
        pipeline.starterCoversFirstDownload = true
        val gates = ArrayList<PrepareGate>()
        val running = ArrayList<Deferred<Unit>>()
        val settings = chosen(entry["mobileData"]?.jsonPrimitive?.boolean ?: false)

        fun sees(what: String) = when (what) {
            "starter" -> pipeline.phase == PipelinePhase.Listening && pipeline.coversWithStarter && model.heldPrepares == 1
            "chosenDownload" -> pipeline.phase is PipelinePhase.PreparingEngine && !pipeline.isCoveringForCloud && model.heldPrepares == 1
            "downloadFailed" -> pipeline.phase.failure?.engineUnavailability?.kind == EngineUnavailability.Kind.ModelDownloadFailed
            "waitingForWiFi" -> pipeline.phase.failure?.engineUnavailability?.kind == EngineUnavailability.Kind.WaitingForWiFi
            else -> false
        }

        try {
            for (step in entry.getValue("steps").jsonArray.map { it.jsonObject }) {
                when (step.getValue("op").jsonPrimitive.content) {
                    "starterDownload" -> {
                        var then: (() -> Unit)? = null
                        when (step.getValue("ends").jsonPrimitive.content) {
                            "works" -> {
                                starter.availability = EngineAvailability.Available
                                then = { starter.pendingDownload = null }
                            }
                            "cutOff" -> starter.availability = cutOff()
                            "damaged" -> starter.availability = EngineAvailability.unavailable(EngineUnavailability.Kind.ModelDownloadFailed, "the file did not arrive as published")
                            "cannotLoad" -> starter.availability = EngineAvailability.unavailable(EngineUnavailability.Kind.ModelLoadFailed, "the file can't be read")
                            else -> throw AssertionError("$name: unknown step $step")
                        }
                        val meanwhile = step["connectionMeanwhile"]?.jsonArray?.map { conditions(it.jsonPrimitive.content) ?: throw AssertionError("$name: unknown step $step") }.orEmpty()
                        starter.duringPrepare = if (meanwhile.isEmpty()) then else {
                            {
                                starter.duringPrepare = then
                                meanwhile.forEach { monitor.change(it) }
                                then?.invoke()
                            }
                        }
                    }
                    "chosenDownload" -> when (step.getValue("ends").jsonPrimitive.content) {
                        "goesOn" -> {
                            val gate = PrepareGate()
                            gates += gate
                            model.prepareGate = gate
                            model.availability = EngineAvailability.Available
                            model.duringPrepare = { model.pendingDownload = null }
                        }
                        "cutOff" -> {
                            model.prepareGate = null
                            model.availability = cutOff()
                            model.duringPrepare = null
                        }
                        else -> throw AssertionError("$name: unknown step $step")
                    }
                    "left" -> {
                        starter.pendingDownload = step.getValue("starter").jsonPrimitive.intOrNull
                        model.pendingDownload = step.getValue("chosen").jsonPrimitive.intOrNull
                    }
                    "free" -> storage.set(step.getValue("megabytes").jsonPrimitive.long)
                    "start" -> running += scope.async { pipeline.start(settings) }
                    "retryTap" -> running += scope.async { pipeline.retryAfterTap() }
                    "timedRetry" -> running += scope.async { pipeline.retry() }
                    "connection" -> monitor.change(conditions(step.getValue("to").jsonPrimitive.content) ?: throw AssertionError("$name: unknown step $step"))
                    "sees" -> {
                        val what = step.getValue("what").jsonPrimitive.content
                        assertTrue(eventually { sees(what) }, "$name: expected $what, got ${pipeline.phase}, starter cover ${pipeline.coversWithStarter}")
                    }
                    "tried" -> {
                        val starterTries = step.getValue("starter").jsonPrimitive.int
                        val chosenTries = step.getValue("chosen").jsonPrimitive.int
                        eventually { starter.prepareCount == starterTries && model.prepareCount == chosenTries }
                        delay(300.milliseconds)
                        assertEquals(starterTries, starter.prepareCount, "$name: times the starter's download was tried")
                        assertEquals(chosenTries, model.prepareCount, "$name: times the chosen model's download was tried")
                    }
                    else -> throw AssertionError("$name: unknown step $step")
                }
            }
        } finally {
            pipeline.stop()
            gates.forEach { it.open() }
            running.awaitAll()
        }
    }

    @Test
    fun `the chosen model counts as further along by the same rule on both phones`() {
        val rows = table.getValue("furtherAlong").jsonArray.map { it.jsonObject }
        assertTrue(rows.size >= 8)
        for (row in rows) {
            val answer = StarterModel.chosenIsFurtherAlong(row.getValue("chosenLeft").jsonPrimitive.int, row.getValue("starterLeft").jsonPrimitive.intOrNull)
            assertEquals(row.getValue("expect").jsonPrimitive.boolean, answer, row.getValue("why").jsonPrimitive.content)
        }
    }

    @Test
    fun `the starter comes back, or stays out, the same way in every shared case`() = runTest {
        val cases = table.getValue("cases").jsonArray.map { it.jsonObject }
        assertTrue(cases.size >= 17)
        val failures = ArrayList<String>()
        for (entry in cases) {
            try {
                runCase(entry, this)
            } catch (failure: AssertionError) {
                failures += failure.message ?: failure.toString()
            }
        }
        assertTrue(failures.isEmpty(), failures.joinToString("\n"))
    }
}
