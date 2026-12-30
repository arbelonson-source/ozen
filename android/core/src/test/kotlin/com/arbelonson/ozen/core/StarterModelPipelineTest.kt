package com.arbelonson.ozen.core

import java.io.File
import java.util.UUID
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.double
import kotlinx.serialization.json.int
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive

class StarterModelPipelineTest {
    private val baseFile = "ggml-base-q5_1.bin"

    private class Rig(val base: FakeEngine, val model: FakeEngine, val builtIn: FakeEngine, val network: FakeNetworkMonitor, val audio: FakeAudioCapturer) {
        val made = ArrayList<String>()
        var storageChecks = 0
    }

    private fun TestScope.rig(
        network: NetworkConditions = NetworkConditions.wifi,
        builtIn: FakeEngine = FakeEngine(
            TranscriptionEngineKind.AppleSpeech,
            availability = EngineAvailability.Unavailable(EngineUnavailability(EngineUnavailability.Kind.LanguageNotSupportedOnDevice, "not on this phone")),
        ),
        builtInCovers: Boolean = false,
        modelGate: PrepareGate? = null,
        baseGate: PrepareGate? = null,
        freeMegabytes: Long? = null,
        storageGate: PrepareGate? = null,
        gatedStorageCheck: Int = 2,
        soundDetector: SoundEventDetecting? = null,
    ): Pair<Rig, CaptionPipeline> {
        val base = FakeEngine(TranscriptionEngineKind.WhisperKit).apply {
            pendingDownload = 60
            duringPrepare = { pendingDownload = null }
            prepareGate = baseGate
        }
        val model = FakeEngine(TranscriptionEngineKind.WhisperKit).apply {
            pendingDownload = 574
            duringPrepare = { pendingDownload = null }
            prepareGate = modelGate
        }
        val audio = FakeAudioCapturer()
        val rig = Rig(base, model, builtIn, FakeNetworkMonitor(network), audio)
        val pipeline = captionPipeline(
            audio = audio,
            engineFactory = { settings ->
                when {
                    settings.engine == TranscriptionEngineKind.AppleSpeech -> {
                        rig.made += "built-in"
                        builtIn
                    }
                    settings.phoneModel.file == baseFile -> {
                        rig.made += "base"
                        base
                    }
                    else -> {
                        rig.made += "chosen"
                        model
                    }
                }
            },
            recovery = AutoRecoveryPolicy.disabled(),
            network = rig.network,
            soundDetector = soundDetector,
            availableStorageBytes = freeMegabytes?.let { free ->
                {
                    rig.storageChecks += 1
                    if (rig.storageChecks == gatedStorageCheck) storageGate?.wait()
                    free * 1_000_000L
                }
            },
        )
        pipeline.networkFirstReportWaitSeconds = 0.3
        pipeline.handOverCheckSeconds = 0.02
        pipeline.switchBackBreathWaitSeconds = 0.3
        pipeline.builtInCoversFirstDownload = builtInCovers
        pipeline.starterCoversFirstDownload = true
        return rig to pipeline
    }

    private fun chosen(language: UILanguage = UILanguage.English) = AppSettings.default.apply {
        engine = TranscriptionEngineKind.WhisperKit
        spokenLanguage = language
    }

    private fun TestScope.line(text: String, id: UUID = UUID.randomUUID(), final: Boolean = true) =
        TranscriptToken(utteranceID = id, text = text, isFinal = final, timestamp = virtualNow())

    private fun FakeAudioCapturer.permissionAsks() = calls.count { it == "requestPermission" }

    private fun CaptionPipeline.runsTheChosenModel() =
        phase == PipelinePhase.Listening && activeSettings?.phoneModel?.file != baseFile && !coversWithStarter

    @Test
    fun `with no model on an Android below 13, Base downloads first and writes the first captions while the chosen model downloads behind it`() = runTest {
        val modelGate = PrepareGate()
        val baseGate = PrepareGate()
        val (rig, pipeline) = rig(modelGate = modelGate, baseGate = baseGate)

        val started = async { pipeline.start(chosen()) }
        try {
            assertTrue(eventually { rig.base.heldPrepares == 1 }, "Base was not downloaded first: ${pipeline.phase}")
            assertTrue(pipeline.phase is PipelinePhase.PreparingEngine)
            assertEquals(0, rig.model.prepareCount, "the chosen model started before Base was on the phone")
            baseGate.open()
            assertTrue(eventually { pipeline.phase == PipelinePhase.Listening }, "no captions once Base arrived: ${pipeline.phase}")
            assertTrue(pipeline.coversWithStarter)
            assertTrue(pipeline.isCoveringForCloud)
            assertEquals(baseFile, pipeline.activeSettings?.phoneModel?.file)
            rig.base.emit(line("first words"))
            assertTrue(eventually { pipeline.segments.size == 1 }, "no caption from Base")
            assertTrue(eventually { rig.model.heldPrepares == 1 }, "the chosen model was not downloading behind Base")
        } finally {
            baseGate.open()
            modelGate.open()
        }
        started.await()
        assertTrue(eventually { pipeline.runsTheChosenModel() })
        assertEquals(1, pipeline.builtInHandOvers)
    }

    @Test
    fun `the chosen model takes over at a pause with every line once, in order, and Base is let go`() = runTest {
        val modelGate = PrepareGate()
        val (rig, pipeline) = rig(modelGate = modelGate)
        pipeline.start(chosen())
        assertTrue(eventually { pipeline.coversWithStarter && rig.model.heldPrepares == 1 })
        val releases = rig.model.releaseCount
        val chosenMade = rig.made.count { it == "chosen" }
        rig.base.emit(line("one"))
        rig.base.emit(line("two"))
        assertTrue(eventually { pipeline.segments.size == 2 })

        modelGate.open()
        assertTrue(eventually { pipeline.runsTheChosenModel() }, "never handed over: ${pipeline.phase}")
        assertEquals(1, pipeline.builtInHandOvers)
        assertFalse(pipeline.isCoveringForCloud)
        assertEquals(listOf("one", "two"), pipeline.segments.map { it.text })
        rig.model.emit(line("three"))
        assertTrue(eventually { pipeline.segments.size == 3 })
        delay(300.milliseconds)
        assertEquals(listOf("one", "two", "three"), pipeline.segments.map { it.text })
        assertEquals(1, rig.base.releaseCount, "Base stayed in memory beside the chosen model")
        assertEquals(releases, rig.model.releaseCount, "the ready model was let go on its way to taking over")
        assertEquals(chosenMade, rig.made.count { it == "chosen" }, "the chosen model was made again to take over")
    }

    @Test
    fun `the switch waits for the line being said to finish, and that line is kept whole`() = runTest {
        val modelGate = PrepareGate()
        val (rig, pipeline) = rig(modelGate = modelGate)
        pipeline.start(chosen())
        assertTrue(eventually { rig.model.heldPrepares == 1 })
        val id = UUID.randomUUID()
        rig.base.emit(line("still talking", id, final = false))
        assertTrue(eventually { pipeline.segments.size == 1 })

        modelGate.open()
        delay(500.milliseconds)
        assertTrue(pipeline.coversWithStarter, "switched in the middle of a line")

        rig.base.emit(line("still talking, and done", id, final = true))
        assertTrue(eventually { pipeline.runsTheChosenModel() })
        assertEquals(listOf("still talking, and done"), pipeline.segments.map { it.text })
        rig.model.emit(line("next"))
        assertTrue(eventually { pipeline.segments.size == 2 })
        assertEquals(listOf("still talking, and done", "next"), pipeline.segments.map { it.text })
    }

    @Test
    fun `Hebrew, Arabic and Hindi keep the download first, with no Base`() = runTest {
        for (language in listOf(UILanguage.Hebrew, UILanguage.Arabic, UILanguage.Hindi)) {
            val modelGate = PrepareGate()
            val (rig, pipeline) = rig(modelGate = modelGate)
            val started = async { pipeline.start(chosen(language)) }
            try {
                assertTrue(eventually { rig.model.heldPrepares == 1 }, "$language did not download the chosen model first")
                assertTrue(pipeline.phase is PipelinePhase.PreparingEngine, "$language: ${pipeline.phase}")
                assertFalse(pipeline.coversWithStarter, "$language")
                assertFalse(pipeline.isCoveringForCloud, "$language")
                assertFalse("base" in rig.made, "$language made a Base engine")
            } finally {
                modelGate.open()
            }
            started.await()
            assertTrue(eventually { pipeline.phase == PipelinePhase.Listening }, "$language")
            pipeline.stop()
        }
    }

    @Test
    fun `a chosen model that is already on the phone starts at once with no Base`() = runTest {
        val (rig, pipeline) = rig()
        rig.model.pendingDownload = null
        pipeline.start(chosen())
        assertEquals(PipelinePhase.Listening, pipeline.phase)
        assertFalse(pipeline.coversWithStarter)
        assertEquals(listOf("chosen"), rig.made.distinct())
    }

    @Test
    fun `Base already on the phone captions at once, with no download`() = runTest {
        val modelGate = PrepareGate()
        val (rig, pipeline) = rig(modelGate = modelGate)
        rig.base.pendingDownload = null
        val started = async { pipeline.start(chosen()) }
        try {
            assertTrue(eventually { pipeline.phase == PipelinePhase.Listening && pipeline.coversWithStarter })
            assertTrue(eventually { rig.model.heldPrepares == 1 })
        } finally {
            modelGate.open()
        }
        started.await()
        assertTrue(eventually { pipeline.runsTheChosenModel() })
    }

    @Test
    fun `the built-in recognition still goes first where it works, and Base is not made`() = runTest {
        val modelGate = PrepareGate()
        val (rig, pipeline) = rig(builtIn = FakeEngine(TranscriptionEngineKind.AppleSpeech), builtInCovers = true, modelGate = modelGate)
        val started = async { pipeline.start(chosen()) }
        try {
            assertTrue(eventually { pipeline.phase == PipelinePhase.Listening })
            assertEquals(TranscriptionEngineKind.AppleSpeech, pipeline.activeEngineKind)
            assertFalse(pipeline.coversWithStarter)
            assertFalse("base" in rig.made)
        } finally {
            modelGate.open()
        }
        started.await()
    }

    @Test
    fun `on Android 13 and up, a language the built-in recognition lacks gets Base`() = runTest {
        val modelGate = PrepareGate()
        val (rig, pipeline) = rig(builtInCovers = true, modelGate = modelGate)
        val started = async { pipeline.start(chosen()) }
        try {
            assertTrue(eventually { pipeline.phase == PipelinePhase.Listening && pipeline.coversWithStarter })
            assertEquals(TranscriptionEngineKind.WhisperKit, pipeline.activeEngineKind)
        } finally {
            modelGate.open()
        }
        started.await()
        assertTrue(eventually { pipeline.runsTheChosenModel() })
    }

    @Test
    fun `Download now covers the advertised model without downloading an extra starter`() = runTest {
        val (rig, pipeline) = rig(network = NetworkConditions.cellular)
        pipeline.start(chosen())
        assertEquals(EngineUnavailability.Kind.WaitingForWiFi, pipeline.phase.failure?.engineUnavailability?.kind)
        pipeline.approveCellularDownload()
        assertEquals(0, rig.base.prepareCount)
        assertEquals(listOf(true), rig.model.cellularAllowedSeen)
        assertTrue(pipeline.phase.isListening)
        pipeline.stop()
    }

    @Test
    fun `Download now follows the chosen model behind an installed starter and ends before handover`() = runTest {
        val (rig, pipeline) = rig(network = NetworkConditions.cellular)
        rig.base.pendingDownload = null
        pipeline.start(chosen())
        pipeline.approveCellularDownload()
        assertTrue(eventually { pipeline.builtInHandOvers == 1 })
        assertEquals(listOf(false), rig.base.cellularAllowedSeen)
        assertEquals(listOf(true, false), rig.model.cellularAllowedSeen)
        pipeline.stop()
    }

    @Test
    fun `turning mobile data off revokes Download now behind an installed starter`() = runTest {
        val gate = PrepareGate()
        val (rig, pipeline) = rig(network = NetworkConditions.cellular, modelGate = gate)
        rig.base.pendingDownload = null
        pipeline.start(chosen())
        try {
            pipeline.approveCellularDownload()
            assertTrue(eventually { rig.model.heldPrepares == 1 })
            assertTrue(pipeline.coversWithStarter)
            pipeline.setAllowCellularModelDownload(true)
            pipeline.setAllowCellularModelDownload(false)
            assertEquals(listOf(true, true, false), rig.model.cellularAllowedSeen)
            assertFalse(pipeline.cellularDownloadApproved)
        } finally {
            gate.open()
            pipeline.stop()
        }
    }

    @Test
    fun `on mobile data with the setting off nothing downloads, Base included, and captions wait for Wi-Fi`() = runTest {
        val (rig, pipeline) = rig(network = NetworkConditions.cellular)
        pipeline.start(chosen().apply { allowCellularModelDownload = false })
        assertEquals(EngineUnavailability.Kind.WaitingForWiFi, pipeline.phase.failure?.engineUnavailability?.kind)
        assertEquals(0, rig.base.prepareCount)
        assertEquals(0, rig.model.prepareCount)
        assertFalse(pipeline.coversWithStarter)
    }

    @Test
    fun `offline nothing downloads, Base included`() = runTest {
        val (rig, pipeline) = rig(network = NetworkConditions.offline)
        pipeline.start(chosen())
        assertEquals(EngineUnavailability.Kind.ModelDownloadFailed, pipeline.phase.failure?.engineUnavailability?.kind)
        assertEquals(0, rig.base.prepareCount)
        assertEquals(0, rig.model.prepareCount)
    }

    @Test
    fun `turning mobile data downloads off while Base downloads reaches that download`() = runTest {
        val baseGate = PrepareGate()
        val (rig, pipeline) = rig(network = NetworkConditions.cellular, baseGate = baseGate)
        val started = async { pipeline.start(chosen().apply { allowCellularModelDownload = true }) }
        try {
            assertTrue(eventually { rig.base.heldPrepares == 1 })
            assertEquals(listOf(true), rig.base.cellularAllowedSeen)
            pipeline.setAllowCellularModelDownload(false)
            assertTrue(eventually { rig.base.cellularAllowedSeen.lastOrNull() == false }, "Base kept the phone plan: ${rig.base.cellularAllowedSeen}")
        } finally {
            baseGate.open()
        }
        started.await()
    }

    @Test
    fun `mobile data downloads turned off while Base downloads keep the chosen model from starting behind it`() = runTest {
        val baseGate = PrepareGate()
        val (rig, pipeline) = rig(network = NetworkConditions.cellular, baseGate = baseGate)
        val started = async { pipeline.start(chosen().apply { allowCellularModelDownload = true }) }
        try {
            assertTrue(eventually { rig.base.heldPrepares == 1 })
            pipeline.setAllowCellularModelDownload(false)
            baseGate.open()
            assertTrue(eventually { pipeline.phase == PipelinePhase.Listening })
            delay(2.seconds)
            assertEquals(0, rig.model.prepareCount, "the chosen model downloaded on mobile data after it was turned off")
        } finally {
            baseGate.open()
        }
        started.await()
    }

    @Test
    fun `Stop while Base downloads stops that download and starts nothing else`() = runTest {
        val baseGate = PrepareGate()
        val (rig, pipeline) = rig(baseGate = baseGate)
        val started = async { pipeline.start(chosen()) }
        try {
            assertTrue(eventually { rig.base.heldPrepares == 1 })
            pipeline.stop()
            assertTrue(eventually { rig.base.downloadCancels == 1 }, "Base kept downloading after stop")
        } finally {
            baseGate.open()
        }
        started.await()
        delay(500.milliseconds)
        assertEquals(PipelinePhase.Idle, pipeline.phase)
        assertEquals(0, rig.model.prepareCount)
        assertFalse(pipeline.coversWithStarter)
    }

    @Test
    fun `Stop while the chosen model downloads behind Base stops that download too`() = runTest {
        val modelGate = PrepareGate()
        val (rig, pipeline) = rig(modelGate = modelGate)
        val started = async { pipeline.start(chosen()) }
        try {
            assertTrue(eventually { pipeline.coversWithStarter && rig.model.heldPrepares == 1 })
            pipeline.stop()
            assertTrue(eventually { rig.model.downloadCancels == 1 }, "the chosen model kept downloading after stop")
            assertEquals(PipelinePhase.Idle, pipeline.phase)
            assertFalse(pipeline.coversWithStarter)
        } finally {
            modelGate.open()
        }
        started.await()
    }

    @Test
    fun `a Base download that fails leaves the chosen model's own download first, as before`() = runTest {
        val modelGate = PrepareGate()
        val (rig, pipeline) = rig(modelGate = modelGate)
        rig.base.pendingDownload = 60
        rig.base.duringPrepare = null
        rig.base.availability = EngineAvailability.Unavailable(EngineUnavailability(EngineUnavailability.Kind.ModelDownloadFailed, "cut off"))
        val started = async { pipeline.start(chosen()) }
        try {
            assertTrue(eventually { rig.model.heldPrepares == 1 }, "the chosen model never downloaded: ${pipeline.phase}")
            assertTrue(pipeline.phase is PipelinePhase.PreparingEngine)
            assertFalse(pipeline.coversWithStarter)
            assertFalse(pipeline.isCoveringForCloud)
        } finally {
            modelGate.open()
        }
        started.await()
        assertTrue(eventually { pipeline.runsTheChosenModel() })
    }

    @Test
    fun `a pause and resume keep Base while the chosen model is not ready, then the chosen model starts`() = runTest {
        val modelGate = PrepareGate()
        val (rig, pipeline) = rig(modelGate = modelGate)
        pipeline.start(chosen())
        assertTrue(eventually { pipeline.coversWithStarter && rig.model.heldPrepares == 1 })
        pipeline.pause()
        pipeline.resume()
        assertTrue(eventually { pipeline.phase == PipelinePhase.Listening })
        assertTrue(pipeline.coversWithStarter)
        assertEquals(baseFile, pipeline.activeSettings?.phoneModel?.file)

        modelGate.open()
        assertTrue(eventually { pipeline.runsTheChosenModel() })
        assertEquals(1, pipeline.builtInHandOvers)
    }

    @Test
    fun `a network change while Base is still in its first checks starts no download of the chosen model beside it`() = runTest {
        val checkGate = PrepareGate()
        val modelGate = PrepareGate()
        val (rig, pipeline) = rig(network = NetworkConditions.cellular, modelGate = modelGate)
        rig.base.pendingCheckGate = checkGate
        val started = async { pipeline.start(chosen().apply { allowCellularModelDownload = true }) }
        try {
            assertTrue(eventually { rig.base.heldChecks == 1 }, "Base never reached its first checks: ${pipeline.phase}")
            rig.network.change(NetworkConditions.wifi)
            delay(500.milliseconds)
            assertEquals(0, rig.model.prepareCount, "the chosen model started downloading while Base was still checking")
            checkGate.open()
            assertTrue(eventually { pipeline.phase == PipelinePhase.Listening && pipeline.coversWithStarter })
            assertTrue(eventually { rig.model.heldPrepares == 1 }, "the chosen model never downloaded behind Base")
            assertEquals(1, rig.model.prepareCount)
            assertEquals(1, rig.base.prepareCount)
        } finally {
            checkGate.open()
            modelGate.open()
        }
        started.await()
        assertTrue(eventually { pipeline.runsTheChosenModel() })
    }

    @Test
    fun `Stop while Base is still in its first checks and a network change came leaves nothing downloading`() = runTest {
        val checkGate = PrepareGate()
        val (rig, pipeline) = rig(network = NetworkConditions.cellular)
        rig.base.pendingCheckGate = checkGate
        val started = async { pipeline.start(chosen().apply { allowCellularModelDownload = true }) }
        try {
            assertTrue(eventually { rig.base.heldChecks == 1 })
            rig.network.change(NetworkConditions.wifi)
            delay(200.milliseconds)
            pipeline.stop()
        } finally {
            checkGate.open()
        }
        started.await()
        delay(500.milliseconds)
        assertEquals(PipelinePhase.Idle, pipeline.phase)
        assertEquals(0, rig.base.prepareCount)
        assertEquals(0, rig.model.prepareCount)
    }

    @Test
    fun `a Base that fails after mobile data downloads were turned off waits for Wi-Fi instead of downloading the chosen model on mobile data`() = runTest {
        val baseGate = PrepareGate()
        val (rig, pipeline) = rig(network = NetworkConditions.cellular, baseGate = baseGate)
        rig.base.availability = EngineAvailability.Unavailable(EngineUnavailability(EngineUnavailability.Kind.ModelDownloadFailed, "cellular downloads were turned off"))
        val started = async { pipeline.start(chosen().apply { allowCellularModelDownload = true }) }
        try {
            assertTrue(eventually { rig.base.heldPrepares == 1 })
            pipeline.setAllowCellularModelDownload(false)
        } finally {
            baseGate.open()
        }
        started.await()
        delay(500.milliseconds)
        assertEquals(0, rig.model.prepareCount, "the chosen model downloaded on mobile data after it was turned off: ${rig.model.cellularAllowedSeen}")
        assertEquals(EngineUnavailability.Kind.WaitingForWiFi, pipeline.phase.failure?.engineUnavailability?.kind)
    }

    @Test
    fun `a Base turned away for mobile data is tried again when Wi-Fi returns, not given up for the whole session`() = runTest {
        val baseGate = PrepareGate()
        val modelGate = PrepareGate()
        val (rig, pipeline) = rig(network = NetworkConditions.cellular, baseGate = baseGate, modelGate = modelGate)
        rig.base.duringPrepare = null
        rig.base.availability = EngineAvailability.Unavailable(EngineUnavailability(EngineUnavailability.Kind.ModelDownloadFailed, "cellular downloads were turned off"))
        val started = async { pipeline.start(chosen().apply { allowCellularModelDownload = true }) }
        try {
            assertTrue(eventually { rig.base.heldPrepares == 1 })
            pipeline.setAllowCellularModelDownload(false)
            baseGate.open()
            assertTrue(eventually { pipeline.phase.failure?.engineUnavailability?.kind == EngineUnavailability.Kind.WaitingForWiFi }, "${pipeline.phase}")
            rig.base.availability = EngineAvailability.Available
            rig.network.change(NetworkConditions.wifi)
            assertTrue(eventually { pipeline.phase == PipelinePhase.Listening && pipeline.coversWithStarter }, "no captions from Base after Wi-Fi came back: ${pipeline.phase}")
        } finally {
            baseGate.open()
            modelGate.open()
        }
        started.await()
    }

    @Test
    fun `a Base that fails after an important word was added still starts the chosen model with that word`() = runTest {
        val baseGate = PrepareGate()
        val modelGate = PrepareGate()
        val (rig, pipeline) = rig(baseGate = baseGate, modelGate = modelGate)
        rig.base.availability = EngineAvailability.Unavailable(EngineUnavailability(EngineUnavailability.Kind.ModelDownloadFailed, "cut off"))
        val started = async { pipeline.start(chosen()) }
        try {
            assertTrue(eventually { rig.base.heldPrepares == 1 })
            pipeline.setVocabulary(listOf("Ozen"))
        } finally {
            baseGate.open()
        }
        assertTrue(eventually { rig.model.heldPrepares == 1 }, "the chosen model never downloaded: ${pipeline.phase}")
        modelGate.open()
        started.await()
        assertTrue(eventually { pipeline.runsTheChosenModel() })
        assertEquals(listOf("Ozen"), pipeline.activeSettings?.vocabulary)
    }

    @Test
    fun `speech Base heard but has not decoded yet is not cut off by the handover, and shows once`() = runTest {
        val modelGate = PrepareGate()
        val (rig, pipeline) = rig(modelGate = modelGate)
        pipeline.start(chosen())
        assertTrue(eventually { pipeline.coversWithStarter && rig.model.heldPrepares == 1 })
        rig.base.emit(line("sentence A"))
        assertTrue(eventually { pipeline.segments.size == 1 })
        rig.base.undecodedSpeech = true

        modelGate.open()
        delay(2.seconds)
        assertTrue(pipeline.coversWithStarter, "handed over with a sentence still waiting to be decoded")
        assertEquals(0, rig.model.streamsStarted)

        rig.base.emit(line("sentence B"))
        rig.base.undecodedSpeech = false
        assertTrue(eventually { pipeline.runsTheChosenModel() }, "never handed over once Base was done: ${pipeline.phase}")
        assertEquals(listOf("sentence A", "sentence B"), pipeline.segments.map { it.text })
        rig.model.emit(line("sentence C"))
        assertTrue(eventually { pipeline.segments.size == 3 })
        assertEquals(listOf("sentence A", "sentence B", "sentence C"), pipeline.segments.map { it.text })
    }

    @Test
    fun `mobile data downloads turned off while Base checks its files start no download on mobile data`() = runTest {
        val checkGate = PrepareGate()
        val (rig, pipeline) = rig(network = NetworkConditions.cellular)
        rig.base.pendingCheckGate = checkGate
        val started = async { pipeline.start(chosen().apply { allowCellularModelDownload = true }) }
        try {
            assertTrue(eventually { rig.base.heldChecks == 1 }, "Base never reached its first checks: ${pipeline.phase}")
            pipeline.setAllowCellularModelDownload(false)
        } finally {
            checkGate.open()
        }
        started.await()
        delay(500.milliseconds)
        assertEquals(0, rig.base.prepareCount, "Base downloaded on mobile data after it was turned off: ${rig.base.cellularAllowedSeen}")
        assertEquals(0, rig.model.prepareCount, "the chosen model downloaded on mobile data after it was turned off: ${rig.model.cellularAllowedSeen}")
        assertEquals(EngineUnavailability.Kind.WaitingForWiFi, pipeline.phase.failure?.engineUnavailability?.kind)
    }

    @Test
    fun `a download approved for this session while Base checks its files still downloads Base on mobile data`() = runTest {
        val checkGate = PrepareGate()
        val (rig, pipeline) = rig(network = NetworkConditions.cellular)
        rig.base.pendingCheckGate = checkGate
        val started = async { pipeline.start(chosen().apply { allowCellularModelDownload = true }) }
        try {
            assertTrue(eventually { rig.base.heldChecks == 1 })
            pipeline.setAllowCellularModelDownload(false)
            pipeline.approveCellularDownload()
        } finally {
            checkGate.open()
        }
        started.await()
        assertEquals(1, rig.base.prepareCount)
        assertEquals(listOf(true), rig.base.cellularAllowedSeen)
    }

    @Test
    fun `an obsolete Base start finishing while a newer one runs does not let the chosen model start beside it`() = runTest {
        val permissionGate = PrepareGate()
        val baseGate = PrepareGate()
        val modelGate = PrepareGate()
        val (rig, pipeline) = rig(modelGate = modelGate, baseGate = baseGate)
        rig.audio.permissionGate = permissionGate
        rig.audio.permissionGateOnCalls = setOf(2, 4)
        val first = async { pipeline.start(chosen()) }
        assertTrue(eventually { rig.audio.permissionAsks() == 2 }, "the first Base start never asked for the microphone")
        pipeline.stop()
        val second = async { pipeline.start(chosen()) }
        assertTrue(eventually { rig.audio.permissionAsks() == 4 }, "the second Base start never asked for the microphone")
        try {
            permissionGate.open()
            assertTrue(eventually { rig.base.heldPrepares == 1 }, "Base never downloaded: ${pipeline.phase}")
            delay(500.milliseconds)
            assertEquals(0, rig.model.prepareCount, "the chosen model started beside a Base start that was still running")
        } finally {
            baseGate.open()
            modelGate.open()
        }
        first.await()
        second.await()
        assertTrue(eventually { pipeline.runsTheChosenModel() })
    }

    @Test
    fun `a phone too full for both downloads leaves the chosen model's own download first, not a silent stall`() = runTest {
        val modelGate = PrepareGate()
        val (rig, pipeline) = rig(modelGate = modelGate, freeMegabytes = 850)
        val started = async { pipeline.start(chosen()) }
        try {
            assertTrue(eventually { rig.model.heldPrepares == 1 }, "the chosen model never started downloading: ${pipeline.phase}")
            assertEquals(0, rig.base.prepareCount, "Base downloaded and left no room for the chosen model")
            assertFalse(pipeline.coversWithStarter)
        } finally {
            modelGate.open()
        }
        started.await()
    }

    @Test
    fun `mobile data downloads turned off while the storage check for Base and the chosen model runs leave no download on mobile data`() = runTest {
        val storageGate = PrepareGate()
        val (rig, pipeline) = rig(network = NetworkConditions.cellular, freeMegabytes = 850, storageGate = storageGate)
        val started = async { pipeline.start(chosen().apply { allowCellularModelDownload = true }) }
        try {
            assertTrue(eventually { rig.storageChecks == 2 }, "the storage check for both models never ran: ${pipeline.phase}")
            pipeline.setAllowCellularModelDownload(false)
        } finally {
            storageGate.open()
        }
        started.await()
        delay(500.milliseconds)
        assertEquals(0, rig.base.prepareCount, "Base downloaded on mobile data after it was turned off: ${rig.base.cellularAllowedSeen}")
        assertEquals(0, rig.model.prepareCount, "the chosen model downloaded on mobile data after it was turned off: ${rig.model.cellularAllowedSeen}")
        assertEquals(EngineUnavailability.Kind.WaitingForWiFi, pipeline.phase.failure?.engineUnavailability?.kind)
    }

    @Test
    fun `mobile data downloads turned off while the storage check runs reach Base, which has room`() = runTest {
        val storageGate = PrepareGate()
        val (rig, pipeline) = rig(freeMegabytes = 4_000, storageGate = storageGate)
        val started = async { pipeline.start(chosen().apply { allowCellularModelDownload = true }) }
        try {
            assertTrue(eventually { rig.storageChecks == 2 }, "the storage check for both models never ran: ${pipeline.phase}")
            pipeline.setAllowCellularModelDownload(false)
        } finally {
            storageGate.open()
        }
        started.await()
        assertEquals(listOf(false), rig.base.cellularAllowedSeen)
    }

    @Test
    fun `sounds only chosen while the storage check runs keeps its microphone watch when that check ends short of room`() = runTest {
        val storageGate = PrepareGate()
        val (rig, pipeline) = rig(freeMegabytes = 850, storageGate = storageGate, soundDetector = FakeSoundDetector())
        val started = async { pipeline.start(chosen()) }
        try {
            assertTrue(eventually { rig.storageChecks == 2 }, "the storage check for both models never ran: ${pipeline.phase}")
            pipeline.listenForSoundsOnly(chosen())
            assertTrue(pipeline.isListeningForSoundsOnly)
        } finally {
            storageGate.open()
        }
        started.await()
        delay(60.seconds)
        assertTrue(pipeline.stats.audioStalls >= 1, "the silent microphone was never noticed, so it is never opened again")
        pipeline.stop()
    }

    @Test
    fun `room for both downloads still gets Base`() = runTest {
        val modelGate = PrepareGate()
        val (rig, pipeline) = rig(modelGate = modelGate, freeMegabytes = 4_000)
        val started = async { pipeline.start(chosen()) }
        try {
            assertTrue(eventually { pipeline.phase == PipelinePhase.Listening && pipeline.coversWithStarter }, "no captions from Base: ${pipeline.phase}")
            assertEquals(1, rig.base.prepareCount)
        } finally {
            modelGate.open()
        }
        started.await()
    }

    @Test
    fun `a chosen model that is Base itself downloads as before`() = runTest {
        val (rig, pipeline) = rig()
        val settings = chosen().apply { phoneModelFile = baseFile }
        pipeline.start(settings)
        assertEquals(PipelinePhase.Listening, pipeline.phase)
        assertFalse(pipeline.coversWithStarter)
        assertEquals(0, rig.model.prepareCount)
    }
    private val handoverCases = Json.parseToJsonElement(
        File(System.getProperty("ozen.fixtures"), "logic/starter-handover.json").readText(Charsets.UTF_8),
    ).jsonObject.getValue("cases").jsonArray.map { it.jsonObject }

    private fun TestScope.handoverToken(step: JsonObject, final: Boolean) = TranscriptToken(
        utteranceID = UUID.randomUUID(),
        text = step.getValue("text").jsonPrimitive.content,
        isFinal = final,
        timestamp = virtualNow(),
        speechStartSample = step["start"]?.jsonPrimitive?.intOrNull,
        speechEndSample = step["end"]?.jsonPrimitive?.intOrNull,
    )

    private suspend fun runHandoverCase(entry: JsonObject, scope: TestScope) {
        val name = entry.getValue("name").jsonPrimitive.content
        val modelGate = PrepareGate()
        val (rig, pipeline) = scope.rig(modelGate = modelGate)
        pipeline.homeServerSwitchBackQuietSeconds = 0.3
        val steps = entry.getValue("steps").jsonArray.map { it.jsonObject }
        val first = steps.first().getValue("op").jsonPrimitive.content
        if (first == "holdIntake" || first == "sleepDecoder") {
            if (first == "holdIntake") rig.base.intakeGate = PrepareGate()
            rig.base.intake = AudioIntake(null)
        }
        pipeline.start(chosen())
        assertTrue(eventually { pipeline.phase == PipelinePhase.Listening && rig.model.heldPrepares == 1 }, "$name: the starter never captioned")
        fun shows(text: String) = pipeline.segments.any { it.text == text }
        for (step in steps) {
            when (val op = step.getValue("op").jsonPrimitive.content) {
                "sleepDecoder", "holdIntake" -> assertFalse(rig.base.hasUndecodedSpeech)
                "releaseIntake" -> rig.base.intakeGate!!.open()
                "intakeHeardSpeech" -> {
                    assertTrue(eventually { rig.base.intake!!.status().lastSpeechEnd != null })
                    assertEquals(0, pipeline.stats.speechChunks, "only the starter heard the quiet speech")
                    assertTrue(rig.base.hasUndecodedSpeech, "$name: missing speech before the decoder wakes")
                }
                "trimSpeech" -> {
                    rig.base.intake!!.run { drop(status().count) }
                    assertFalse(rig.base.hasUndecodedSpeech)
                }
                "say" -> {
                    val before = pipeline.stats.audioSecondsReceived
                    val seconds = step.getValue("seconds").jsonPrimitive.double
                    val level = step.getValue("level").jsonPrimitive.double.toFloat()
                    repeat((seconds * 10).toInt()) { rig.audio.push(FloatArray(1_600) { if (it % 2 == 0) level else -level }) }
                    assertTrue(eventually { pipeline.stats.audioSecondsReceived >= before + seconds - 0.01 }, "$name: audio not taken in")
                }
                "final", "preview" -> {
                    val text = step.getValue("text").jsonPrimitive.content
                    with(scope) { rig.base.emit(handoverToken(step, op == "final")) }
                    assertTrue(eventually { shows(text) }, "$name: $text never showed")
                }
                "finalQueued" -> rig.base.countFinalWithoutDelivering()
                "deliverQueued" -> {
                    val text = step.getValue("text").jsonPrimitive.content
                    with(scope) { rig.base.emit(handoverToken(step, true), counted = false) }
                    assertTrue(eventually { shows(text) }, "$name: $text never showed")
                }
                "pending" -> rig.base.undecodedSpeech = step.getValue("on").jsonPrimitive.content.toBoolean()
                "modelReady" -> modelGate.open()
                "holdsTheStarter" -> {
                    delay(600.milliseconds)
                    assertTrue(pipeline.coversWithStarter && rig.model.streamsStarted == 0, "$name: handed over with speech still in flight")
                }
                "chosen" -> {
                    assertTrue(eventually { pipeline.runsTheChosenModel() }, "$name: never handed over: ${pipeline.phase}")
                    rig.audio.push(FloatArray(1_600) { 0.5f })
                    assertTrue(eventually { rig.model.samplesSeen.any { it == 0.5f } }, "$name: the chosen model heard nothing")
                }
                "chosenFinal" -> {
                    val text = step.getValue("text").jsonPrimitive.content
                    with(scope) { rig.model.emit(handoverToken(step, true)) }
                    assertTrue(eventually { shows(text) }, "$name: $text never showed")
                }
                "stop" -> pipeline.stop()
                "holdsStopped" -> {
                    delay(600.milliseconds)
                    assertTrue(pipeline.phase == PipelinePhase.Idle && rig.model.streamsStarted == 0 && !rig.audio.isCapturing, "$name: captions came back after Stop: ${pipeline.phase}")
                }
                else -> throw AssertionError("$name: unknown step $step")
            }
        }
        delay(300.milliseconds)
        val expected = entry.getValue("expect").jsonObject
        assertEquals(expected.getValue("lines").jsonArray.map { it.jsonPrimitive.content }, pipeline.segments.map { it.text }, "$name: lines")
        val active = when {
            pipeline.phase == PipelinePhase.Idle -> "idle"
            pipeline.runsTheChosenModel() -> "chosen"
            else -> "starter"
        }
        assertEquals(expected.getValue("active").jsonPrimitive.content, active, "$name: active")
        assertEquals(expected.getValue("handOvers").jsonPrimitive.int, pipeline.builtInHandOvers, "$name: hand-overs")
        val heard = rig.model.samplesSeen.filter { it != 0f }.map { Math.round(Math.abs(it) * 10) / 10.0 }.toSortedSet().toList()
        assertEquals(expected.getValue("chosenHeard").jsonArray.map { it.jsonPrimitive.double }, heard, "$name: the chosen model heard audio the starter had already taken")
        modelGate.open()
    }

    @Test
    fun `the starter hands over to the chosen model the same way in every shared case`() = runTest {
        assertTrue(handoverCases.size >= 9)
        for (entry in handoverCases) runHandoverCase(entry, this)
    }
}
