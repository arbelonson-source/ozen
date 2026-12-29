package com.arbelonson.ozen.core

import java.nio.file.Files
import java.util.UUID
import kotlin.math.abs
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import kotlinx.coroutines.delay
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest

/**
 * The phone notices a home computer that vanished without a clean close
 * only 8-35 s later; what was said meanwhile is heard again by the phone's
 * own model, as on the iPhone (CaptionPipelineHomeLossTests).
 */
class HomeServerReplayTest {
    private class Rig(val captions: CaptionPipeline, val audio: FakeAudioCapturer, val home: FakeEngine, val phone: FakeEngine)

    private fun TestScope.rig(): Rig {
        val home = FakeEngine(kind = TranscriptionEngineKind.HomeServer)
        val phone = FakeEngine(kind = TranscriptionEngineKind.WhisperKit)
        val audio = FakeAudioCapturer()
        val captions = captionPipeline(
            audio = audio,
            engineFactory = { if (it.engine == TranscriptionEngineKind.HomeServer) home else phone },
            embedder = FakeEmbedder(),
            recovery = AutoRecoveryPolicy.disabled(),
        )
        return Rig(captions, audio, home, phone)
    }

    private fun homeSettings(): AppSettings {
        val settings = AppSettings.default
        settings.engine = TranscriptionEngineKind.HomeServer
        settings.homeServerAddress = "10.0.0.5"
        return settings
    }

    private fun speech(seconds: Double, level: Float = 0.2f): List<FloatArray> =
        List((seconds * 10).toInt()) { FloatArray(1_600) { i -> if (i % 2 == 0) level else -level } }

    private fun TestScope.line(text: String, id: UUID = UUID.randomUUID(), isFinal: Boolean = true) =
        TranscriptToken(utteranceID = id, text = text, isFinal = isFinal, timestamp = virtualNow())

    private suspend fun Rig.lose() {
        home.endStream(throwing = EngineUnavailability(EngineUnavailability.Kind.HomeServerUnreachable, "gone"))
        assertTrue(eventually { captions.isCoveringForCloud && captions.phase == PipelinePhase.Listening })
    }

    private suspend fun TestScope.listening(lastLine: String = "hello there"): Rig {
        val rig = rig()
        rig.captions.start(homeSettings())
        assertEquals(PipelinePhase.Listening, rig.captions.phase)
        rig.audio.push(FloatArray(1_600))
        rig.home.emit(line(lastLine))
        assertTrue(eventually { rig.captions.segments.size == 1 })
        return rig
    }

    private suspend fun Rig.said(seconds: Double) {
        speech(seconds).forEach(audio::push)
        val received = captions.stats.audioSecondsReceived
        assertTrue(eventually { captions.stats.audioSecondsReceived >= received + seconds - 0.01 })
    }

    private suspend fun TestScope.takenOverAfter(lastLine: String): Rig {
        val rig = listening(lastLine)
        rig.said(5.0)
        rig.lose()
        assertTrue(eventually { rig.phone.samplesSeen.size >= 80_000 })
        return rig
    }

    private fun Rig.lines() = captions.segments.map { it.text }

    @Test
    fun `the phone replay keeps a hidden reader out of captions and alerts while the next guest appears`() = runTest {
        val rig = rig()
        val reader = SpeakerProfile(name = "Dana", embedding = floatArrayOf(1f, 0f, 0f), hidden = true)
        val settings = homeSettings()
        settings.speakerProfiles = listOf(reader)
        settings.keywordAlerts = listOf(KeywordAlert(phrase = "Avi"))
        val shown = mutableListOf<String>()
        val alerts = mutableListOf<String>()
        rig.captions.onCaptionsChanged = { shown.addAll(rig.lines()) }
        rig.captions.onKeywordHits = { _, segment -> alerts.add(segment.text) }
        rig.captions.enroll(reader)
        rig.phone.reportsSpeechPositions = true
        rig.captions.start(settings)
        rig.home.emit(line("Avi is coming", isFinal = false))
        assertTrue(eventually { rig.captions.stats.tokensReceived == 1 })
        repeat(2) {
            rig.audio.push(FloatArray(24_000) { 0.5f })
            testScheduler.runCurrent()
        }
        assertEquals(2, rig.captions.stats.speechChunks)
        rig.lose()
        assertTrue(eventually { rig.phone.samplesSeen.size == 48_000 })
        val beforeReplay = rig.captions.stats.tokensReceived
        rig.phone.emit(line("Avi is coming tomorrow").copy(speechStartSample = 0, speechEndSample = 48_000))
        assertTrue(eventually { rig.captions.stats.tokensReceived > beforeReplay })
        delay(4_100)
        assertTrue(shown.isEmpty(), "Reader appeared during the handover: $shown")
        assertTrue(alerts.isEmpty())
        assertEquals(0, rig.captions.committedLineCount)

        val guest = "The train is here"
        rig.audio.push(FloatArray(24_000) { -0.5f })
        assertTrue(eventually { rig.phone.samplesSeen.size == 72_000 })
        rig.phone.emit(line(guest).copy(speechStartSample = 48_000, speechEndSample = 72_000))
        assertTrue(eventually { rig.lines() == listOf(guest) && rig.captions.segments.single().isSettled })
        assertTrue(shown.isNotEmpty() && shown.all { it == guest })
        assertTrue(alerts.isEmpty())
        assertEquals(1, rig.captions.committedLineCount)
    }

    @Test
    fun unhidingBeforeTheFirstReplayWordsKeepsOnlyTheGuest() = editBeforeReplayWords(delete = false)

    @Test
    fun deletingBeforeTheFirstReplayWordsKeepsOnlyTheGuest() = editBeforeReplayWords(delete = true)

    private fun editBeforeReplayWords(delete: Boolean) = runTest {
        val rig = rig()
        val reader = SpeakerProfile(name = "Reader", embedding = floatArrayOf(1f, 0f, 0f), hidden = true)
        val shown = mutableSetOf<String>()
        val alerts = mutableListOf<UUID>()
        rig.captions.onCaptionsChanged = { shown.addAll(rig.lines()) }
        rig.captions.onKeywordHits = { _, segment -> alerts.add(segment.id) }
        rig.phone.reportsSpeechPositions = true
        rig.phone.reportsDecoding = true
        val directory = Files.createTempDirectory("ozen-replay").toFile()
        try {
            val started = virtualNow()
            rig.captions.start(homeSettings().apply {
                speakerProfiles = listOf(reader)
                keywordAlerts = listOf(KeywordAlert(phrase = "Avi"))
            })
            for (level in listOf(0.5f, 0.5f, -0.5f)) {
                rig.audio.push(FloatArray(24_000) { level })
                testScheduler.runCurrent()
            }
            assertEquals(3, rig.captions.stats.speechChunks)
            assertEquals(72_000, rig.home.samplesSeen.size)
            rig.lose()
            assertTrue(eventually { rig.phone.samplesSeen.size == 72_000 })
            assertTrue(rig.phone.samplesSeen.contentEquals(rig.home.samplesSeen))
            rig.phone.reportDecoded(24_000)
            assertEquals(0, rig.captions.stats.tokensReceived)
            if (delete) rig.captions.forgetSpeakerName(reader.name)
            rig.captions.setSpeakerProfiles(if (delete) emptyList() else listOf(reader.copy(hidden = false)))

            rig.phone.emit(line("Avi reads aloud").copy(speechStartSample = 0, speechEndSample = 48_000))
            val guest = line("We saw Avi yesterday").copy(speechStartSample = 48_000, speechEndSample = 72_000)
            rig.phone.emit(guest)
            testScheduler.runCurrent()
            assertEquals(2, rig.captions.stats.tokensReceived)
            assertEquals(setOf(guest.text), shown)
            assertEquals(listOf(guest.text), rig.lines())
            assertEquals(1, rig.captions.committedLineCount)
            assertEquals(listOf(guest.utteranceID), alerts)
            assertEquals(alerts, rig.captions.keywordHits.map { it.segmentID })

            val record = TranscriptSessionRecord.make(
                from = rig.captions.segments, speakerName = { null }, id = UUID.randomUUID(),
                startedAt = started, endedAt = virtualNow(), engine = rig.phone.kind, modelVariant = null, inputName = null,
            )
            assertTrue(TranscriptHistoryStore(directory).save(record))
            val saved = checkNotNull(TranscriptHistoryStore(directory).load(record.id))
            assertEquals(listOf(guest.text), saved.segments.map { it.text })
        } finally {
            rig.captions.stop()
            directory.deleteRecursively()
        }
    }

    @Test
    fun disablingAfterReplayDeliveryKeepsTheTimedReaderPrivateAndTheNextGuestVisible() = runTest {
        disableAfterDelivery(fullWindow = false)
    }

    @Test
    fun liveMicrophoneAudioCannotEvictTheReaderFromAFullReplayAwaitingItsFinal() = runTest {
        disableAfterDelivery(fullWindow = true)
    }

    private suspend fun TestScope.disableAfterDelivery(fullWindow: Boolean) {
        val rig = rig()
        val reader = SpeakerProfile(name = "Reader", embedding = floatArrayOf(1f, 0f, 0f), hidden = true)
        val shown = mutableListOf<String>()
        val alerts = mutableListOf<String>()
        rig.captions.onCaptionsChanged = { shown.addAll(rig.lines()) }
        rig.captions.onKeywordHits = { _, segment -> alerts.add(segment.text) }
        rig.phone.reportsSpeechPositions = true
        rig.captions.start(homeSettings().apply {
            speakerProfiles = listOf(reader)
            keywordAlerts = listOf(KeywordAlert(phrase = "Tomorrow"))
        })
        try {
            val preview = line("Tomorrow", isFinal = false).copy(speechStartSample = 0, speechEndSample = 48_000)
            rig.home.emit(preview)
            testScheduler.runCurrent()
            repeat(2) {
                rig.audio.push(FloatArray(24_000) { 0.5f })
                testScheduler.runCurrent()
            }
            delay(4_000)
            testScheduler.runCurrent()
            assertEquals(setOf(preview.utteranceID), rig.captions.pendingLineIDs())
            rig.audio.push(FloatArray(24_000) { -0.5f })
            testScheduler.runCurrent()
            val replaySize = if (fullWindow) (CaptionPipeline.REPLAY_MAX_SECONDS * 16_000).toInt() else 72_000
            if (fullWindow) {
                repeat((replaySize - 72_000) / 1_600) { rig.audio.push(FloatArray(1_600)) }
                testScheduler.runCurrent()
                assertEquals(replaySize, rig.home.samplesSeen.size)
            }
            rig.lose()
            assertTrue(eventually { rig.phone.samplesSeen.size == replaySize })
            if (fullWindow) {
                rig.audio.push(FloatArray(1_600) { -0.5f })
                testScheduler.runCurrent()
                assertEquals(replaySize + 1_600, rig.phone.samplesSeen.size)
            }
            rig.captions.setSpeakerProfiles(listOf(reader.copy(hidden = false)))
            rig.phone.emit(line("Tomorrow at noon").copy(speechStartSample = 0, speechEndSample = 48_000))
            val guest = line("See you there").copy(speechStartSample = 48_000, speechEndSample = 72_000)
            rig.phone.emit(guest)
            testScheduler.runCurrent()
            assertEquals(listOf(guest.utteranceID), rig.captions.segments.map { it.id })
            assertTrue(shown.all { it == guest.text })
            assertTrue(alerts.isEmpty())
        } finally {
            rig.captions.stop()
        }
    }

    @Test
    fun disablingHidingBeforeHandoverKeepsTheReaderPrivateAndReplaysTheGuest() = runTest {
        disableDuringHandover(duringPreparation = false)
    }

    @Test
    fun disablingHidingWhileThePhoneLoadsKeepsTheReaderPrivateAndTheGuestAtTheSameOffset() = runTest {
        disableDuringHandover(duringPreparation = true)
    }

    @Test
    fun aGuestFinalOnTheSameIdDoesNotExposeTheReaderOnHandover() = runTest {
        disableDuringHandover(duringPreparation = false, guestFinal = true)
    }

    @Test
    fun aGuestFinalBeforeThePreviewDeadlineStillKeepsTheEarlierReaderPrivate() = runTest {
        disableDuringHandover(duringPreparation = false, guestFinal = true, waitForPreview = false)
    }

    @Test
    fun deletingOneOfTwoHiddenReadersBeforeHomeLossKeepsTheGuestAndHidesTheReader() = runTest {
        disableDuringHandover(duringPreparation = false, anotherReader = true, deleteReader = true)
    }

    @Test
    fun unhidingOneOfTwoReadersWhileThePhoneLoadsKeepsTheGuestAtTheSameOffset() = runTest {
        disableDuringHandover(duringPreparation = true, anotherReader = true)
    }

    private suspend fun TestScope.disableDuringHandover(
        duringPreparation: Boolean,
        guestFinal: Boolean = false,
        waitForPreview: Boolean = true,
        anotherReader: Boolean = false,
        deleteReader: Boolean = false,
    ) {
        val rig = rig()
        val reader = SpeakerProfile(name = "Reader", embedding = floatArrayOf(1f, 0f, 0f), hidden = true)
        val second = if (anotherReader) {
            SpeakerProfile(name = "Second", embedding = floatArrayOf(0f, 0f, 1f), hidden = true)
        } else null
        val settings = homeSettings().apply {
            speakerProfiles = listOfNotNull(reader, second)
            keywordAlerts = listOf(KeywordAlert(phrase = "Avi"))
        }
        val shown = mutableListOf<String>()
        val alerts = mutableListOf<String>()
        rig.captions.onCaptionsChanged = { shown.addAll(rig.lines()) }
        rig.captions.onKeywordHits = { _, segment -> alerts.add(segment.text) }
        rig.captions.enroll(reader)
        rig.phone.reportsSpeechPositions = true
        rig.captions.start(settings)
        try {
            val preview = line("Avi is coming", isFinal = false).copy(speechStartSample = 0, speechEndSample = 48_000)
            rig.home.emit(preview)
            testScheduler.runCurrent()
            repeat(2) {
                rig.audio.push(FloatArray(24_000) { 0.5f })
                testScheduler.runCurrent()
            }
            if (waitForPreview) delay(4_000)
            testScheduler.runCurrent()
            assertEquals(setOf(preview.utteranceID), rig.captions.pendingLineIDs())
            assertTrue(shown.isEmpty())
            rig.audio.push(FloatArray(24_000) { -0.5f })
            testScheduler.runCurrent()
            assertEquals(72_000, rig.home.samplesSeen.size)
            val reply = "Lunch is ready"
            if (guestFinal) {
                rig.home.emit(line(reply, preview.utteranceID).copy(speechStartSample = 48_000, speechEndSample = 72_000))
                testScheduler.runCurrent()
                assertEquals(listOf(reply), rig.lines())
            }
            val first = if (deleteReader) null else reader.copy(hidden = false)
            disableAndLose(rig, listOfNotNull(first, second), duringPreparation)

            rig.audio.push(FloatArray(1_600) { 0.125f })
            assertTrue(eventually { rig.phone.samplesSeen.any { it == 0.125f } })
            val replay = rig.phone.samplesSeen.takeWhile { it != 0.125f }
            val replyStart = replay.indexOfFirst { it == -0.5f }
            assertEquals(24_000, replay.count { it == -0.5f })
            // The replacement engine assigns fresh IDs to the words it actually heard.
            val readerStart = replay.indexOfFirst { it == 0.5f }
            if (readerStart >= 0) {
                rig.phone.emit(line("Avi is coming tomorrow").copy(speechStartSample = readerStart, speechEndSample = replyStart))
            }
            rig.phone.emit(line(reply).copy(speechStartSample = replyStart, speechEndSample = replay.size))
            testScheduler.runCurrent()
            assertEquals(listOf(reply), rig.lines())
            assertTrue(shown.all { it == reply })
            assertTrue(alerts.isEmpty())
            assertEquals(1, rig.captions.committedLineCount)
            assertTrue(readerStart < 0)
            if (duringPreparation) assertEquals(48_000, replyStart)
        } finally {
            rig.captions.stop()
        }
    }

    private suspend fun disableAndLose(rig: Rig, profiles: List<SpeakerProfile>, duringPreparation: Boolean) {
        val gate = if (duringPreparation) PrepareGate() else null
        if (gate != null) {
            rig.phone.prepareGate = gate
            rig.home.endStream(throwing = EngineUnavailability(EngineUnavailability.Kind.HomeServerUnreachable, "gone"))
            assertTrue(eventually { gate.entered })
        }
        rig.captions.setSpeakerProfiles(profiles)
        if (gate != null) {
            gate.open()
            assertTrue(eventually { rig.captions.isCoveringForCloud && rig.captions.phase == PipelinePhase.Listening })
        } else {
            rig.lose()
        }
    }

    @Test
    fun aLongerReaderFinalOnTheSameIdKeepsTheEntireReaderOutOfReplay() = runTest {
        replayAroundReader(earlierGuest = false, duringPreparation = false)
    }

    @Test
    fun disablingHidingKeepsUncaptionedGuestsOnBothSidesOfTheReader() = runTest {
        replayAroundReader(earlierGuest = true, duringPreparation = false)
    }

    @Test
    fun disablingHidingDuringPreparationKeepsBothGuestsAtTheirOriginalOffsets() = runTest {
        replayAroundReader(earlierGuest = true, duringPreparation = true)
    }

    private suspend fun TestScope.replayAroundReader(earlierGuest: Boolean, duringPreparation: Boolean) {
        val rig = rig()
        val reader = SpeakerProfile(name = "Reader", embedding = floatArrayOf(1f, 0f, 0f), hidden = true)
        rig.phone.reportsSpeechPositions = true
        rig.captions.start(homeSettings().apply { speakerProfiles = listOf(reader) })
        try {
            fun window(level: Float) {
                rig.audio.push(FloatArray(24_000) { level })
                testScheduler.runCurrent()
            }
            if (earlierGuest) window(-0.25f)
            val start = if (earlierGuest) 24_000 else 0
            val preview = line("Please come", isFinal = false).copy(
                speechStartSample = start, speechEndSample = start + 48_000,
            )
            rig.home.emit(preview)
            testScheduler.runCurrent()
            repeat(2) { window(0.5f) }
            delay(4_000)
            testScheduler.runCurrent()
            assertEquals(setOf(preview.utteranceID), rig.captions.pendingLineIDs())
            if (!earlierGuest) {
                window(0.5f)
                rig.home.emit(preview.copy(text = "Please come tomorrow", isFinal = true, speechEndSample = 72_000))
                testScheduler.runCurrent()
                assertTrue(rig.captions.pendingLineIDs().isEmpty())
            }
            assertTrue(rig.lines().isEmpty())
            window(-0.5f)
            assertEquals(96_000, rig.home.samplesSeen.size)
            disableAndLose(rig, listOf(reader.copy(hidden = false)), duringPreparation)
            rig.audio.push(FloatArray(1_600) { 0.125f })
            assertTrue(eventually { rig.phone.samplesSeen.any { it == 0.125f } })
            val replay = rig.phone.samplesSeen.takeWhile { it != 0.125f }
            assertEquals(0, replay.count { it == 0.5f }, "Reader audio reached the replacement engine")
            assertEquals(24_000, replay.count { it == -0.5f })
            val last = replay.indexOfFirst { it == -0.5f }
            if (earlierGuest) {
                assertEquals(24_000, replay.count { it == -0.25f })
                assertEquals(0, replay.indexOfFirst { it == -0.25f })
                if (duringPreparation) assertEquals(72_000, last)
                rig.phone.emit(line("Before").copy(speechStartSample = 0, speechEndSample = 24_000))
            }
            rig.phone.emit(line("After").copy(speechStartSample = last, speechEndSample = replay.size))
            testScheduler.runCurrent()
            assertEquals(if (earlierGuest) listOf("Before", "After") else listOf("After"), rig.lines())
        } finally {
            rig.captions.stop()
        }
    }

    @Test
    fun replayedGuestWordsDoNotDecideWhoSpokeTheNewWords() = runTest {
        for (readerNext in listOf(true, false)) {
            val rig = rig()
            val reader = SpeakerProfile(name = "Dana", embedding = floatArrayOf(1f, 0f, 0f), hidden = true)
            val settings = homeSettings()
            settings.speakerProfiles = listOf(reader)
            settings.keywordAlerts = listOf(KeywordAlert(phrase = "Avi"))
            val shown = mutableListOf<String>()
            val alerts = mutableListOf<String>()
            rig.captions.onCaptionsChanged = { shown.addAll(rig.lines()) }
            rig.captions.onKeywordHits = { _, segment -> alerts.add(segment.text) }
            rig.captions.enroll(reader)
            rig.phone.reportsSpeechPositions = true
            rig.captions.start(settings)
            try {
                val guest = "We can meet at noon tomorrow"
                val suffix = "Avi is arriving"
                rig.audio.push(FloatArray(24_000) { -0.5f })
                testScheduler.runCurrent()
                rig.home.emit(line(guest).copy(speechStartSample = 0, speechEndSample = 24_000))
                assertTrue(eventually { rig.lines() == listOf(guest) })
                repeat(2) {
                    rig.audio.push(FloatArray(24_000) { if (readerNext) 0.5f else -0.5f })
                    testScheduler.runCurrent()
                }
                assertEquals(3, rig.captions.stats.speechChunks)
                rig.lose()
                assertTrue(eventually { rig.phone.samplesSeen.size == 72_000 })
                val before = rig.captions.stats.tokensReceived
                rig.phone.emit(line("at noon tomorrow $suffix").copy(speechStartSample = 0, speechEndSample = 72_000))
                assertTrue(eventually { rig.captions.stats.tokensReceived > before })
                delay(4_100)
                val expected = if (readerNext) listOf(guest) else listOf(guest, suffix)
                assertEquals(expected, rig.lines())
                assertTrue(shown.all { it in expected }, "Unexpected caption during replay: $shown")
                assertEquals(if (readerNext) emptyList() else listOf(suffix), alerts)
            } finally {
                rig.captions.stop()
            }
        }
    }

    @Test
    fun aGuestCanRepeatTheWordsOfAReaderExcludedFromReplay() = runTest {
        repeatExcludedReader(cutOff = false)
    }

    @Test
    fun aGuestCanRepeatAnExcludedReaderWhenTheConnectionEndsAfterTheReply() = runTest {
        repeatExcludedReader(cutOff = true)
    }

    private suspend fun TestScope.repeatExcludedReader(cutOff: Boolean) {
        val rig = rig()
        val reader = SpeakerProfile(name = "Reader", embedding = floatArrayOf(1f, 0f, 0f), hidden = true)
        rig.captions.start(homeSettings().apply { speakerProfiles = listOf(reader) })
        try {
            val words = "Lunch is ready"
            val id = UUID.randomUUID()
            repeat(2) { index ->
                rig.audio.push(FloatArray(24_000) { 0.5f })
                testScheduler.runCurrent()
                if (cutOff && index == 0) {
                    rig.home.emit(line(words, id, isFinal = false).copy(speechStartSample = 0, speechEndSample = 24_000))
                    testScheduler.runCurrent()
                }
            }
            rig.home.emit(line(words, id, isFinal = !cutOff).copy(speechStartSample = 0, speechEndSample = 48_000))
            testScheduler.runCurrent()
            if (cutOff) {
                delay(4_000)
                testScheduler.runCurrent()
                assertEquals(setOf(id), rig.captions.pendingLineIDs())
            } else {
                assertTrue(rig.captions.pendingLineIDs().isEmpty())
            }
            assertTrue(rig.lines().isEmpty())
            rig.captions.setSpeakerProfiles(listOf(reader.copy(hidden = false)))
            rig.audio.push(FloatArray(24_000) { -0.5f })
            testScheduler.runCurrent()
            if (cutOff) {
                rig.home.emit(line(CaptionStabilizer.markingCutOff(words), id).copy(isCutOff = true))
                testScheduler.runCurrent()
                assertTrue(rig.lines().isEmpty())
            }
            rig.lose()
            assertTrue(eventually { rig.phone.samplesSeen.size >= 24_000 })
            testScheduler.runCurrent()
            assertTrue(rig.phone.samplesSeen.contentEquals(FloatArray(24_000) { -0.5f }))
            val guest = line(words).copy(speechStartSample = 0, speechEndSample = 24_000)
            rig.phone.emit(guest)
            testScheduler.runCurrent()
            assertEquals(listOf(guest.utteranceID), rig.captions.segments.map { it.id })
            assertEquals(listOf(words), rig.lines())
        } finally {
            rig.captions.stop()
        }
    }

    @Test
    fun clearBeforeHomeLossReplaysOnlyTheNewGuestReply() = runTest {
        replayAfterReader(clear = true)
    }

    @Test
    fun clearBeforeHomeLossAlsoProtectsTheReplyWithHidingOff() = runTest {
        replayAfterReader(clear = true, hiding = false)
    }

    @Test
    fun silenceAfterClearLeavesNothingForThePhoneToReplay() = runTest {
        replayAfterReader(clear = true, reply = false)
    }

    @Test
    fun homeLossWithoutClearKeepsTheReaderHiddenAndBothGuestLinesVisible() = runTest {
        replayAfterReader(clear = false)
    }

    private suspend fun TestScope.replayAfterReader(clear: Boolean, hiding: Boolean = true, reply: Boolean = true) {
        val rig = rig()
        val reader = SpeakerProfile(name = "Dana", embedding = floatArrayOf(1f, 0f, 0f), hidden = hiding)
        val settings = homeSettings().apply {
            speakerProfiles = listOf(reader)
            keywordAlerts = listOf(KeywordAlert(phrase = "Avi"))
        }
        rig.captions.enroll(reader)
        rig.phone.reportsSpeechPositions = true
        rig.captions.start(settings)
        try {
            val first = "We can meet at noon tomorrow"
            val reading = "Avi is arriving"
            val answer = "At noon tomorrow works for me"
            rig.audio.push(FloatArray(24_000) { -0.25f })
            testScheduler.runCurrent()
            rig.home.emit(line(first).copy(speechStartSample = 0, speechEndSample = 24_000))
            assertTrue(eventually { rig.lines() == listOf(first) })
            repeat(2) {
                rig.audio.push(FloatArray(24_000) { 0.5f })
                testScheduler.runCurrent()
            }
            rig.home.emit(line(reading, isFinal = false).copy(speechStartSample = 24_000, speechEndSample = 72_000))
            assertTrue(eventually { rig.captions.stats.tokensReceived == 2 })
            if (clear) rig.captions.clearTranscript()
            val kept = if (clear) emptyList() else listOf(first)
            assertEquals(kept, rig.lines())
            val shown = mutableListOf<String>()
            val alerts = mutableListOf<String>()
            rig.captions.onCaptionsChanged = { shown.addAll(rig.lines()) }
            rig.captions.onKeywordHits = { _, segment -> alerts.add(segment.text) }
            rig.audio.push(FloatArray(24_000) { if (reply) -0.5f else 0f })
            assertTrue(eventually { rig.home.samplesSeen.size == 96_000 })
            rig.lose()

            // Measure the actual replay up to the first live chunk before supplying any phone transcript.
            rig.audio.push(FloatArray(1_600) { 0.125f })
            assertTrue(eventually { rig.phone.samplesSeen.any { it == 0.125f } })
            val heard = rig.phone.samplesSeen
            val replayed = heard.indexOfFirst { it == 0.125f }
            val beforeReply = if (clear) 0 else 72_000
            val replySamples = if (reply) 24_000 else 0
            assertEquals(beforeReply + replySamples, replayed)
            assertEquals(replySamples, heard.take(replayed).count { it == -0.5f })
            if (!clear) rig.phone.emit(line(reading).copy(speechStartSample = 24_000, speechEndSample = 72_000))
            if (reply) rig.phone.emit(line(answer).copy(speechStartSample = beforeReply, speechEndSample = replayed))
            delay(4_100)
            val expected = if (reply) kept + answer else kept
            assertEquals(expected, rig.lines())
            assertTrue(shown.all { it in expected }, "Unexpected caption during handover: $shown")
            assertTrue(alerts.isEmpty())
        } finally {
            rig.captions.stop()
        }
    }

    @Test
    fun delayedFirstHomeResultDoesNotDiscardTheNextGuestBeforeReplay() = runTest {
        delayedFirstResult(readerFirst = true)
    }

    @Test
    fun aLateGuestPreviewAndFinalKeepTheFirstCaptionAndReplayTheReply() = runTest {
        delayedFirstResult(readerFirst = false)
    }

    private suspend fun TestScope.delayedFirstResult(readerFirst: Boolean) {
        val rig = rig()
        val reader = SpeakerProfile(name = "Dana", embedding = floatArrayOf(1f, 0f, 0f), hidden = true)
        val settings = homeSettings().apply { speakerProfiles = listOf(reader) }
        rig.captions.enroll(reader)
        rig.phone.reportsSpeechPositions = true
        rig.captions.start(settings)
        try {
            repeat(80) { tick ->
                val level = when (tick) {
                    in 0..29 -> if (readerFirst) 0.5f else -0.25f
                    in 40..54 -> -0.5f
                    else -> 0f
                }
                rig.audio.push(FloatArray(1_600) { level })
                delay(100)
            }
            assertEquals(128_000, rig.home.samplesSeen.size)
            val first = line("Avi is coming tomorrow").copy(speechStartSample = 0, speechEndSample = 52_800)
            if (!readerFirst) rig.home.emit(first.copy(text = "Avi is coming", isFinal = false))
            rig.home.emit(first)
            val expectedTokens = if (readerFirst) 1 else 2
            assertTrue(eventually { rig.captions.stats.tokensReceived == expectedTokens })
            val expected = if (readerFirst) emptyList() else listOf(first.text)
            assertTrue(eventually { rig.lines() == expected })
            rig.lose()

            // The first live chunk marks the end of replay. Check the reply before supplying any phone transcript.
            rig.audio.push(FloatArray(1_600) { 0.125f })
            assertTrue(eventually { rig.phone.samplesSeen.any { it == 0.125f } })
            val heard = rig.phone.samplesSeen
            val live = heard.indexOfFirst { it == 0.125f }
            assertEquals(24_000, heard.take(live).count { it == -0.5f })
            assertEquals(expected, rig.lines())
        } finally {
            rig.captions.stop()
        }
    }

    @Test
    fun `speech said after the home computer's last line, before the phone took over, is captioned by the phone first`() = runTest {
        val rig = listening()
        rig.said(10.0)
        rig.lose()
        rig.audio.push(FloatArray(1_600) { 0.5f })
        assertTrue(eventually { rig.phone.samplesSeen.any { it == 0.5f } })

        val heard = rig.phone.samplesSeen
        val live = heard.indexOfFirst { it == 0.5f }
        assertEquals(160_000, heard.take(live).count { abs(it) == 0.2f })
        assertTrue(heard.drop(live).all { it == 0.5f })
    }

    @Test
    fun `a stretch with no speech in it is not replayed`() = runTest {
        val rig = listening()
        repeat(100) { rig.audio.push(FloatArray(1_600)) }
        assertTrue(eventually { rig.captions.stats.audioSecondsReceived >= 10.05 })
        rig.lose()
        rig.audio.push(FloatArray(1_600) { 0.5f })
        assertTrue(eventually { rig.phone.samplesSeen.size >= 1_600 })
        delay(100)

        assertEquals(1_600, rig.phone.samplesSeen.size)
    }

    @Test
    fun `no more than about twenty seconds are replayed`() = runTest {
        val rig = listening()
        rig.said(40.0)
        rig.lose()
        rig.audio.push(FloatArray(1_600) { 0.5f })
        assertTrue(eventually { rig.phone.samplesSeen.size >= 1_600 + 320_000 })
        delay(100)

        assertEquals(320_000 + 1_600, rig.phone.samplesSeen.size)
    }

    @Test
    fun `a replayed line that repeats the home computer's last line is dropped`() = runTest {
        val rig = takenOverAfter("see you at noon tomorrow")
        rig.phone.emit(line("at noon tomorrow"))
        rig.phone.emit(line("bring the keys"))
        assertTrue(eventually { rig.captions.segments.size == 2 })

        assertEquals(listOf("see you at noon tomorrow", "bring the keys"), rig.lines())
    }

    @Test
    fun `after a replay with no words a live line that starts like the last line keeps its opening words`() = runTest {
        val rig = takenOverAfter("see you at noon tomorrow")
        val heard = rig.phone.samplesSeen.size
        rig.said(10.0)
        assertTrue(eventually { rig.phone.samplesSeen.size >= heard + 160_000 })
        rig.phone.emit(line("at noon tomorrow we leave"))
        assertTrue(eventually { rig.captions.segments.size == 2 })

        assertEquals(listOf("see you at noon tomorrow", "at noon tomorrow we leave"), rig.lines())
    }

    @Test
    fun `a replayed partial that grows past the overlap keeps the new words`() = runTest {
        val rig = takenOverAfter("see you at noon tomorrow")
        val id = UUID.randomUUID()
        rig.phone.emit(line("tomorrow", id, isFinal = false))
        rig.phone.emit(line("tomorrow bring the keys", id, isFinal = false))
        rig.phone.emit(line("tomorrow bring the keys", id))
        assertTrue(eventually { rig.captions.segments.size == 2 && rig.captions.segments.last().isCommitted })

        assertEquals(listOf("see you at noon tomorrow", "bring the keys"), rig.lines())
    }

    @Test
    fun `one phone line of the overlap plus new speech shows the overlap once`() = runTest {
        val rig = takenOverAfter("see you at noon tomorrow")
        rig.phone.emit(line("at noon tomorrow bring the keys"))
        assertTrue(eventually { rig.captions.segments.size == 2 })

        assertEquals(listOf("see you at noon tomorrow", "bring the keys"), rig.lines())
    }

    @Test
    fun `a new line equal to the last word of the previous line is not lost`() = runTest {
        val rig = takenOverAfter("see you at noon tomorrow")
        rig.phone.emit(line("tomorrow"))
        assertTrue(eventually { rig.captions.segments.size == 2 })

        assertEquals(listOf("see you at noon tomorrow", "tomorrow"), rig.lines())
    }

    @Test
    fun `a new line equal to the first words of the previous line is not lost`() = runTest {
        val rig = takenOverAfter("see you at noon tomorrow")
        rig.phone.emit(line("see you"))
        assertTrue(eventually { rig.captions.segments.size == 2 })

        assertEquals(listOf("see you at noon tomorrow", "see you"), rig.lines())
    }

    @Test
    fun `a new line that starts with the last word of the previous line keeps that word`() = runTest {
        val rig = takenOverAfter("see you at noon tomorrow")
        rig.phone.emit(line("tomorrow we go"))
        assertTrue(eventually { rig.captions.segments.size == 2 })

        assertEquals(listOf("see you at noon tomorrow", "tomorrow we go"), rig.lines())
    }

    @Test
    fun `a final that comes long after its speech does not move the replay start forward`() = runTest {
        val rig = rig()
        rig.captions.start(homeSettings())
        rig.audio.push(FloatArray(1_600) { i -> if (i % 2 == 0) 0.2f else -0.2f })
        assertTrue(eventually { rig.captions.stats.audioSecondsReceived >= 0.05 })
        val id = UUID.randomUUID()
        rig.home.emit(line("hello", id, isFinal = false))
        assertTrue(eventually { rig.captions.stats.tokensReceived >= 1 })
        rig.said(8.0)
        rig.home.emit(line("hello there", id))
        assertTrue(eventually { rig.captions.segments.size == 1 && rig.captions.segments[0].isCommitted })
        rig.lose()
        rig.audio.push(FloatArray(1_600) { 0.5f })
        assertTrue(eventually { rig.phone.samplesSeen.any { it == 0.5f } })

        val heard = rig.phone.samplesSeen
        val live = heard.indexOfFirst { it == 0.5f }
        assertEquals(129_600, heard.take(live).count { abs(it) == 0.2f })
    }

    @Test
    fun clearDuringPhonePreparationDropsThePendingReplayAndKeepsLiveAudio() = runTest {
        duringPhonePreparation(clear = true)
    }

    @Test
    fun phonePreparationWithoutClearKeepsReplayAndAllMicrophoneAudio() = runTest {
        duringPhonePreparation(clear = false)
    }

    @Test
    fun clearDuringConnectionSetupDropsSelectedReplayAndKeepsLiveAudio() = runTest {
        duringPhonePreparation(clear = true, atConnectionReport = true)
    }

    private suspend fun TestScope.duringPhonePreparation(clear: Boolean, atConnectionReport: Boolean = false) {
        val rig = listening()
        try {
            rig.audio.push(FloatArray(24_000) { 0.25f })
            assertTrue(eventually { rig.home.samplesSeen.size == 25_600 })
            val gate = PrepareGate()
            if (atConnectionReport) rig.phone.connectionReportGate = gate else rig.phone.prepareGate = gate
            rig.home.endStream(throwing = EngineUnavailability(EngineUnavailability.Kind.HomeServerUnreachable, "gone"))
            assertTrue(eventually { gate.entered })

            // The microphone already records while the phone sets up its stream.
            val before = FloatArray(1_600) { 0.5f }
            rig.audio.push(before)
            assertTrue(eventually { rig.captions.recentAudioSamples.lastOrNull() == 0.5f })
            if (clear) rig.captions.clearTranscript()
            val after = FloatArray(24_000) { -0.5f }
            rig.audio.push(after)
            assertTrue(eventually { rig.captions.recentAudioSamples.lastOrNull() == -0.5f })
            assertTrue(rig.phone.samplesSeen.isEmpty())
            gate.open()

            assertTrue(eventually { rig.captions.isCoveringForCloud && rig.captions.phase == PipelinePhase.Listening })
            val live = FloatArray(1_600) { 0.75f }
            rig.audio.push(live)
            assertTrue(eventually { rig.phone.samplesSeen.lastOrNull() == 0.75f })
            val expected = (if (clear) floatArrayOf() else rig.home.samplesSeen + before) + after + live
            val heard = rig.phone.samplesSeen
            assertEquals(expected.size, heard.size)
            assertTrue(heard.contentEquals(expected))
            if (clear) assertTrue(rig.lines().isEmpty())
        } finally {
            rig.captions.stop()
        }
    }

    @Test
    fun `stopping while the phone is taking over replays nothing`() = runTest {
        val rig = listening()
        rig.said(10.0)
        val gate = PrepareGate()
        rig.phone.prepareGate = gate
        rig.home.endStream(throwing = EngineUnavailability(EngineUnavailability.Kind.HomeServerUnreachable, "gone"))
        assertTrue(eventually { rig.phone.heldPrepares == 1 })
        rig.captions.stop()
        gate.open()
        delay(200)

        assertTrue(rig.phone.samplesSeen.isEmpty())
        assertEquals(PipelinePhase.Idle, rig.captions.phase)
    }

    @Test
    fun `a final that finishes a line whose split waits for words does not bring the replayed words back`() = runTest {
        val rig = takenOverAfter("good morning")
        val id = UUID.randomUUID()
        suspend fun window(sign: Float) {
            rig.audio.push(FloatArray(24_000) { i -> if (i % 2 == 0) sign * 0.2f else -sign * 0.2f })
            delay(200)
        }

        rig.phone.emit(line("good morning how are", id, isFinal = false))
        assertTrue(eventually { rig.captions.segments.size == 2 })
        window(1f)
        window(-1f)
        window(-1f)
        rig.phone.emit(line("good morning how are fine thanks", id))
        assertTrue(eventually { rig.captions.segments.size == 3 })

        assertEquals(listOf("good morning", "how are", "fine thanks"), rig.lines())
    }
}
