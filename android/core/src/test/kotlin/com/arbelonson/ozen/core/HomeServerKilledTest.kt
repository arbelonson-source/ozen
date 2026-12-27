package com.arbelonson.ozen.core

import java.net.URI
import java.util.UUID
import kotlin.math.abs
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest

/** The real engine against a home computer that can be killed and started again. */
private class KillableComputer : HomeServerConnecting {
    var isUp = true
    var live: ScriptedSocket? = null
        private set

    override suspend fun open(url: URI): HomeServerSocket =
        if (isUp) ScriptedSocket(SCRIPTED_READY).also { live = it } else throw ScriptedClosed()

    fun kill() {
        isUp = false
        live!!.drop()
    }

    fun says(utterance: Int, words: String, final: Boolean) = live!!.deliver(scriptedText(utterance, words, final))
}

class HomeServerKilledTest {
    private val computer = KillableComputer()
    private val phone = FakeEngine(kind = TranscriptionEngineKind.WhisperKit)
    private val audio = FakeAudioCapturer()

    private fun TestScope.captions(): CaptionPipeline = captionPipeline(
        audio = audio,
        engineFactory = { settings ->
            if (settings.engine == TranscriptionEngineKind.HomeServer) {
                HomeServerEngine(settings.homeServerAddress, { "code" }, computer, timeSource = testScheduler.timeSource)
            } else {
                phone
            }
        },
        embedder = FakeEmbedder(),
        recovery = AutoRecoveryPolicy.disabled(),
    )

    private suspend fun CaptionPipeline.startAtHome() {
        val settings = AppSettings.default
        settings.engine = TranscriptionEngineKind.HomeServer
        settings.homeServerAddress = "10.0.0.5"
        homeServerRecheckSeconds = 0.05
        homeServerSwitchBackQuietSeconds = 0.0
        start(settings)
    }

    private suspend fun CaptionPipeline.hears(seconds: Double, level: Float) {
        val before = stats.audioSecondsReceived
        repeat((seconds * 10).toInt()) { audio.push(FloatArray(1_600) { i -> if (i % 2 == 0) level else -level }) }
        assertTrue(eventually { stats.audioSecondsReceived >= before + seconds - 0.01 })
    }

    private suspend fun CaptionPipeline.shows(vararg lines: String) {
        assertTrue(eventually { segments.map { it.text } == lines.toList() }, "${segments.map { it.text }}")
    }

    private suspend fun CaptionPipeline.killAndWaitForThePhone() {
        computer.kill()
        assertTrue(eventually { activeEngineKind == TranscriptionEngineKind.WhisperKit && phase == PipelinePhase.Listening })
        audio.push(FloatArray(1_600) { 0.7f })
        assertTrue(eventually { phone.samplesSeen.any { it == 0.7f } })
    }

    private fun TestScope.phoneSays(words: String) =
        phone.emit(TranscriptToken(utteranceID = UUID.randomUUID(), text = words, isFinal = true, timestamp = virtualNow()))

    @Test
    fun `killed mid-sentence and started again - every sentence shows once`() = runTest {
        val captions = captions()
        captions.startAtHome()
        captions.hears(3.0, 0.3f)
        computer.says(0, "one two", true)
        captions.shows("one two")
        captions.hears(1.0, 0f)
        captions.hears(0.5, 0.2f)
        computer.says(1, "three", false)
        captions.shows("one two", "three")
        captions.hears(2.0, 0.2f)
        computer.says(1, "three four", true)
        captions.shows("one two", "three four")
        captions.hears(1.0, 0f)
        captions.hears(1.0, 0.1f)
        computer.says(2, "five six", false)
        captions.shows("one two", "three four", "five six")

        captions.killAndWaitForThePhone()
        assertTrue(phone.samplesSeen.none { abs(it) == 0.3f }, "the sentence before the last finished one is heard again")
        phoneSays("three four")
        phoneSays("five six seven")
        captions.shows("one two", "three four", "five six seven")

        computer.isUp = true
        assertTrue(eventually { captions.activeEngineKind == TranscriptionEngineKind.HomeServer && captions.phase == PipelinePhase.Listening })
        computer.says(0, "eight", true)
        captions.shows("one two", "three four", "five six seven", "eight")
        captions.stop()
    }

    @Test
    fun `an unfinished sentence longer than the replay keeps its words, and the replay's overlap is trimmed`() = runTest {
        val captions = captions()
        captions.startAtHome()
        captions.hears(3.0, 0.2f)
        computer.says(0, "one two three", false)
        captions.shows("one two three")
        captions.hears(30.0, 0.2f)

        captions.killAndWaitForThePhone()
        phoneSays("two three four")
        captions.shows("one two three" + CaptionStabilizer.CUT_OFF_MARK, "four")
        captions.stop()
    }

    @Test
    fun `a cut-off sentence split between two speakers is rewritten as a whole`() = runTest {
        val captions = captions()
        captions.startAtHome()
        audio.push(FloatArray(1_600) { 0.5f })
        assertTrue(eventually { captions.stats.audioSecondsReceived >= 0.09 })
        computer.says(0, "are you coming tonight", false)
        captions.shows("are you coming tonight")
        audio.push(FloatArray(24_000) { 0.5f })
        assertTrue(eventually { captions.segments.firstOrNull()?.speakerClusterID != null })

        val fullPreview = "are you coming tonight yes I will be there at eight"
        computer.says(0, fullPreview, false)
        captions.shows(fullPreview)
        audio.push(FloatArray(24_000) { -0.5f })
        audio.push(FloatArray(24_000) { -0.5f })
        captions.shows("are you coming tonight", "yes I will be there at eight")

        captions.killAndWaitForThePhone()
        phoneSays("are you coming tonight yes I will be there at eight")
        captions.shows("are you coming tonight yes I will be there at eight")
        captions.stop()
    }

    @Test
    fun `a first preview that comes after a short pause inside the sentence does not start the replay there`() = runTest {
        val captions = captions()
        captions.startAtHome()
        captions.hears(3.0, 0.3f)
        captions.hears(0.5, 0f)
        captions.hears(0.5, 0.2f)
        computer.says(0, "alpha beta gamma", true)
        captions.shows("alpha beta gamma")
        captions.hears(1.0, 0f)
        captions.hears(2.0, 0.1f)

        captions.killAndWaitForThePhone()
        assertTrue(phone.samplesSeen.any { abs(it) == 0.3f }, "the start of the last finished sentence is not replayed")
        captions.stop()
    }

    @Test
    fun `a sentence first previewed long after it began keeps its words when the replay cannot show where it began`() = runTest {
        val captions = captions()
        captions.startAtHome()
        captions.hears(33.0, 0.2f)
        computer.says(0, "one two three", false)
        captions.shows("one two three")
        captions.hears(5.0, 0.2f)

        captions.killAndWaitForThePhone()
        phoneSays("two three four")
        captions.shows("one two three" + CaptionStabilizer.CUT_OFF_MARK, "four")
        captions.stop()
    }

    @Test
    fun `a cut-off sentence the phone's model writes late is replaced, not shown twice`() = runTest {
        phone.reportsSpeechPositions = true
        val captions = captions()
        captions.startAtHome()
        captions.hears(3.0, 0.3f)
        computer.says(0, "one two", true)
        captions.shows("one two")
        captions.hears(1.0, 0f)
        captions.hears(0.5, 0.2f)
        computer.says(1, "three", false)
        captions.shows("one two", "three")
        captions.hears(1.0, 0.2f)

        captions.killAndWaitForThePhone()
        captions.hears(12.0, 0.2f)
        phone.emit(
            TranscriptToken(
                utteranceID = UUID.randomUUID(), text = "three four", isFinal = true, timestamp = virtualNow(),
                speechStartSample = 0, speechEndSample = phone.samplesSeen.size,
            ),
        )
        captions.shows("one two", "three four")
        captions.stop()
    }
}
