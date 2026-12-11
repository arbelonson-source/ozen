package com.arbelonson.ozen.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue
import kotlin.time.Duration.Companion.milliseconds
import kotlinx.coroutines.delay
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest

private val cloudKind = TranscriptionEngineKind.Cloud
private val phoneKind = TranscriptionEngineKind.WhisperKit

private fun cloudDown(kind: EngineUnavailability.Kind) =
    FakeEngine(kind = cloudKind, availability = EngineAvailability.unavailable(kind, "test"))

private fun TestScope.cloudPipeline(
    cloud: FakeEngine,
    detector: FakeSoundDetector? = null,
    audio: FakeAudioCapturer = FakeAudioCapturer(),
    network: FakeNetworkMonitor? = null,
): CaptionPipeline {
    val phone = FakeEngine(kind = phoneKind)
    phone.modelOnPhone = false
    val captions = captionPipeline(
        audio = audio,
        network = network,
        engineFactory = { settings -> if (settings.engine == cloudKind) cloud else phone },
        embedder = FakeEmbedder(),
        soundDetector = detector,
        recovery = AutoRecoveryPolicy(glitchDelays = listOf(0.01), downloadDelays = emptyList()),
    )
    captions.cloudWaitSeconds = 0.05
    return captions
}

private fun cloudSettings(): AppSettings {
    val settings = AppSettings.default
    settings.engine = cloudKind
    return settings
}

class CloudWaitTest {
    @Test
    fun `with no phone model, captions start again by themselves once the cloud answers`() = runTest {
        val cloud = cloudDown(EngineUnavailability.Kind.TemporarilyUnavailable)
        val captions = cloudPipeline(cloud)
        val notes = ArrayList<String>()
        captions.onEvent = { event -> notes.add(event.description) }
        captions.start(cloudSettings())
        assertTrue(eventually { cloud.prepareCount >= 4 && captions.scheduledRetry == null })
        assertFalse(captions.isCoveringForCloud)
        assertEquals(
            listOf("waiting for the cloud, asking it every 0.05 s"),
            notes.filter { it.startsWith("waiting for the cloud") },
        )
        cloud.availability = EngineAvailability.Available
        assertTrue(eventually { captions.phase == PipelinePhase.Listening && captions.activeEngineKind == cloudKind })
    }

    @Test
    fun `a key problem is not asked again on a timer`() = runTest {
        val cloud = cloudDown(EngineUnavailability.Kind.CloudKeyNeeded)
        val captions = cloudPipeline(cloud)
        captions.start(cloudSettings())
        assertTrue(eventually { captions.phase is PipelinePhase.Failed })
        val asked = cloud.prepareCount
        delay(300.milliseconds)
        cloud.availability = EngineAvailability.Available
        delay(300.milliseconds)
        assertEquals(asked, cloud.prepareCount)
        assertTrue(captions.phase is PipelinePhase.Failed)
    }

    @Test
    fun `a key problem that turns up during the wait ends it and is shown`() = runTest {
        val cloud = cloudDown(EngineUnavailability.Kind.TemporarilyUnavailable)
        val captions = cloudPipeline(cloud)
        captions.start(cloudSettings())
        assertTrue(eventually { cloud.prepareCount >= 4 && captions.scheduledRetry == null })
        cloud.availability = EngineAvailability.unavailable(EngineUnavailability.Kind.CloudKeyNeeded, "test")
        assertTrue(eventually { (captions.phase as? PipelinePhase.Failed)?.reason?.engineUnavailability?.kind == EngineUnavailability.Kind.CloudKeyNeeded })
        cloud.availability = EngineAvailability.Available
        delay(300.milliseconds)
        assertTrue(captions.phase is PipelinePhase.Failed)
    }

    @Test
    fun `stopping during the wait means nothing restarts when the cloud answers`() = runTest {
        val cloud = cloudDown(EngineUnavailability.Kind.TemporarilyUnavailable)
        val captions = cloudPipeline(cloud)
        captions.start(cloudSettings())
        assertTrue(eventually { cloud.prepareCount >= 4 && captions.scheduledRetry == null })
        captions.stop()
        val asked = cloud.prepareCount
        cloud.availability = EngineAvailability.Available
        delay(300.milliseconds)
        assertEquals(asked, cloud.prepareCount)
        assertFalse(captions.phase.isListening)
    }

    @Test
    fun `a smoke alarm still alerts while captions wait for the cloud`() = runTest {
        val cloud = cloudDown(EngineUnavailability.Kind.TemporarilyUnavailable)
        val detector = FakeSoundDetector()
        val captions = cloudPipeline(cloud, detector)
        captions.start(cloudSettings())
        assertTrue(eventually { cloud.prepareCount >= 4 && captions.scheduledRetry == null })
        assertTrue(eventually { captions.isListeningForSoundsOnly && captions.stats.soundDetectionRunning })
        detector.push(SoundObservation("smoke_detector", 0.9, 100.0))
        assertTrue(eventually { captions.soundAlerts.size == 1 })
        captions.stop()
    }

    @Test
    fun `no internet past the quick retries comes back by itself when the cloud answers`() = runTest {
        val cloud = cloudDown(EngineUnavailability.Kind.NoInternet)
        val captions = cloudPipeline(cloud)
        val notes = ArrayList<String>()
        captions.onEvent = { event -> notes.add(event.description) }
        captions.start(cloudSettings())
        assertTrue(eventually { cloud.prepareCount >= 4 && captions.scheduledRetry == null })
        assertEquals(EngineUnavailability.Kind.NoInternet, (captions.phase as PipelinePhase.Failed).reason.engineUnavailability?.kind)
        assertEquals(
            listOf("waiting for the cloud, asking it every 0.05 s"),
            notes.filter { it.startsWith("waiting for the cloud") },
        )
        cloud.availability = EngineAvailability.Available
        assertTrue(eventually { captions.phase == PipelinePhase.Listening && captions.activeEngineKind == cloudKind })
    }

    @Test
    fun `a timed out cloud is waited for too with sound alerts meanwhile`() = runTest {
        val cloud = FakeEngine(kind = cloudKind, availability = EngineAvailability.unavailable(EngineUnavailability.Kind.NoInternet, CloudSpeechError.TIMED_OUT_DETAIL))
        val captions = cloudPipeline(cloud, FakeSoundDetector())
        captions.start(cloudSettings())
        assertTrue(eventually { cloud.prepareCount >= 4 && captions.scheduledRetry == null })
        assertTrue(eventually { captions.isListeningForSoundsOnly && captions.stats.soundDetectionRunning })
        cloud.availability = EngineAvailability.Available
        assertTrue(eventually { captions.phase == PipelinePhase.Listening && captions.activeEngineKind == cloudKind })
    }

    private fun TestScope.withPhoneModel(cloud: FakeEngine, phone: FakeEngine): CaptionPipeline {
        val captions = captionPipeline(
            audio = FakeAudioCapturer(),
            engineFactory = { settings -> if (settings.engine == cloudKind) cloud else phone },
            embedder = FakeEmbedder(),
            recovery = AutoRecoveryPolicy(glitchDelays = listOf(0.01), downloadDelays = emptyList()),
        )
        captions.cloudWaitSeconds = 0.05
        return captions
    }

    @Test
    fun `amharic with a phone model installed gets no phone cover and waits for the cloud`() = runTest {
        for (kind in listOf(EngineUnavailability.Kind.NoInternet, EngineUnavailability.Kind.TemporarilyUnavailable)) {
            val cloud = cloudDown(kind)
            val phone = FakeEngine(kind = phoneKind)
            val captions = withPhoneModel(cloud, phone)
            val notes = ArrayList<String>()
            captions.onEvent = { event -> notes.add(event.description) }
            val settings = cloudSettings()
            settings.languageCode = "am"
            captions.start(settings)
            assertTrue(eventually { cloud.prepareCount >= 4 && captions.scheduledRetry == null }, "$kind")
            assertFalse(captions.isCoveringForCloud, "$kind")
            assertEquals(0, phone.prepareCount, "$kind")
            assertEquals(
                listOf("waiting for the cloud, asking it every 0.05 s"),
                notes.filter { it.startsWith("waiting for the cloud") },
            )
            cloud.availability = EngineAvailability.Available
            assertTrue(eventually { captions.phase == PipelinePhase.Listening && captions.activeEngineKind == cloudKind }, "$kind")
            assertEquals(0, phone.prepareCount, "$kind")
            captions.stop()
        }
    }

    @Test
    fun `hindi and hebrew with a phone model installed still take the phone cover`() = runTest {
        for (code in listOf("hi", "he")) {
            val cloud = cloudDown(EngineUnavailability.Kind.NoInternet)
            val phone = FakeEngine(kind = phoneKind)
            val captions = withPhoneModel(cloud, phone)
            val settings = cloudSettings()
            settings.languageCode = code
            captions.start(settings)
            assertTrue(eventually { captions.phase == PipelinePhase.Listening }, code)
            assertTrue(captions.isCoveringForCloud, code)
            assertEquals(phoneKind, captions.activeEngineKind, code)
            captions.stop()
        }
    }

    @Test
    fun `key credit and language problems start no checks`() = runTest {
        for (kind in listOf(EngineUnavailability.Kind.CloudKeyNeeded, EngineUnavailability.Kind.CloudOutOfCredit, EngineUnavailability.Kind.CloudLanguageNotCovered)) {
            val cloud = cloudDown(kind)
            val captions = cloudPipeline(cloud)
            val notes = ArrayList<String>()
            captions.onEvent = { event -> notes.add(event.description) }
            captions.start(cloudSettings())
            assertTrue(eventually { captions.phase is PipelinePhase.Failed })
            val asked = cloud.prepareCount
            delay(200.milliseconds)
            cloud.availability = EngineAvailability.Available
            delay(200.milliseconds)
            assertEquals(asked, cloud.prepareCount, "$kind")
            assertFalse(notes.any { it.startsWith("waiting for the cloud") }, "$kind")
        }
    }

    @Test
    fun `a tap during the no internet wait starts captions once and ends the wait`() = runTest {
        val cloud = cloudDown(EngineUnavailability.Kind.NoInternet)
        val captions = cloudPipeline(cloud)
        captions.start(cloudSettings())
        assertTrue(eventually { cloud.prepareCount >= 4 && captions.scheduledRetry == null })
        cloud.availability = EngineAvailability.Available
        captions.retryAfterTap()
        assertTrue(eventually { captions.phase == PipelinePhase.Listening })
        val asked = cloud.prepareCount
        delay(300.milliseconds)
        assertEquals(asked, cloud.prepareCount)
    }

    @Test
    fun `changing away from the cloud during the no internet wait ends it`() = runTest {
        val cloud = cloudDown(EngineUnavailability.Kind.NoInternet)
        val captions = cloudPipeline(cloud)
        captions.start(cloudSettings())
        assertTrue(eventually { cloud.prepareCount >= 4 && captions.scheduledRetry == null })
        val other = cloudSettings()
        other.engine = phoneKind
        captions.restart(other)
        val asked = cloud.prepareCount
        cloud.availability = EngineAvailability.Available
        delay(300.milliseconds)
        assertEquals(asked, cloud.prepareCount)
        assertTrue(captions.activeEngineKind != cloudKind)
    }

    @Test
    fun `stopping during the no internet wait means nothing restarts when the cloud answers`() = runTest {
        val cloud = cloudDown(EngineUnavailability.Kind.NoInternet)
        val captions = cloudPipeline(cloud)
        captions.start(cloudSettings())
        assertTrue(eventually { cloud.prepareCount >= 4 && captions.scheduledRetry == null })
        captions.stop()
        val asked = cloud.prepareCount
        cloud.availability = EngineAvailability.Available
        delay(300.milliseconds)
        assertEquals(asked, cloud.prepareCount)
    }

    @Test
    fun `a restart from the wait that fails the same way goes straight back to the wait quietly`() = runTest {
        val cloud = cloudDown(EngineUnavailability.Kind.NoInternet)
        val captions = cloudPipeline(cloud)
        val notes = ArrayList<String>()
        captions.onEvent = { event -> notes.add(event.description) }
        captions.start(cloudSettings())
        assertTrue(eventually { cloud.prepareCount >= 4 && captions.scheduledRetry == null })
        val retriesBefore = notes.count { it.startsWith("retry ") }
        val preparesBefore = cloud.prepareCount
        cloud.duringPrepare = {
            if (captions.phase !is PipelinePhase.Failed) cloud.availability = EngineAvailability.unavailable(EngineUnavailability.Kind.NoInternet, "test")
        }
        for (round in 1..2) {
            cloud.availability = EngineAvailability.Available
            assertTrue(eventually { cloud.prepareCount >= preparesBefore + round })
            assertTrue(eventually { captions.phase is PipelinePhase.Failed && cloud.availability != EngineAvailability.Available })
        }
        assertEquals(retriesBefore, notes.count { it.startsWith("retry ") })
        assertEquals(1, notes.count { it.startsWith("waiting for the cloud") })
        assertEquals(0, notes.count { it == "listening" })
        captions.stop()
    }

    @Test
    fun `a restart whose stream cannot open stays in the wait until the stream opens`() = runTest {
        val cloud = cloudDown(EngineUnavailability.Kind.NoInternet)
        cloud.connects = true
        val captions = cloudPipeline(cloud)
        val notes = ArrayList<String>()
        captions.onEvent = { event -> notes.add(event.description) }
        captions.start(cloudSettings())
        assertTrue(eventually { cloud.prepareCount >= 4 && captions.scheduledRetry == null })
        val retriesBefore = notes.count { it.startsWith("retry ") }
        val streamsBefore = cloud.streamsStarted
        var waitedAfterFirst = 0.0
        cloud.availability = EngineAvailability.Available
        for (round in 1..3) {
            assertTrue(eventually { cloud.streamsStarted >= streamsBefore + round })
            assertFalse(captions.phase.isListening)
            cloud.endStream(CloudSpeechError.Offline)
            assertTrue(eventually { (captions.phase as? PipelinePhase.Failed)?.reason?.engineUnavailability?.kind == EngineUnavailability.Kind.NoInternet })
            assertTrue(eventually { captions.outageWaited > 0.0 })
            if (round == 1) waitedAfterFirst = captions.outageWaited
        }
        assertTrue(captions.outageWaited > waitedAfterFirst, "${captions.outageWaited} after $waitedAfterFirst")
        assertEquals(0, notes.count { it == "listening" })
        assertEquals(1, notes.count { it.startsWith("waiting for the cloud") })
        assertEquals(retriesBefore, notes.count { it.startsWith("retry ") })
        assertTrue(eventually { cloud.streamsStarted >= streamsBefore + 4 })
        assertFalse(captions.phase.isListening)
        cloud.connect()
        assertTrue(eventually { captions.phase == PipelinePhase.Listening })
        assertEquals(1, notes.count { it == "listening" })
        assertEquals(0.0, captions.outageWaited)
        captions.stop()
    }

    @Test
    fun `a connected stream that stays silent is listening`() = runTest {
        val cloud = cloudDown(EngineUnavailability.Kind.NoInternet)
        cloud.connects = true
        val captions = cloudPipeline(cloud)
        captions.start(cloudSettings())
        assertTrue(eventually { cloud.prepareCount >= 4 && captions.scheduledRetry == null })
        cloud.availability = EngineAvailability.Available
        assertTrue(eventually { cloud.streamsStarted >= 1 })
        assertFalse(captions.phase.isListening)
        cloud.connect()
        assertTrue(eventually { captions.phase == PipelinePhase.Listening && captions.activeEngineKind == cloudKind })
        captions.stop()
    }

    @Test
    fun `a connection coming back during the no internet wait asks the cloud now and waits for the stream to open without fresh quick retries`() = runTest {
        val cloud = cloudDown(EngineUnavailability.Kind.NoInternet)
        cloud.connects = true
        val network = FakeNetworkMonitor(NetworkConditions.wifi)
        val captions = cloudPipeline(cloud, network = network)
        captions.cloudWaitSeconds = 30.0
        val notes = ArrayList<String>()
        captions.onEvent = { event -> notes.add(event.description) }
        captions.start(cloudSettings())
        assertTrue(eventually { notes.any { it.startsWith("waiting for the cloud") } })
        val retriesBefore = notes.count { it.startsWith("retry ") }
        cloud.availability = EngineAvailability.Available
        network.change(NetworkConditions.cellular)
        assertTrue(eventually { cloud.streamsStarted >= 1 })
        assertFalse(captions.phase.isListening)
        assertEquals(retriesBefore, notes.count { it.startsWith("retry ") })
        cloud.connect()
        assertTrue(eventually { captions.phase == PipelinePhase.Listening })
        captions.stop()
    }

    @Test
    fun `a microphone lost while the restart waits for the stream to open fails at once and a later connection does not listen`() = runTest {
        val cloud = cloudDown(EngineUnavailability.Kind.NoInternet)
        cloud.connects = true
        val audio = FakeAudioCapturer()
        val captions = cloudPipeline(cloud, audio = audio)
        captions.start(cloudSettings())
        assertTrue(eventually { cloud.prepareCount >= 4 && captions.scheduledRetry == null })
        cloud.availability = EngineAvailability.Available
        assertTrue(eventually { cloud.streamsStarted >= 1 })
        assertFalse(captions.phase.isListening)
        audio.onCaptureLost?.invoke()
        assertEquals(PipelineFailure.Kind.AudioSessionFailed, (captions.phase as? PipelinePhase.Failed)?.reason?.kind)
        cloud.connect()
        delay(100.milliseconds)
        assertFalse(captions.phase.isListening)
        captions.stop()
    }
}
