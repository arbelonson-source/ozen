package com.arbelonson.ozen

import com.arbelonson.ozen.core.AppSettings
import com.arbelonson.ozen.core.AudioCapturing
import com.arbelonson.ozen.core.AudioInputDescriptor
import com.arbelonson.ozen.core.AudioPermission
import com.arbelonson.ozen.core.AudioPortType
import com.arbelonson.ozen.core.AudioStallWatchdog
import com.arbelonson.ozen.core.CaptionPipeline
import com.arbelonson.ozen.core.EngineAvailability
import com.arbelonson.ozen.core.EnginePreparationProgress
import com.arbelonson.ozen.core.EngineUnavailability
import com.arbelonson.ozen.core.PipelinePhase
import com.arbelonson.ozen.core.SpeakerEmbedding
import com.arbelonson.ozen.core.SpeakerProfile
import com.arbelonson.ozen.core.TranscriptHistoryStore
import com.arbelonson.ozen.core.TranscriptHistoryWriter
import com.arbelonson.ozen.core.TranscriptToken
import com.arbelonson.ozen.core.TranscriptionEngine
import com.arbelonson.ozen.core.TranscriptionEngineKind
import java.nio.file.Files
import java.util.UUID
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertTrue
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.channelFlow
import kotlinx.coroutines.flow.receiveAsFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.runTest

class ConversationSaverReplayTest {
    private class Microphone : AudioCapturing {
        val chunks = Channel<FloatArray>(Channel.UNLIMITED)
        override val availableInputs = listOf(AudioInputDescriptor("builtin", "Microphone", AudioPortType.BuiltInMic))
        override val selectedInputUID = availableInputs.single().uid
        override val inputLevel = 0f
        override var onInputsChanged: (() -> Unit)? = null
        override var onCaptureLost: (() -> Unit)? = null
        override suspend fun requestPermission() = AudioPermission.Granted
        override suspend fun prepareSession(preferredInputUID: String?) = Unit
        override fun startCapture() = chunks.receiveAsFlow()
        override fun stopCapture() = Unit
        override fun selectInput(uid: String) = Unit
        override fun refreshInputs() = Unit
    }

    private class Engine(
        override val kind: TranscriptionEngineKind,
        override val reportsSpeechPositions: Boolean = true,
    ) : TranscriptionEngine {
        var tokens = Channel<TranscriptToken>(Channel.UNLIMITED)
        var samples = 0
        override suspend fun prepare(languageCode: String, progress: (EnginePreparationProgress) -> Unit) = EngineAvailability.Available
        override fun stream(languageCode: String, audio: Flow<FloatArray>) = channelFlow {
            tokens = Channel(Channel.UNLIMITED)
            val input = launch { audio.collect { samples += it.size } }
            for (token in tokens) send(token)
            input.cancel()
        }
    }

    @Test
    fun replayedPrivateGuestStaysVisibleAndOutOfHistory() = privateGuest(disconnect = true)

    @Test
    fun delayedFirstGuestTokenAfterSavingResumesStaysOutOfHistory() = privateGuest(disconnect = false)

    @Test
    fun untimedFirstGuestTokenBeforeNewAudioStaysOutOfHistory() = privateGuest(disconnect = false, timed = false)

    @Test fun builtInSwitches() = matrix(TranscriptionEngineKind.AppleSpeech)
    @Test fun cloudSwitches() = matrix(TranscriptionEngineKind.Cloud)
    @Test fun phoneSwitches() = matrix(TranscriptionEngineKind.WhisperKit)
    @Test fun homeSwitches() = matrix(TranscriptionEngineKind.HomeServer)

    private fun matrix(kind: TranscriptionEngineKind) {
        val rows = java.io.File(System.getProperty("ozen.fixtures"), "logic/history-switches.txt").readLines()
        val timed = kind == TranscriptionEngineKind.HomeServer || kind == TranscriptionEngineKind.WhisperKit
        for (hide in listOf(false, true)) for (row in rows) privateGuest(false, timed, kind, row, hide)
    }

    private fun privateGuest(
        disconnect: Boolean,
        timed: Boolean = true,
        kind: TranscriptionEngineKind = TranscriptionEngineKind.HomeServer,
        row: String? = null,
        hide: Boolean = true,
    ) = runTest {
        val home = Engine(kind, reportsSpeechPositions = timed)
        val phone = Engine(TranscriptionEngineKind.WhisperKit)
        val microphone = Microphone()
        val reader = SpeakerProfile(name = "Dana", embedding = floatArrayOf(1f, 0f, 0f), hidden = true)
        val settings = AppSettings.default.apply {
            engine = home.kind
            homeServerAddress = "10.0.0.5"
            if (hide) speakerProfiles = listOf(reader)
        }
        val now = { 1_800_000_000.0 + testScheduler.currentTime / 1_000.0 }
        val pipeline = CaptionPipeline(
            scope = backgroundScope, audio = microphone, engineFactory = { if (it.engine == home.kind) home else phone },
            embedder = object : SpeakerEmbedding {
                override fun embed(samples: FloatArray, sampleRate: Double) = floatArrayOf(0f, 1f, 0f)
            },
            now = now, timeSource = testScheduler.timeSource, embedderContext = StandardTestDispatcher(testScheduler),
            audioWatchdog = AudioStallWatchdog.disabled,
        )
        val folder = Files.createTempDirectory("ozen-history-replay").toFile()
        val store = TranscriptHistoryStore(folder)
        val writer = TranscriptHistoryWriter(store)
        val saver = ConversationSaver(
            writer = writer, lines = { pipeline.segments }, pendingLineIDs = pipeline::pendingLineIDs,
            isListening = { pipeline.phase.isListening }, settings = { settings }, transcribing = { settings },
            speakerName = { null }, inputName = { null }, startNewConversation = {}, scope = backgroundScope,
            setSaveHistory = { on ->
                pipeline.historySavingResumed()
                settings.saveHistory = on
            },
            now = now,
        )
        pipeline.onLineSplit = saver::lineSplit
        pipeline.onPrivateLine = saver::excludeFromHistory
        suspend fun speech() {
            microphone.chunks.send(FloatArray(24_000) { -0.5f })
            testScheduler.runCurrent()
            testScheduler.advanceTimeBy(1_500)
        }
        suspend fun Engine.words(text: String, start: Int, final: Boolean = true): UUID {
            val id = UUID.randomUUID()
            val position = start.takeIf { reportsSpeechPositions }
            tokens.send(TranscriptToken(id, text, final, now(), speechStartSample = position, speechEndSample = position?.plus(24_000)))
            testScheduler.runCurrent()
            return id
        }
        try {
            if (hide) pipeline.enroll(reader)
            pipeline.start(settings)
            assertEquals(PipelinePhase.Listening, pipeline.phase)
            if (!disconnect) {
                saver.switchSaving(false).invoke()
                speech()
                assertEquals(24_000, home.samples)
                assertEquals(0, pipeline.stats.tokensReceived)
                assertTrue(pipeline.pendingLineIDs().isEmpty())
                val old = home.tokens
                if (row?.startsWith("before ") == true) saver.clear { pipeline.clearTranscript() }
                saver.switchSaving(true).invoke()
                if (row != null) {
                    if (row.startsWith("between ")) saver.clear { pipeline.clearTranscript() }
                    if (row.endsWith("after")) speech()
                    old.send(TranscriptToken(UUID.randomUUID(), "Private appointment", true, now(),
                        speechStartSample = if (timed) 0 else null, speechEndSample = if (timed) 24_000 else null))
                    if (kind == TranscriptionEngineKind.AppleSpeech) old.close()
                    testScheduler.runCurrent()
                    if (row.endsWith("before")) speech()
                    home.words("Lunch is ready", 24_000)
                    // Both replies can arrive in the same turn while voice matching waits for more audio.
                    testScheduler.advanceTimeBy(5_000)
                    assertEquals("Lunch is ready", pipeline.segments.lastOrNull()?.text, "$row hide=$hide")
                    pipeline.segments.forEach { saver.toggleLiveStar(it.id) }
                    if (row.startsWith("after ")) saver.clear { pipeline.clearTranscript() }
                    saver.switchSaving(false).invoke()
                    speech()
                    home.words("Private address", 48_000)
                    saver.save(ended = true)
                    writer.waitUntilIdle()
                    val reopened = TranscriptHistoryStore(folder)
                    val records = reopened.listSummaries().mapNotNull { reopened.load(it.id) }
                    val export = TranscriptHistoryStore.exportAllText(records, { 0 }, false)
                    assertEquals(listOf("Lunch is ready"), records.flatMap { it.segments }.map { it.text }, row)
                    assertTrue(export != null && "Private" !in export && "Lunch is ready" in export, row)
                    assertEquals(listOf("Lunch is ready"), reopened.starredLines().map { it.segment.text }, row)
                    return@runTest
                }
                val delayed = home.words("The private reply", 0)
                assertEquals(listOf(delayed), pipeline.segments.map { it.id })
                speech()
                assertEquals(48_000, home.samples)
                val next = home.words("See you tomorrow", 24_000)
                assertEquals(listOf(delayed, next), pipeline.segments.map { it.id })
                saver.save(ended = true)
                assertEquals(listOf(next), assertNotNull(store.load(saver.currentId)).segments.map { it.id })
                assertEquals(listOf(null, saver.currentId), pipeline.segments.indices.map(saver::savedConversation))
                return@runTest
            }
            speech()
            val first = home.words("Good morning", 0)
            assertEquals(listOf(first), pipeline.segments.map { it.id })
            val before = saver.currentId
            saver.switchSaving(false).invoke()
            speech()
            val pending = home.words("The private", 24_000, final = false)
            assertEquals(listOf(first), pipeline.segments.map { it.id })
            assertEquals(setOf(pending), pipeline.pendingLineIDs())
            saver.switchSaving(true).invoke()
            val after = saver.currentId

            home.tokens.close(EngineUnavailability(EngineUnavailability.Kind.HomeServerUnreachable, "disconnected"))
            testScheduler.runCurrent()
            assertTrue(pipeline.isCoveringForCloud)
            assertEquals(48_000, phone.samples)
            val replay = phone.words("The private reply", 24_000)
            assertEquals(listOf(first, replay), pipeline.segments.map { it.id })
            speech()
            val next = phone.words("See you tomorrow", 48_000)
            assertEquals(listOf(first, replay, next), pipeline.segments.map { it.id })
            saver.save(ended = true)

            assertEquals(listOf(first), assertNotNull(store.load(before)).segments.map { it.id })
            assertEquals(listOf(next), assertNotNull(store.load(after)).segments.map { it.id })
            assertEquals(listOf(before, null, after), pipeline.segments.indices.map(saver::savedConversation))
        } finally {
            pipeline.stop()
            writer.waitUntilIdle()
            folder.deleteRecursively()
        }
    }
}
