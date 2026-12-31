package com.arbelonson.ozen.core

import java.util.UUID
import java.util.concurrent.Executor
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.runTest

@OptIn(kotlinx.coroutines.ExperimentalCoroutinesApi::class)
class PhoneModelPauseTest {
    @Test
    fun deletingTheReaderDuringPreparationDiscardsUnclassifiedAudioButKeepsLaterSpeech() = runTest {
        val audio = FakeAudioCapturer()
        val current = FakeEngine()
        val gate = PrepareGate()
        val ready = FakeEngine().apply { prepareGate = gate }
        val pipeline = captionPipeline(
            audio, { if (it.whisperModelVariant == "small") ready else current },
            audioWatchdog = AudioStallWatchdog.disabled,
        )
        val settings = AppSettings.default.apply {
            whisperModelVariant = "base"
            speakerProfiles = listOf(SpeakerProfile(name = "Reader", embedding = floatArrayOf(1f, 0f, 0f), hidden = true))
        }
        try {
            pipeline.setSpeakerProfiles(settings.speakerProfiles)
            pipeline.start(settings)
            val changed = settings.copy().apply { whisperModelVariant = "small" }
            val switching = launch { pipeline.phoneModelChanged("small", null) { changed } }
            assertTrue(eventually { ready.heldPrepares == 1 && audio.isCapturing })
            audio.push(FloatArray(24_000) { 0.5f })
            testScheduler.runCurrent()
            assertEquals(24_000, pipeline.recentAudioSamples.size)
            pipeline.setSpeakerProfiles(emptyList())
            audio.push(FloatArray(24_000) { -0.5f })
            testScheduler.runCurrent()
            assertEquals(48_000, pipeline.recentAudioSamples.size)
            gate.open()
            switching.join()
            testScheduler.runCurrent()
            assertTrue(pipeline.activeSettings?.speakerProfiles?.isEmpty() == true)
            assertEquals(24_000, ready.samplesSeen.size)
            assertTrue(ready.samplesSeen.all { it == -0.5f })
        } finally {
            gate.open()
            pipeline.stop()
        }
    }

    @Test
    fun aRecorderLostDuringACallCannotStartTheNewModelOnAClosedStream() = runTest {
        val audio = FakeAudioCapturer()
        val current = FakeEngine()
        val ready = FakeEngine()
        val pipeline = captionPipeline(audio, { if (it.whisperModelVariant == "small") ready else current })
        val settings = AppSettings.default.apply { whisperModelVariant = "base" }
        try {
            pipeline.start(settings)
            val oldLoss = checkNotNull(audio.onCaptureLost)
            ready.duringPrepare = {
                pipeline.systemInterruptionChanged(true)
                oldLoss()
                assertTrue(audio.isCapturing)
                audio.stopCapture()
                checkNotNull(audio.onCaptureLost).invoke()
            }
            val changed = settings.copy().apply { whisperModelVariant = "small" }
            pipeline.phoneModelChanged("small", null) { changed }
            assertEquals(0, ready.streamsStarted)
            assertEquals(PipelineFailure.Kind.AudioSessionFailed, pipeline.phase.failure?.kind)
            assertEquals(null, pipeline.scheduledRetry)
            ready.duringPrepare = null
            pipeline.systemInterruptionChanged(false)
            assertTrue(eventually { pipeline.phase.isListening && audio.isCapturing })
            assertEquals(1, ready.streamsStarted)
        } finally {
            pipeline.stop()
        }
    }

    @Test
    fun reselectingBeforeTheDownloadCallbackRunsKeepsThePendingFinal() = runTest {
        val audio = FakeAudioCapturer()
        val current = FakeEngine()
        val pipeline = captionPipeline(audio, { current }, audioWatchdog = AudioStallWatchdog.disabled)
        val original = AppSettings.default.apply {
            engine = TranscriptionEngineKind.WhisperKit
            whisperModelVariant = phoneModel.variant
        }
        val other = PhoneModelCatalog.offered(original.spokenLanguage).first { it.file != original.phoneModel.file }
        var saved = original
        fun choose(choice: AppSettings) {
            saved = choice
            launch {
                pipeline.phoneModelChanged(saved.whisperModelVariant, saved.phoneModelFile) { saved }
            }
        }
        try {
            pipeline.start(original)
            testScheduler.runCurrent()
            current.countFinalWithoutDelivering()
            // The download completes with a tap on the running model already in the main queue.
            launch {
                choose(original.copy().apply {
                    phoneModelFile = other.file
                    whisperModelVariant = other.variant
                })
            }
            launch { choose(original) }
            testScheduler.runCurrent()
            assertEquals(1, current.streamsStarted)
            assertTrue("stopCapture" !in audio.calls)
            current.emit(TranscriptToken(UUID.randomUUID(), "Meet at noon", true, virtualNow()), counted = false)
            testScheduler.runCurrent()
            assertEquals("Meet at noon", pipeline.segments.single().text)
        } finally {
            pipeline.stop()
        }
    }

    @Test
    fun choosingTheCurrentModelAgainKeepsThePendingFinalOnTheSameStream() = runTest {
        val audio = FakeAudioCapturer()
        val current = FakeEngine()
        val replacement = FakeEngine()
        val pipeline = captionPipeline(
            audio, { if (it.whisperModelVariant == "small") replacement else current },
            audioWatchdog = AudioStallWatchdog.disabled,
        )
        val original = AppSettings.default.apply {
            engine = TranscriptionEngineKind.WhisperKit
            whisperModelVariant = "base"
        }
        try {
            pipeline.start(original)
            current.countFinalWithoutDelivering()
            val changed = original.copy().apply { whisperModelVariant = "small" }
            val switching = launch { pipeline.phoneModelChanged("small", null) { changed } }
            testScheduler.runCurrent()
            assertEquals(0, replacement.prepareCount)
            pipeline.phoneModelChanged("base", null) { original }
            testScheduler.advanceTimeBy(500)
            assertTrue(switching.isCompleted)
            assertEquals(1, current.streamsStarted)
            assertEquals(0, replacement.prepareCount)
            assertTrue("stopCapture" !in audio.calls)
            current.emit(TranscriptToken(UUID.randomUUID(), "Meet at noon", true, virtualNow()), counted = false)
            testScheduler.runCurrent()
            assertEquals("Meet at noon", pipeline.segments.single().text)
            pipeline.restart(original)
            assertEquals(2, current.streamsStarted)
        } finally {
            pipeline.stop()
        }
    }

    @Test
    fun choosingAnInstalledModelKeepsTheBuiltInCaptionsThroughTheFinal() = runTest {
        val audio = FakeAudioCapturer()
        val waiting = FakeEngine().apply { pendingDownload = 626 }
        val builtIn = FakeEngine(TranscriptionEngineKind.AppleSpeech)
        val ready = FakeEngine().apply { duringPrepare = { assertTrue(audio.isCapturing) } }
        val pipeline = captionPipeline(
            audio, {
                when {
                    it.engine == TranscriptionEngineKind.AppleSpeech -> builtIn
                    it.whisperModelVariant == "small" -> ready
                    else -> waiting
                }
            },
            recovery = AutoRecoveryPolicy.disabled(),
            network = FakeNetworkMonitor(NetworkConditions.cellular),
            audioWatchdog = AudioStallWatchdog.disabled,
        )
        val chosen = AppSettings.default.apply {
            engine = TranscriptionEngineKind.WhisperKit
            whisperModelVariant = "base"
            allowServerFallbackForAppleSpeech = true
        }
        try {
            pipeline.start(chosen)
            pipeline.captionWithBuiltInWhileWaiting(chosen)
            assertTrue(pipeline.isCoveringForCloud && pipeline.phase.isListening)
            val id = UUID.randomUUID()
            builtIn.emit(TranscriptToken(id, "Meet", false, virtualNow()))
            testScheduler.runCurrent()
            assertEquals("Meet", pipeline.segments.single().text)
            val next = chosen.copy().apply { whisperModelVariant = "small" }
            val switching = launch { pipeline.phoneModelChanged("small", null) { next } }
            testScheduler.runCurrent()
            assertEquals(0, ready.prepareCount)
            builtIn.emit(TranscriptToken(id, "Meet at noon", true, virtualNow()))
            testScheduler.advanceTimeBy(1_500)
            assertTrue(switching.isCompleted)
            assertEquals(1, ready.prepareCount)
            assertEquals("Meet at noon", pipeline.segments.single().text)
        } finally {
            pipeline.stop()
        }
    }

    @Test
    fun aShortReplyStillInThePhoneDecoderSurvivesTheReturnToCloudCaptions() = runTest {
        val phone = FakeEngine(TranscriptionEngineKind.WhisperKit).apply { undecodedSpeech = true }
        val cloud = FakeEngine(TranscriptionEngineKind.Cloud)
        val pipeline = captionPipeline(
            FakeAudioCapturer(), { if (it.engine == TranscriptionEngineKind.Cloud) cloud else phone },
            audioWatchdog = AudioStallWatchdog.disabled,
        )
        pipeline.cloudRecheckSeconds = 0.1
        pipeline.homeServerSwitchBackQuietSeconds = 0.0
        try {
            pipeline.start(AppSettings.default.apply { engine = TranscriptionEngineKind.Cloud })
            cloud.endStream(throwing = EngineUnavailability(EngineUnavailability.Kind.NoInternet, "offline"))
            assertTrue(eventually { pipeline.isCoveringForCloud && pipeline.phase.isListening })
            testScheduler.advanceTimeBy(500)
            assertTrue(pipeline.isCoveringForCloud)
            phone.emit(TranscriptToken(UUID.randomUUID(), "Yes", true, virtualNow()))
            phone.undecodedSpeech = false
            testScheduler.advanceTimeBy(1_000)
            assertEquals(TranscriptionEngineKind.Cloud, pipeline.activeEngineKind)
            assertEquals("Yes", pipeline.segments.single().text)
        } finally {
            pipeline.stop()
        }
    }

    @Test
    fun showingTheReaderDuringModelLoadKeepsEarlierReaderSpeechPrivate() = checkReaderEdit(false, false)

    @Test
    fun showingTheReaderAfterLoadingKeepsTheDelayedFirstLinePrivate() = checkReaderEdit(true, false)

    @Test
    fun deletingTheReaderAfterLoadingKeepsTheDelayedFirstLinePrivate() = checkReaderEdit(true, true)

    @Test
    fun deletingARevealedReaderDoesNotReleaseTheEarlierPrivateLine() = checkReaderEdit(false, true)

    @Test
    fun deletingTheReaderWhileVoiceChecksArePendingKeepsOnlyTheGuestAndTheirAlert() = runTest {
        val audio = FakeAudioCapturer()
        val current = FakeEngine()
        val gate = PrepareGate()
        val ready = FakeEngine().apply {
            prepareGate = gate
            reportsSpeechPositions = true
        }
        val voices = ArrayDeque<Runnable>()
        val pipeline = captionPipeline(
            audio, { if (it.whisperModelVariant == "small") ready else current },
            audioWatchdog = AudioStallWatchdog.disabled,
            embedderContext = Executor { voices.addLast(it) }.asCoroutineDispatcher(),
        )
        val settings = AppSettings.default.apply {
            whisperModelVariant = "base"
            speakerProfiles = listOf(SpeakerProfile(name = "Reader", embedding = floatArrayOf(1f, 0f, 0f), hidden = true))
            keywordAlerts = listOf(KeywordAlert(phrase = "Avi"), KeywordAlert(phrase = "Dana"))
        }
        val shown = mutableSetOf<String>()
        val alerts = mutableListOf<String>()
        pipeline.onCaptionsChanged = { shown.addAll(pipeline.segments.map { it.text }) }
        pipeline.onKeywordHits = { _, line -> alerts.add(line.text) }
        fun finishVoices() {
            testScheduler.runCurrent()
            while (voices.isNotEmpty()) {
                voices.removeFirst().run()
                testScheduler.runCurrent()
            }
        }
        try {
            pipeline.setSpeakerProfiles(settings.speakerProfiles)
            pipeline.start(settings)
            val changed = settings.copy().apply { whisperModelVariant = "small" }
            val switching = launch { pipeline.phoneModelChanged("small", null) { changed } }
            assertTrue(eventually { ready.heldPrepares == 1 && audio.isCapturing })
            repeat(2) { audio.push(FloatArray(24_000) { 0.5f }) }
            testScheduler.runCurrent()
            assertEquals(48_000, pipeline.recentAudioSamples.size)
            gate.open()
            switching.join()
            testScheduler.runCurrent()
            assertEquals(1, voices.size)
            repeat(2) { audio.push(FloatArray(24_000) { -0.5f }) }
            testScheduler.runCurrent()
            assertEquals(96_000, ready.samplesSeen.size)
            val reader = UUID.randomUUID()
            val guest = UUID.randomUUID()
            val reply = "Dana came home"
            ready.emit(TranscriptToken(reader, "Avi reads aloud", true, virtualNow(),
                speechStartSample = 0, speechEndSample = 48_000))
            ready.emit(TranscriptToken(guest, reply, true, virtualNow(),
                speechStartSample = 48_000, speechEndSample = 96_000))
            testScheduler.runCurrent()
            assertEquals(setOf(reader, guest), pipeline.pendingLineIDs())
            assertTrue(shown.isEmpty() && alerts.isEmpty())
            pipeline.setSpeakerProfiles(emptyList())
            finishVoices()
            assertTrue(pipeline.activeSettings?.speakerProfiles?.isEmpty() == true)
            assertTrue(pipeline.pendingLineIDs().isEmpty())
            pipeline.stop()
            assertEquals(setOf(reply), shown)
            assertEquals(listOf(reply), alerts)
            assertEquals(listOf(reply), pipeline.segments.map { it.text })
        } finally {
            gate.open()
            pipeline.stop()
            finishVoices()
        }
    }

    private fun checkReaderEdit(afterStart: Boolean, delete: Boolean) = runTest {
        val audio = FakeAudioCapturer()
        val current = FakeEngine()
        val gate = PrepareGate()
        val ready = FakeEngine().apply {
            prepareGate = gate
            reportsSpeechPositions = true
        }
        val pipeline = captionPipeline(
            audio, { if (it.whisperModelVariant == "small") ready else current },
            audioWatchdog = AudioStallWatchdog.disabled,
        )
        val reader = SpeakerProfile(name = "Reader", embedding = floatArrayOf(1f, 0f, 0f), hidden = true)
        val settings = AppSettings.default.apply {
            engine = TranscriptionEngineKind.WhisperKit
            whisperModelVariant = "base"
            speakerProfiles = listOf(reader)
            keywordAlerts = listOf(KeywordAlert(phrase = "Avi"), KeywordAlert(phrase = "Dana"))
        }
        val shown = mutableSetOf<String>()
        val alerts = mutableListOf<String>()
        pipeline.onCaptionsChanged = { shown.addAll(pipeline.segments.map { it.text }) }
        pipeline.onKeywordHits = { _, line -> alerts.add(line.text) }
        fun speak(sample: Float) {
            repeat(2) {
                audio.push(FloatArray(24_000) { sample })
                testScheduler.runCurrent()
            }
        }
        fun finalWords(text: String, start: Int) {
            ready.emit(TranscriptToken(UUID.randomUUID(), text, true, virtualNow(),
                speechStartSample = start, speechEndSample = start + 48_000))
            testScheduler.runCurrent()
        }
        try {
            pipeline.setSpeakerProfiles(settings.speakerProfiles)
            pipeline.start(settings)
            val changed = settings.copy().apply { whisperModelVariant = "small" }
            val switching = launch { pipeline.phoneModelChanged("small", null) { changed } }
            assertTrue(eventually { ready.heldPrepares == 1 && audio.isCapturing })
            val initial = pipeline.recentAudioSamples.size
            speak(0.5f)
            assertEquals(initial + 48_000, pipeline.recentAudioSamples.size)
            val visible = listOf(reader.copy(hidden = false))
            if (!afterStart) {
                if (!delete) speak(-0.5f)
                pipeline.setSpeakerProfiles(visible)
                if (delete) speak(-0.5f)
                speak(0.5f)
                assertEquals(initial + 144_000, pipeline.recentAudioSamples.size)
            }
            assertEquals(1, ready.heldPrepares)
            assertEquals(0, ready.streamsStarted)
            gate.open()
            switching.join()
            testScheduler.runCurrent()
            val profiles = if (delete) emptyList() else visible
            if (delete || afterStart) pipeline.setSpeakerProfiles(profiles)
            if (afterStart) {
                speak(-0.5f)
                speak(0.5f)
            }
            assertEquals(profiles, pipeline.activeSettings?.speakerProfiles)
            assertEquals(144_000, ready.samplesSeen.size)

            val privateLine = "Avi reads aloud"
            val guest = "Dana came home"
            val reply = "We can go now"
            val before = pipeline.stats.tokensReceived
            finalWords(privateLine, 0)
            finalWords(guest, 48_000)
            finalWords(reply, 96_000)
            assertEquals(before + 3, pipeline.stats.tokensReceived)
            pipeline.stop()
            assertEquals(1, pipeline.segments.count { it.text == guest })
            assertEquals(1, pipeline.segments.count { it.text == reply })
            assertTrue(privateLine !in shown && privateLine !in alerts, "Shown $shown, alerted $alerts")
            assertEquals(listOf(guest, reply), pipeline.segments.map { it.text })
            assertEquals(listOf(guest), alerts)
        } finally {
            gate.open()
            pipeline.stop()
        }
    }

    @Test
    fun aReadyModelWaitsForTheFinalAndFiltersAudioCapturedDuringItsLoad() = switchAtPause(stop = false)

    @Test
    fun stoppingDuringSpeechCancelsTheModelChange() = switchAtPause(stop = true)

    @Test
    fun aFinalFollowedByRegularQuietChunksLetsTheModelSwitchWhileTheMicrophoneRuns() = runTest {
        val audio = FakeAudioCapturer().apply {
            captureFlow = {
                flow {
                    repeat(60) {
                        delay(100)
                        emit(FloatArray(1_600))
                    }
                }
            }
        }
        val current = FakeEngine().apply { intake = AudioIntake(null) }
        val ready = FakeEngine()
        val pipeline = captionPipeline(
            audio, { if (it.whisperModelVariant == "small") ready else current },
            audioWatchdog = AudioStallWatchdog.disabled,
        )
        val settings = AppSettings.default.apply {
            engine = TranscriptionEngineKind.WhisperKit
            whisperModelVariant = "base"
        }
        try {
            pipeline.start(settings)
            testScheduler.runCurrent()
            current.countFinalWithoutDelivering()
            val changed = settings.copy().apply { whisperModelVariant = "small" }
            val switching = launch { pipeline.phoneModelChanged("small", null) { changed } }
            testScheduler.advanceTimeBy(500)
            testScheduler.runCurrent()
            assertEquals(8_000L, current.intakeSamples)
            assertEquals(0, ready.prepareCount)
            current.emit(TranscriptToken(UUID.randomUUID(), "Meet at noon", true, virtualNow()), counted = false)
            testScheduler.advanceTimeBy(3_000)
            testScheduler.runCurrent()
            assertEquals("Meet at noon", pipeline.segments.single().text)
            assertTrue(switching.isCompleted, "The microphone is still sending silence")
            assertEquals(1, ready.prepareCount)
            assertTrue(ready.chunksSeen > 0)
        } finally {
            pipeline.stop()
        }
    }

    private fun switchAtPause(stop: Boolean) = runTest {
        val audio = FakeAudioCapturer()
        val current = FakeEngine()
        val ready = FakeEngine()
        val pipeline = captionPipeline(
            audio, { if (it.whisperModelVariant == "small") ready else current },
            audioWatchdog = AudioStallWatchdog.disabled,
        )
        val settings = AppSettings.default.apply {
            engine = TranscriptionEngineKind.WhisperKit
            whisperModelVariant = "base"
        }
        val hidden = SpeakerProfile(name = "Reader", embedding = floatArrayOf(1f, 0f, 0f), hidden = true)
        val shown = mutableListOf<String>()
        pipeline.onCaptionsChanged = { shown.addAll(pipeline.segments.map { it.text }) }
        ready.duringPrepare = {
            assertTrue(audio.isCapturing)
            repeat(2) { audio.push(FloatArray(24_000) { 0.5f }) }
        }
        try {
            pipeline.start(settings)
            val id = UUID.randomUUID()
            current.emit(TranscriptToken(id, "Meet", false, virtualNow()))
            testScheduler.runCurrent()
            assertEquals("Meet", pipeline.segments.single().text)
            val changed = settings.copy().apply { whisperModelVariant = "small" }
            val switching = launch { pipeline.phoneModelChanged("small", null) { changed } }
            testScheduler.runCurrent()
            assertEquals(0, ready.prepareCount)
            assertTrue(audio.isCapturing)
            if (stop) {
                pipeline.stop()
                testScheduler.advanceTimeBy(500)
                testScheduler.runCurrent()
                assertTrue(switching.isCompleted)
                assertEquals(0, ready.prepareCount)
                assertTrue(!audio.isCapturing)
                return@runTest
            }
            current.emit(TranscriptToken(id, "Meet at noon", true, virtualNow()))
            testScheduler.runCurrent()
            pipeline.setSpeakerProfiles(listOf(hidden))
            testScheduler.advanceTimeBy(500)
            testScheduler.runCurrent()
            assertTrue(switching.isCompleted)
            assertEquals(48_000, ready.samplesSeen.size)
            assertEquals(1, ready.prepareCount)
            assertEquals(listOf(hidden), pipeline.activeSettings?.speakerProfiles)
            assertEquals("Meet at noon", pipeline.segments.single().text)
            val before = pipeline.stats.tokensReceived
            ready.emit(TranscriptToken(UUID.randomUUID(), "Private words", true, virtualNow(),
                speechStartSample = 0, speechEndSample = 48_000))
            testScheduler.runCurrent()
            assertEquals(before + 1, pipeline.stats.tokensReceived)
            pipeline.stop()
            assertTrue("Private words" !in shown)
            assertEquals("Meet at noon", pipeline.segments.single().text)
        } finally {
            pipeline.stop()
        }
    }
}
