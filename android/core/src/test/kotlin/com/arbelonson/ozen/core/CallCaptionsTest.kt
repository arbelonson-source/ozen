package com.arbelonson.ozen.core

import java.util.UUID
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.sin
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertIs
import kotlin.test.assertNotEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.take
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.flow.transform
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest

/** Hears a smoke alarm the way the phone does, by its beat. */
private class BeatDetector : SoundEventDetecting {
    val samplesSeen = mutableListOf<Float>()

    override fun observations(audio: Flow<FloatArray>): Flow<SoundObservation> {
        val beat = SmokeAlarmPattern()
        return audio.transform { chunk ->
            chunk.forEach(samplesSeen::add)
            if (beat.add(chunk)) emit(SoundObservation("smoke_detector", 0.9, 1_000.0))
        }
    }
}

/** [Reading] is how a real phone's recorder fails: it says so only once it is read. */
enum class BrokenMicrophone { Start, Reading, Session, SessionBeforeAnyInputWasFound }

/** The captions, the microphone and a call line, put together as the app does, with no screen. */
private class World(
    private val test: TestScope,
    private val engines: Map<TranscriptionEngineKind, FakeEngine> = mapOf(TranscriptionEngineKind.WhisperKit to FakeEngine()),
    audioWatchdog: AudioStallWatchdog = AudioStallWatchdog.disabled,
    val line: FakeCallLine = FakeCallLine(),
    recognizer: TranscriptionEngine? = null,
    cover: TranscriptionEngine? = null,
    // Given when the recognizer is asked for once more.
    another: TranscriptionEngine? = null,
    recovery: AutoRecoveryPolicy = AutoRecoveryPolicy.disabled(),
) {
    private var askedBefore = false
    val microphone = FakeAudioCapturer().apply { requiresPreparedSession = true }
    val audio = CallAudioSwitch(microphone)
    val engine = engines.getValue(TranscriptionEngineKind.WhisperKit)
    val detector = BeatDetector()
    val pipeline = test.captionPipeline(
        audio = audio,
        engineFactory = {
            if (another != null && it.engine == another.kind && askedBefore) return@captionPipeline another
            if (it.engine == another?.kind) askedBefore = true
            (if (it.engine == recognizer?.kind) recognizer else cover ?: recognizer) ?: engines[it.engine] ?: FakeEngine(it.engine)
        },
        soundDetector = detector,
        recovery = recovery,
        audioWatchdog = audioWatchdog,
    )
    val settings = AppSettings.default.apply {
        calls = CallSettings(takesCalls = true)
        if (recognizer != null) engine = recognizer.kind
    }
    val conversations = mutableListOf<String>()

    /** Whose words over their lines were asked for. */
    val asked = mutableListOf<String>()
    val calls = CallCaptions(test.backgroundScope, line, audio, pipeline, { settings }, ::words) { call ->
        val lines = pipeline.segments.filter { it.isCommitted }.joinToString("/") { it.text }
        conversations += "${call?.name ?: "-"} after $lines"
        onNextConversation?.invoke()
    }
    var onNextConversation: (() -> Unit)? = null

    /** The caller says it, word by word and without a silence after it. */
    fun callerSays(words: String) {
        Words.sound(words).forEach { line.sound!!.hear(it) }
        test.runCurrent()
    }

    /** Long enough to end a line. */
    fun callerIsSilent() = repeat(8) { caller(0f) }

    fun callerCoughs() = caller(0.5f)

    /** The lines, each with whose it is. */
    val written: List<String> get() = pipeline.segments.map { "${pipeline.displayName(it).take(4)}: ${it.text}${if (it.isCommitted) "" else " (open)"}" }

    private fun words(call: IncomingCall): String {
        asked += call.name
        return "${call.name} (in the call)"
    }

    val hears: List<Float> get() = engine.samplesSeen.toList()

    fun call(name: String = "Dana", source: CallSource = CallSource.Link) {
        line.ring(name, source = source)
        line.answer()
        assertTrue(line.phase.value.isConnected)
    }

    fun breakMicrophone(how: BrokenMicrophone) {
        when (how) {
            BrokenMicrophone.Start -> microphone.startError = TestError()
            BrokenMicrophone.Reading -> microphone.captureFlow = { flow { throw TestError() } }
            BrokenMicrophone.Session -> microphone.prepareError = TestError()
            BrokenMicrophone.SessionBeforeAnyInputWasFound -> {
                microphone.prepareError = TestError()
                microphone.availableInputs = emptyList()
            }
        }
    }

    fun repairMicrophone() {
        microphone.startError = null
        microphone.captureFlow = null
        microphone.prepareError = null
        microphone.availableInputs = FakeAudioCapturer().availableInputs
    }

    fun pass(seconds: Double) {
        test.advanceTimeBy((seconds * 1_000).toLong())
        test.runCurrent()
    }

    fun room(value: Float) {
        microphone.push(FloatArray(1_600) { value })
        test.runCurrent()
    }

    fun caller(value: Float) {
        line.sound!!.hear(FloatArray(1_600) { value })
        test.runCurrent()
    }

    fun say(id: UUID, text: String, final: Boolean = true, by: FakeEngine = engine) {
        by.emit(TranscriptToken(utteranceID = id, text = text, isFinal = final, timestamp = test.virtualNow()))
        test.runCurrent()
    }

    suspend fun soon(what: String, holds: () -> Boolean) {
        val came = eventually(holds)
        assertTrue(came, "never came: $what, but $written while ${pipeline.phase}")
    }
}

@OptIn(ExperimentalCoroutinesApi::class)
class CallCaptionsTest {
    private val alarm: List<FloatArray> = run {
        val beep = FloatArray(8_000) { (0.3 * sin(2 * PI * 3_100 * it / 16_000)).toFloat() }
        val gap = FloatArray(8_000)
        val cycle = beep + gap + beep + gap + beep + FloatArray(24_000)
        (cycle + cycle + cycle + cycle).toList().chunked(1_600).map { it.toFloatArray() }
    }

    private fun quiet() = FloatArray(1_600) { 0.001f }

    private suspend fun listening(world: World, streams: Int) =
        world.soon("captions, stream $streams") { world.engine.streamsStarted == streams && world.pipeline.phase == PipelinePhase.Listening }

    // region Who hears what

    @Test
    fun `an alarm in the room alerts during a call and one in the caller's sound does not`() = runTest {
        val world = World(this)
        world.pipeline.start(world.settings)
        world.call()
        listening(world, 2)
        for (theirs in alarm) {
            world.line.sound!!.hear(theirs)
            world.microphone.push(quiet())
            runCurrent()
        }
        world.soon("the caller's alarm in the captions") { world.hears.count { abs(it) > 0.2f } > 10_000 }
        world.soon("the quiet room at the detector") { world.detector.samplesSeen.size >= alarm.size * 1_600 }
        assertTrue(world.pipeline.soundAlerts.isEmpty())
        assertTrue(world.detector.samplesSeen.all { abs(it) < 0.01f })
        for (chunk in alarm) {
            world.microphone.push(chunk)
            runCurrent()
        }
        world.soon("the room's alarm") { world.pipeline.soundAlerts.isNotEmpty() }
    }

    @Test
    fun `captions and voices take the call and the room goes to the caller`() = runTest {
        val world = World(this)
        world.pipeline.start(world.settings)
        world.room(0.125f)
        world.soon("the room before the call") { 0.125f in world.hears }
        world.call()
        listening(world, 2)
        val voices = world.pipeline.stats.audioChunksReceived
        world.caller(0.5f)
        world.room(0.75f)
        world.soon("the caller in the captions") { 0.5f in world.hears }
        world.soon("the caller's voice") { world.pipeline.stats.audioChunksReceived > voices }
        world.soon("the room at the caller's") { 0.75f in world.line.toCaller }
        assertFalse(0.75f in world.hears)
        assertFalse(0.125f in world.line.toCaller || 0.5f in world.line.toCaller)
        assertTrue(world.calls.microphoneIsOn.value)
        world.line.setMuted(true)
        runCurrent()
        assertFalse(world.calls.microphoneIsOn.value)
    }

    @Test
    fun `neither a silent caller nor a dead microphone stops the captions`() = runTest {
        val world = World(this, audioWatchdog = AudioStallWatchdog())
        world.call()
        listening(world, 1)
        world.caller(0.5f)
        repeat(1_200) {
            world.microphone.push(quiet())
            world.pass(0.1)
        }
        assertEquals(PipelinePhase.Listening, world.pipeline.phase)
        assertTrue(world.hears.takeLast(16_000).all { it == 0f })
        repeat(600) {
            world.line.sound?.hear(FloatArray(1_600) { 0.5f })
            world.pass(0.1)
        }
        assertEquals(PipelinePhase.Listening, world.pipeline.phase)
        assertEquals(1, world.engine.streamsStarted)
        assertTrue(world.calls.roomIsSilent.value)
    }

    @Test
    fun `what another app plays is never sent to the caller`() = runTest {
        val microphone = FakeAudioCapturer()
        val audio = CallAudioSwitch(microphone)
        val sent = mutableListOf<Float>()
        val sound = CallSound { chunk -> chunk.forEach(sent::add) }
        sound.sendsRoom = true
        audio.enter(sound, backgroundScope)
        runCurrent()
        microphone.push(floatArrayOf(0.5f))
        runCurrent()
        microphone.microphoneOnly = false
        microphone.capturingPlayback = true
        microphone.push(floatArrayOf(0.25f))
        runCurrent()
        assertEquals(listOf(0.5f), sent)
    }

    @Test
    fun `during a call the room is heard and not the other app whose sound was captioned`() = runTest {
        val world = World(this)
        world.microphone.capturingPlayback = true
        world.pipeline.start(world.settings)
        world.room(0.125f)
        world.soon("the other app in the captions") { 0.125f in world.hears }
        world.call()
        listening(world, 2)
        assertTrue(world.microphone.microphoneOnly)
        for (chunk in alarm) {
            world.microphone.push(chunk)
            runCurrent()
        }
        world.soon("the room's alarm") { world.pipeline.soundAlerts.isNotEmpty() }
        assertTrue(world.line.toCaller.any { abs(it) > 0.2f })
        world.line.end(CallEndReason.CallerLeft)
        listening(world, 3)
        assertFalse(world.microphone.microphoneOnly)
        assertTrue(world.audio.capturingPlayback)
        world.room(0.625f)
        world.soon("the other app again") { 0.625f in world.hears }
    }

    // endregion

    // region Who may hear the room

    @Test
    fun `what was said while muted never goes out afterwards`() = runTest {
        val world = World(this)
        world.call()
        listening(world, 1)
        world.line.setMuted(true)
        world.microphone.push(FloatArray(1_600) { 0.75f })
        world.line.setMuted(false)
        world.microphone.push(FloatArray(1_600) { 0.625f })
        runCurrent()
        world.soon("the room after the mute") { 0.625f in world.line.toCaller }
        assertFalse(0.75f in world.line.toCaller)
    }

    @Test
    fun `only what was recorded wholly while open goes out`() {
        var time = 0L
        val sent = mutableListOf<Float>()
        val sound = CallSound({ time }) { chunk -> chunk.forEach(sent::add) }
        fun record(value: Float, began: Long?) = sound.sendRoom(floatArrayOf(value), began)
        time = 1_000
        record(0.1f, 1_500)
        sound.sendsRoom = true
        record(0.2f, 950)
        record(0.3f, null)
        record(0.4f, 1_100)
        time = 2_000
        sound.sendsRoom = true
        record(0.5f, 1_900)
        sound.sendsRoom = false
        record(0.6f, 1_950)
        time = 3_000
        sound.sendsRoom = true
        record(0.7f, 2_500)
        record(0.8f, 3_100)
        assertEquals(listOf(0.4f, 0.5f, 0.8f), sent)
    }

    @Test
    fun `choosing sounds only ends the call and stays chosen`() = runTest {
        val world = World(this)
        world.pipeline.start(world.settings)
        world.call()
        listening(world, 2)
        world.pipeline.listenForSoundsOnly(world.settings)
        assertIs<CallPhase.Ended>(world.line.phase.value)
        world.room(0.75f)
        world.soon("the room at the detector") { 0.75f in world.detector.samplesSeen }
        world.soon("the conversation is closed") { world.conversations.size == 2 }
        world.pass(10.0)
        assertTrue(world.pipeline.soundsOnlyChosen && world.pipeline.isListeningForSoundsOnly)
        assertFalse(0.75f in world.line.toCaller)
    }

    private fun World.opened() = microphone.calls.count { it == "startCapture" }

    @Test
    fun `a microphone of nothing but zeros is said and opened again while captions go on`() = runTest {
        val world = World(this)
        world.call()
        listening(world, 1)
        world.room(0.25f)
        val opened = world.opened()
        repeat(79) { world.room(0f) }
        assertFalse(world.calls.roomIsSilent.value)
        assertTrue(world.calls.microphoneIsOn.value)
        world.room(0f)
        world.room(0f)
        assertTrue(world.calls.roomIsSilent.value)
        assertFalse(world.calls.microphoneIsOn.value)
        assertTrue(world.line.phase.value.isConnected)
        assertEquals(opened + 1, world.opened())
        assertEquals(1, world.pipeline.stats.audioStalls)
        world.caller(0.5f)
        world.soon("the caller in the captions") { 0.5f in world.hears }
        assertEquals(1, world.engine.streamsStarted)
        assertEquals(PipelinePhase.Listening, world.pipeline.phase)
        world.room(0.75f)
        assertFalse(world.calls.roomIsSilent.value)
        assertTrue(world.calls.microphoneIsOn.value)
        world.soon("the room again, everywhere") { 0.75f in world.detector.samplesSeen && 0.75f in world.line.toCaller }
    }

    @Test
    fun `a microphone that stays silent is opened again less and less often`() = runTest {
        val world = World(this)
        world.call()
        listening(world, 1)
        val opened = world.opened()
        val tries = (1..40).map {
            repeat(80) { world.room(0f) }
            world.opened() - opened
        }
        assertEquals(listOf(1, 2, 2, 3, 3, 3, 3, 4), tries.take(8))
        assertEquals(listOf(5, 6, 7, 8), listOf(tries[15], tries[23], tries[31], tries[39]))
        assertEquals(1, world.pipeline.stats.audioStalls)
        assertEquals(PipelinePhase.Listening, world.pipeline.phase)
    }

    @Test
    fun `a microphone that delivers nothing at all is said after three seconds and started over`() = runTest {
        val world = World(this)
        world.call()
        listening(world, 1)
        world.room(0.25f)
        world.soon("the room at the caller's") { 0.25f in world.line.toCaller }
        val opened = world.opened()
        world.microphone.startError = TestError()
        world.pass(2.0)
        assertFalse(world.calls.roomIsSilent.value)
        assertFalse(world.calls.microphoneIsOn.value)
        world.pass(2.0)
        assertTrue(world.calls.roomIsSilent.value)
        assertFalse(world.calls.microphoneIsOn.value)
        assertEquals(opened + 1, world.opened())
        assertEquals(1, world.pipeline.stats.audioStalls)
        world.caller(0.5f)
        world.soon("the caller in the captions") { 0.5f in world.hears }
        assertEquals(1, world.engine.streamsStarted)
        assertEquals(PipelinePhase.Listening, world.pipeline.phase)
        world.microphone.startError = null
        world.pass(3.0)
        assertEquals(opened + 2, world.opened())
        assertTrue(world.calls.roomIsSilent.value)
        world.room(0.75f)
        assertFalse(world.calls.roomIsSilent.value)
        assertTrue(world.calls.microphoneIsOn.value)
        world.soon("the room again, everywhere") { 0.75f in world.detector.samplesSeen && 0.75f in world.line.toCaller }
        assertEquals(1, world.engine.streamsStarted)
    }

    @Test
    fun `an audio session that never came up after the answer is said and set up again`() = runTest {
        val world = World(this)
        world.microphone.prepareError = TestError()
        world.call()
        listening(world, 1)
        world.pass(1.5)
        assertFalse(world.calls.roomIsSilent.value || world.calls.microphoneIsOn.value)
        world.pass(1.5)
        assertTrue(world.calls.roomIsSilent.value)
        assertTrue(world.line.phase.value.isConnected)
        world.microphone.prepareError = null
        world.pass(3.0)
        assertTrue(world.audio.isCapturing.value)
        world.room(0.75f)
        world.soon("the person at the caller's") { 0.75f in world.line.toCaller }
        assertTrue(world.calls.microphoneIsOn.value)
    }

    @Test
    fun `a microphone that cannot open at the start costs none of the caller's words`() = runTest {
        for (broken in BrokenMicrophone.entries) {
            val world = World(this)
            world.breakMicrophone(broken)
            world.call()
            listening(world, 1)
            world.caller(0.5f)
            assertTrue(0.5f in world.hears, "$broken")
            world.say(UUID.randomUUID(), "hello")
            assertEquals(listOf("hello"), world.pipeline.segments.map { it.text }, "$broken")
            assertFalse(world.calls.microphoneIsOn.value || world.audio.isCapturing.value, "$broken")
            world.pass(3.5)
            assertTrue(world.calls.roomIsSilent.value && !world.calls.microphoneIsOn.value, "$broken")
            assertFalse(world.calls.microphoneIsNotAllowed.value, "$broken")
            assertEquals(PipelinePhase.Listening, world.pipeline.phase, "$broken")
            assertTrue(world.hears.size >= 32_000 && world.hears.takeLast(16_000).all { it == 0f }, "$broken: no silence")
            world.repairMicrophone()
            world.pass(3.0)
            assertTrue(world.audio.isCapturing.value, "$broken")
            world.room(0.75f)
            assertTrue(world.calls.microphoneIsOn.value && !world.calls.roomIsSilent.value, "$broken")
            assertTrue(0.75f in world.detector.samplesSeen && 0.75f in world.line.toCaller, "$broken")
            assertEquals(1, world.engine.streamsStarted, "$broken")
            world.line.end(CallEndReason.CallerLeft)
            world.soon("off") { world.pipeline.phase == PipelinePhase.Idle }
        }
    }

    @Test
    fun `a microphone still broken after the call is the usual failure`() = runTest {
        for (broken in BrokenMicrophone.entries) {
            val world = World(this)
            world.pipeline.start(world.settings)
            listening(world, 1)
            world.breakMicrophone(broken)
            world.call()
            listening(world, 2)
            world.line.end(CallEndReason.CallerLeft)
            world.soon("the usual failure, $broken") { world.pipeline.phase.failure?.kind == PipelineFailure.Kind.AudioSessionFailed }
            assertFalse(world.audio.isCapturing.value || world.calls.roomIsSilent.value, "$broken")
        }
    }

    @Test
    fun `a caller is captioned also without leave to hear the room`() = runTest {
        for (isAskedMeanwhile in listOf(false, true)) {
            val world = World(this)
            world.microphone.permissionAnswer = AudioPermission.Denied
            if (isAskedMeanwhile) {
                world.microphone.permissionGate = PrepareGate()
                world.microphone.permissionGateOnCalls = (1..9).toSet()
            }
            world.microphone.startError = TestError()
            world.call()
            assertTrue(world.calls.roomIsSilent.value && world.calls.microphoneIsNotAllowed.value)
            listening(world, 1)
            world.caller(0.5f)
            assertTrue(0.5f in world.hears)
            assertTrue("requestPermission" in world.microphone.calls)
            world.pass(4.0)
            assertTrue(world.calls.roomIsSilent.value && world.calls.microphoneIsNotAllowed.value && !world.calls.microphoneIsOn.value)
            val tries = { world.microphone.calls.count { it == "startCapture" || it == "prepareSession" } }
            val before = tries()
            world.pass(60.0)
            assertEquals(before, tries(), "nothing is tried while it is forbidden")
            world.microphone.startError = null
            world.microphone.permissionAnswer = AudioPermission.Granted
            world.pass(1.5)
            assertTrue(!world.calls.microphoneIsNotAllowed.value && world.audio.isCapturing.value)
            world.room(0.75f)
            assertTrue(world.calls.microphoneIsOn.value && 0.75f in world.line.toCaller && !world.calls.roomIsSilent.value)
            assertEquals(1, world.engine.streamsStarted)
            world.line.end(CallEndReason.CallerLeft)
            world.soon("off") { world.pipeline.phase == PipelinePhase.Idle }
            world.microphone.permissionGateOnCalls = emptySet()
            world.microphone.permissionAnswer = AudioPermission.Denied
            world.pipeline.start(world.settings)
            assertEquals(PipelineFailure.Kind.MicrophonePermissionDenied, world.pipeline.phase.failure?.kind)
            assertFalse(world.calls.microphoneIsNotAllowed.value)
        }
    }

    @Test
    fun `with no call what the microphone cannot do is said as before`() = runTest {
        val microphone = FakeAudioCapturer()
        val audio = CallAudioSwitch(microphone)
        microphone.prepareError = TestError()
        assertFailsWith<TestError> { audio.prepareSession(null) }
        microphone.startError = TestError()
        assertFailsWith<TestError> { audio.startCapture() }
        assertFailsWith<TestError> { audio.startTaggedCapture() }
        assertFailsWith<TestError> { audio.startRoomCapture() }
        audio.enter(CallSound {}, backgroundScope)
        assertFailsWith<TestError> { audio.startRoomCapture() }
        microphone.startError = null
        microphone.captureFlow = { flow { throw TestError() } }
        assertFailsWith<TestError> { audio.startRoomCapture().collect {} }
        audio.leave()
        assertFailsWith<TestError> { audio.startTaggedCapture().collect {} }
    }

    @Test
    fun `the microphone shows on only once sound really goes out`() = runTest {
        val world = World(this)
        world.call()
        listening(world, 1)
        fun recorded(value: Float, at: Long?) {
            world.microphone.push(FloatArray(1_600) { value }, at)
            runCurrent()
        }
        val before = System.nanoTime() - 60_000_000_000
        assertTrue(world.audio.isCapturing.value && !world.calls.microphoneIsOn.value)
        recorded(0.125f, at = null)
        recorded(0.125f, at = before)
        assertTrue(!world.calls.microphoneIsOn.value && world.line.toCaller.isEmpty())
        world.room(0.25f)
        assertTrue(world.calls.microphoneIsOn.value && 0.25f in world.line.toCaller)
        world.line.setMuted(true)
        runCurrent()
        assertFalse(world.calls.microphoneIsOn.value)
        recorded(0.5f, at = System.nanoTime())
        world.line.setMuted(false)
        runCurrent()
        assertFalse(world.calls.microphoneIsOn.value)
        recorded(0.5f, at = before)
        assertFalse(world.calls.microphoneIsOn.value || 0.5f in world.line.toCaller)
        world.room(0.75f)
        assertTrue(world.calls.microphoneIsOn.value && 0.75f in world.line.toCaller)
        // Too short for a single piece of sound to arrive in it, or for
        // anybody to look at the mute in between.
        for (seenBetween in listOf(true, false)) {
            world.line.setMuted(true)
            if (seenBetween) runCurrent()
            world.line.setMuted(false)
            runCurrent()
            assertFalse(world.calls.microphoneIsOn.value)
            world.room(0.875f)
            assertTrue(world.calls.microphoneIsOn.value && 0.875f in world.line.toCaller)
        }
    }

    @Test
    fun `the microphone shows off after a second in which nothing went out`() = runTest {
        val world = World(this)
        world.call()
        listening(world, 1)
        world.room(0.25f)
        world.pass(0.9)
        assertTrue(world.calls.microphoneIsOn.value)
        // It still delivers: the second starts again.
        world.room(0.75f)
        world.pass(0.9)
        assertTrue(world.calls.microphoneIsOn.value)
        // And then nothing comes any more, not even a silence.
        world.pass(0.2)
        assertFalse(world.calls.microphoneIsOn.value)
        assertTrue(world.audio.isCapturing.value && !world.calls.roomIsSilent.value)
        world.room(0.875f)
        assertTrue(world.calls.microphoneIsOn.value)
    }

    @Test
    fun `a mute in Ozen is not a silent room, and a silent room shows in a mute too`() = runTest {
        val world = World(this)
        world.call()
        listening(world, 1)
        world.line.setMuted(true)
        repeat(200) { world.room(0.001f) }
        assertFalse(world.calls.roomIsSilent.value)
        world.soon("the detector went on") { world.detector.samplesSeen.size >= 200 * 1_600 }
        repeat(81) { world.room(0f) }
        assertTrue(world.calls.roomIsSilent.value)
        assertTrue(world.line.toCaller.isEmpty())
    }

    @Test
    fun `zeros are noticed while only the caller listens, and forgotten with the call`() = runTest {
        val why = EngineUnavailability(EngineUnavailability.Kind.ModelLoadFailed, "no model")
        val world = World(this, mapOf(TranscriptionEngineKind.WhisperKit to FakeEngine(availability = EngineAvailability.Unavailable(why))))
        world.call()
        world.soon("the microphone, for the caller alone") { world.audio.isCapturing.value && world.pipeline.phase.failure != null }
        repeat(82) { world.room(0f) }
        assertTrue(world.calls.roomIsSilent.value)
        assertTrue(world.audio.isCapturing.value)
        world.line.end(CallEndReason.CallerLeft)
        assertFalse(world.calls.roomIsSilent.value)
    }

    @Test
    fun `nothing rings during a real phone call, and what rang is declined`() = runTest {
        val world = World(this)
        world.line.ring("Dana", id = "a")
        assertTrue(world.line.phase.value.isBusy)
        world.pipeline.systemInterruptionChanged(active = true)
        assertEquals(CallPhase.Ended(IncomingCall("a", "Dana"), CallEndReason.Declined), world.line.phase.value)
        world.line.ring("Noa", id = "b")
        world.line.ring(source = CallSource.Line, id = "c")
        assertEquals("a", world.line.phase.value.call?.id)
        val pushed = IncomingCall("p", source = CallSource.Line)
        world.line.open(pushed)
        assertEquals(CallPhase.Ended(pushed, CallEndReason.Declined), world.line.phase.value)
        world.pipeline.systemInterruptionChanged(active = false)
        world.line.ring(source = CallSource.Line, id = "d")
        assertIs<CallPhase.Ringing>(world.line.phase.value)
    }

    // endregion

    // region What a marked problem keeps

    @Test
    fun `a marked problem keeps nothing of a call`() = runTest {
        for (leaving in listOf("hangs up", "pauses", "stops")) {
            val world = World(this)
            world.pipeline.start(world.settings)
            world.room(0.125f)
            world.soon("the room, kept") { 0.125f in world.pipeline.recentAudioSamples.toList() }
            world.say(UUID.randomUUID(), "from the room")
            world.call("", CallSource.Line)
            listening(world, 2)
            world.caller(0.5f)
            world.say(UUID.randomUUID(), "from the caller")
            world.soon("the caller, captioned") { 0.5f in world.hears && world.pipeline.segments.size == 2 }
            val outside = { world.pipeline.segmentsOutsideCalls.map { it.text } }
            assertEquals(0, world.pipeline.recentAudioSamples.size)
            assertEquals(listOf("from the room"), outside())
            when (leaving) {
                "pauses" -> world.pipeline.pause()
                "stops" -> world.pipeline.stop()
                else -> world.line.hangUp()
            }
            assertEquals(0, world.pipeline.recentAudioSamples.size)
            world.soon("the conversation is closed") { world.conversations.size == 2 }
            assertEquals(0, world.pipeline.recentAudioSamples.size, leaving)
            assertEquals(listOf("from the room"), outside())
            if (leaving == "pauses") world.pipeline.resume(world.settings)
            if (leaving == "stops") world.pipeline.start(world.settings)
            listening(world, 3)
            world.room(0.625f)
            world.say(UUID.randomUUID(), "after it")
            assertEquals(listOf("from the room", "after it"), outside())
            world.soon("the room, kept again") { 0.625f in world.pipeline.recentAudioSamples.toList() }
            assertFalse(0.5f in world.pipeline.recentAudioSamples.toList())
            world.pipeline.stop()
        }
    }

    // endregion

    // region What captions were before

    @Test
    fun `running captions return to the microphone after the call`() = runTest {
        val world = World(this)
        world.pipeline.start(world.settings)
        world.say(UUID.randomUUID(), "from the room")
        world.call()
        listening(world, 2)
        world.say(UUID.randomUUID(), "from Dana")
        world.soon("the caller's line") { world.pipeline.segments.size == 2 }
        world.line.end(CallEndReason.CallerLeft)
        listening(world, 3)
        world.room(0.625f)
        world.soon("the room in the captions") { 0.625f in world.hears }
        assertEquals(listOf("Dana after from the room", "- after from the room/from Dana"), world.conversations)
        assertFalse(world.audio.isInCall || 0.625f in world.line.toCaller)
    }

    @Test
    fun `captions that were off or paused start for the call and are so again`() = runTest {
        for (paused in listOf(false, true)) {
            val world = World(this)
            if (paused) {
                world.pipeline.start(world.settings)
                world.pipeline.pause()
            }
            val before = world.pipeline.phase
            assertEquals(if (paused) PipelinePhase.Paused else PipelinePhase.Idle, before)
            world.call()
            world.soon("captions for the call") { world.pipeline.phase == PipelinePhase.Listening }
            world.caller(0.5f)
            world.soon("the caller in the captions") { 0.5f in world.hears }
            world.line.hangUp()
            world.soon("as before") { world.conversations.size == 2 && world.pipeline.phase == before }
            assertFalse(world.microphone.isCapturing || world.audio.isCapturing.value)
        }
    }

    @Test
    fun `a night of sounds only is one again after the call`() = runTest {
        val world = World(this)
        world.pipeline.listenForSoundsOnly(world.settings)
        assertTrue(world.pipeline.soundsOnlyChosen)
        world.line.ring("Dana")
        assertEquals(CallPhase.Idle, world.line.phase.value)
        world.call("", CallSource.Line)
        world.soon("captions for the call") { world.pipeline.phase == PipelinePhase.Listening && !world.pipeline.soundsOnlyChosen }
        world.line.end(CallEndReason.CallerLeft)
        world.soon("sounds only again") { world.pipeline.soundsOnlyChosen && world.pipeline.isListeningForSoundsOnly }
        assertEquals(PipelinePhase.Idle, world.pipeline.phase)
        for (chunk in alarm) {
            world.microphone.push(chunk)
            runCurrent()
        }
        world.soon("the alarm") { world.pipeline.soundAlerts.isNotEmpty() }
    }

    @Test
    fun `a person who pauses or stops ends the call and it stays so`() = runTest {
        for (stops in listOf(false, true)) {
            val world = World(this)
            world.pipeline.start(world.settings)
            world.call()
            listening(world, 2)
            if (stops) world.pipeline.stop() else world.pipeline.pause()
            assertIs<CallPhase.Ended>(world.line.phase.value)
            world.soon("the conversation is closed") { world.conversations.size == 2 }
            world.pass(10.0)
            assertEquals(if (stops) PipelinePhase.Idle else PipelinePhase.Paused, world.pipeline.phase)
            assertEquals(2, world.engine.streamsStarted)
            assertFalse(world.microphone.isCapturing)
        }
    }

    @Test
    fun `a pause while the phone says a phrase does not end the call`() = runTest {
        val world = World(this)
        world.call()
        listening(world, 1)
        world.pipeline.pause(forSpeech = true)
        world.caller(0.5f)
        world.room(0.75f)
        assertTrue(world.line.phase.value.isConnected)
        world.soon("the room at the caller's") { 0.75f in world.line.toCaller }
        world.pipeline.resume(world.settings)
        world.soon("what was said meanwhile") { 0.5f in world.hears }
    }

    // endregion

    // region When captions can't, or not yet

    @Test
    fun `captions that can't start leave the call going and say why`() = runTest {
        val why = EngineUnavailability(EngineUnavailability.Kind.ModelLoadFailed, "no model")
        val world = World(this, mapOf(TranscriptionEngineKind.WhisperKit to FakeEngine(availability = EngineAvailability.Unavailable(why))))
        world.call()
        world.soon("the reason") { world.pipeline.phase.failure?.engineUnavailability?.detail == "no model" }
        assertTrue(world.line.phase.value.isConnected)
        world.soon("the microphone, for the caller alone") { world.audio.isCapturing.value }
        world.room(0.75f)
        world.soon("the person at the caller's") { 0.75f in world.line.toCaller }
        world.line.end(CallEndReason.CallerLeft)
        world.soon("off again") { world.pipeline.phase == PipelinePhase.Idle && !world.microphone.isCapturing }
    }

    @Test
    fun `what is said while the model loads reaches both sides`() = runTest {
        val gate = PrepareGate()
        val world = World(this, mapOf(TranscriptionEngineKind.WhisperKit to FakeEngine().apply { prepareGate = gate }))
        world.call()
        world.caller(0.5f)
        world.soon("loading") { world.pipeline.phase is PipelinePhase.PreparingEngine }
        world.room(0.75f)
        world.soon("the person at the caller's") { 0.75f in world.line.toCaller }
        assertTrue(world.hears.isEmpty())
        gate.open()
        listening(world, 1)
        world.room(0.75f)
        world.soon("the first words in the captions") { world.hears.firstOrNull() == 0.5f }
    }

    @Test
    fun `a call that ends while the model loads leaves captions off`() = runTest {
        val gate = PrepareGate()
        val world = World(this, mapOf(TranscriptionEngineKind.WhisperKit to FakeEngine().apply { prepareGate = gate }))
        world.call()
        world.soon("loading") { world.pipeline.phase is PipelinePhase.PreparingEngine }
        world.line.hangUp()
        world.soon("off") { world.pipeline.phase == PipelinePhase.Idle && world.conversations.size == 2 }
        gate.open()
        world.pass(5.0)
        assertEquals(PipelinePhase.Idle, world.pipeline.phase)
        assertFalse(world.microphone.isCapturing)
        assertEquals(0, world.engine.streamsStarted)
    }

    @Test
    fun `alerts keep to the room while captions wait for their engine in a call`() = runTest {
        val home = FakeEngine(TranscriptionEngineKind.HomeServer).apply {
            availability = EngineAvailability.Unavailable(EngineUnavailability.homeServerRejected("wrong code"))
        }
        val world = World(this, mapOf(TranscriptionEngineKind.WhisperKit to FakeEngine(), TranscriptionEngineKind.HomeServer to home))
        world.settings.engine = TranscriptionEngineKind.HomeServer
        world.call()
        world.pass(2.0)
        for (chunk in alarm) {
            world.line.sound!!.hear(chunk)
            world.microphone.push(quiet())
            runCurrent()
        }
        assertTrue(world.line.toCaller.isNotEmpty())
        assertTrue(world.pipeline.soundAlerts.isEmpty())
        assertTrue(world.detector.samplesSeen.isNotEmpty() && world.detector.samplesSeen.all { abs(it) < 0.01f })
    }

    // endregion

    // region Other calls and lost computers

    @Test
    fun `a real phone call ends the call and captions come back after it`() = runTest {
        val world = World(this)
        world.pipeline.start(world.settings)
        world.call()
        listening(world, 2)
        world.pipeline.systemInterruptionChanged(active = true)
        assertEquals(CallEndReason.HungUp, assertIs<CallPhase.Ended>(world.line.phase.value).reason)
        world.soon("the conversation is closed") { world.conversations.size == 2 }
        world.pass(30.0)
        assertEquals(2, world.engine.streamsStarted)
        world.pipeline.systemInterruptionChanged(active = false)
        listening(world, 3)
        world.room(0.625f)
        world.soon("the room in the captions") { 0.625f in world.hears }
    }

    @Test
    fun `captions go on when the home computer vanishes in a call`() = runTest {
        val home = FakeEngine(TranscriptionEngineKind.HomeServer)
        val phone = FakeEngine()
        val world = World(this, mapOf(TranscriptionEngineKind.WhisperKit to phone, TranscriptionEngineKind.HomeServer to home))
        world.settings.engine = TranscriptionEngineKind.HomeServer
        world.pipeline.start(world.settings)
        world.call()
        world.soon("the computer on the call") { home.streamsStarted == 2 && world.pipeline.phase == PipelinePhase.Listening }
        home.availability = EngineAvailability.Unavailable(EngineUnavailability.homeServerUnreachable("gone"))
        home.endStream(EngineUnavailability.homeServerUnreachable("gone"))
        listening(world, 1)
        world.line.end(CallEndReason.LineLost)
        listening(world, 2)
        world.room(0.625f)
        world.soon("the room in the captions") { 0.625f in phone.samplesSeen.toList() }
        assertTrue(world.pipeline.isCoveringForCloud)
    }

    @Test
    fun `a second call right after the first keeps what captions were before both`() = runTest {
        val world = World(this)
        world.call("Dana")
        listening(world, 1)
        world.say(UUID.randomUUID(), "bye", final = false)
        world.line.end(CallEndReason.CallerLeft)
        world.pass(0.2)
        world.call("Noa")
        listening(world, 2)
        world.line.end(CallEndReason.CallerLeft)
        world.soon("off, as before both") { world.pipeline.phase == PipelinePhase.Idle }
        assertEquals(listOf("Dana after ", "Noa after bye…", "- after bye…"), world.conversations)
    }

    @Test
    fun `the caller's last words are waited for`() = runTest {
        val world = World(this)
        world.pipeline.start(world.settings)
        world.call()
        listening(world, 2)
        val id = UUID.randomUUID()
        world.say(id, "see you", final = false)
        world.line.end(CallEndReason.CallerLeft)
        world.pass(1.0)
        world.say(id, "see you tomorrow")
        listening(world, 3)
        assertEquals("- after see you tomorrow", world.conversations.last())
    }

    // endregion

    // region What the caller is shown

    @Test
    fun `the caller sees only what captions made of this call`() = runTest {
        val world = World(this)
        world.pipeline.start(world.settings)
        world.say(UUID.randomUUID(), "a secret from the room")
        world.call()
        listening(world, 2)
        world.say(UUID.randomUUID(), "hello savta")
        val id = UUID.randomUUID()
        world.say(id, "how are", final = false)
        world.pass(1.0)
        assertEquals("hello savta how are", world.line.heardTexts.last())
        world.settings.calls = world.settings.calls.copy(showsCallerWhatWasHeard = false)
        world.say(id, "how are you")
        world.pass(1.0)
        world.line.end(CallEndReason.CallerLeft)
        listening(world, 3)
        world.say(UUID.randomUUID(), "after the call")
        world.pass(1.0)
        assertTrue(world.line.heardTexts.none { "secret" in it || "you" in it || "after" in it })
    }

    @Test
    fun `a hidden person is never shown to the caller`() = runTest {
        val world = World(this)
        world.settings.speakerProfiles = listOf(SpeakerProfile(name = "Reader", embedding = floatArrayOf(1f, 0f, 0f), hidden = true))
        world.call()
        listening(world, 1)
        val id = UUID.randomUUID()
        world.say(id, "words of the reader", final = false)
        repeat(2) { world.line.sound!!.hear(FloatArray(24_000) { 0.5f }) }
        world.pass(1.0)
        world.say(id, "words of the reader")
        world.pass(5.0)
        assertTrue(world.pipeline.segments.isEmpty())
        assertTrue(world.line.heardTexts.isEmpty())
    }

    @Test
    fun `a caller never sees what the caller before them said`() = runTest {
        val world = World(this)
        world.call("Dana")
        listening(world, 1)
        world.say(UUID.randomUUID(), "hello")
        world.pass(1.0)
        assertEquals("hello", world.line.heardTexts.last())
        world.line.end(CallEndReason.CallerLeft)
        world.soon("off") { world.pipeline.phase == PipelinePhase.Idle }
        val before = world.line.heardTexts.size
        world.call("Noa")
        listening(world, 2)
        world.pass(1.0)
        world.say(UUID.randomUUID(), "good evening")
        world.pass(1.0)
        assertEquals(listOf("good evening"), world.line.heardTexts.drop(before))
        assertEquals(listOf("hello", "good evening"), world.pipeline.segments.map { it.text })
    }

    @Test
    fun `the words for a caller are asked only for a link's`() = runTest {
        val world = World(this)
        world.call("The bank", CallSource.Line)
        listening(world, 1)
        world.say(UUID.randomUUID(), "hello")
        assertTrue(world.asked.isEmpty())
        assertFalse("in the call" in world.pipeline.displayName(world.pipeline.segments.single()))
    }

    @Test
    fun `an ordinary call is shown nothing, and a link's caller names its lines`() = runTest {
        val world = World(this)
        world.call("", CallSource.Line)
        listening(world, 1)
        world.say(UUID.randomUUID(), "hello")
        world.pass(1.0)
        assertTrue(world.line.heardTexts.isEmpty() && "in the call" !in world.pipeline.displayName(world.pipeline.segments[0]))
        world.line.end(CallEndReason.CallerLeft)
        world.soon("off") { world.pipeline.phase == PipelinePhase.Idle }
        world.call("Dana")
        listening(world, 2)
        world.say(UUID.randomUUID(), "hi")
        val (first, theirs) = world.pipeline.segments
        assertEquals("Dana (in the call)", world.pipeline.displayName(theirs))
        assertEquals("Dana (in the call)", world.pipeline.speakerNames()(theirs))
        assertFalse("in the call" in world.pipeline.displayName(first))
    }

    @Test
    fun `a caller's line has its name and its color from the first moment and keeps them`() = runTest {
        val world = World(this)
        world.call("Dana")
        listening(world, 1)
        val looks = mutableListOf<String>()
        val pipeline = world.pipeline
        pipeline.onCaptionsChanged = {
            pipeline.segments.lastOrNull()?.let { line ->
                val isHeaded = CaptionLayout.showsSpeakerLabel(line, null, pipeline::displayName)
                looks += "${line.text}: ${pipeline.displayName(line)}, $isHeaded, ${pipeline.speakerNames()(line)}"
            }
        }
        val id = UUID.randomUUID()
        world.say(id, "hello", final = false)
        assertEquals("hello: Dana (in the call), true, Dana (in the call)", looks.first())
        val voice = pipeline.segments.first().speakerClusterID
        assertNotNull(voice)
        pipeline.giveVoice(floatArrayOf(1f, 0f, 0f), 0, id)
        world.say(id, "hello there")
        world.say(UUID.randomUUID(), "bye")
        assertTrue(looks.all { it.endsWith(": Dana (in the call), true, Dana (in the call)") })
        assertEquals(listOf(voice, voice), pipeline.segments.map { it.speakerClusterID })
        world.line.end(CallEndReason.CallerLeft)
        world.soon("off") { pipeline.phase == PipelinePhase.Idle }
        pipeline.giveVoice(floatArrayOf(1f, 0f, 0f), 0, id)
        assertEquals(listOf(voice, voice), pipeline.segments.map { it.speakerClusterID })
        world.call("Noa")
        listening(world, 2)
        world.say(UUID.randomUUID(), "hi")
        val theirs = pipeline.segments.last()
        assertEquals("Noa (in the call)", pipeline.displayName(theirs))
        assertNotEquals(voice, theirs.speakerClusterID)
        assertEquals(NamedLine.NotNamed, pipeline.nameLine(theirs, "Dana"))
    }

    @Test
    fun `a line never goes on under whoever spoke before the call began or ended`() = runTest {
        val world = World(this)
        val begins = linkedMapOf<String, Boolean>()
        world.pipeline.onCaptionsChanged = {
            val lines = world.pipeline.segments
            lines.lastOrNull()?.let { line ->
                begins.getOrPut(line.text) { CaptionLayout.startsAfterQuiet(line, lines.dropLast(1).lastOrNull()) }
            }
        }
        fun say(vararg words: String) = words.forEach { world.say(UUID.randomUUID(), it) }
        world.pipeline.start(world.settings)
        listening(world, 1)
        say("room", "room too")
        world.call("Dana")
        listening(world, 2)
        say("dana", "dana too")
        world.line.end(CallEndReason.CallerLeft)
        listening(world, 3)
        say("room again")
        world.call("")
        listening(world, 4)
        say("nameless", "nameless too")
        world.line.end(CallEndReason.CallerLeft)
        listening(world, 5)
        world.call("", CallSource.Line)
        listening(world, 6)
        say("phone", "phone too")
        val starts = begins.filterValues { it }.keys.toList()
        assertEquals(listOf("dana", "room again", "nameless", "phone"), starts)
        assertEquals(9, begins.size)
        val locked = LockScreenCaptions.lines(world.pipeline.segments, "en", count = 4) { world.pipeline.displayName(it) }
        assertEquals(listOf("phone", "phone too"), locked.map { it.text })
    }

    // endregion

    // region The switch and the settings

    @Test
    fun `with no call the switch is the microphone`() = runTest {
        val microphone = FakeAudioCapturer()
        val audio = CallAudioSwitch(microphone)
        var lost = 0
        audio.onCaptureLost = { lost += 1 }
        audio.prepareSession("builtin")
        val sound = audio.startCapture()
        assertNull(audio.roomSound)
        assertTrue(audio.isCapturing.value)
        microphone.push(floatArrayOf(0.5f))
        assertEquals(listOf(0.5f), sound.first().toList())
        microphone.onCaptureLost?.invoke()
        assertEquals(1, lost)
        audio.stopCapture()
        assertFalse(audio.isCapturing.value || microphone.isCapturing)
    }

    @Test
    fun `a late word that an old recording was lost does not reach the newer captions`() = runTest {
        val microphone = FakeAudioCapturer()
        val audio = CallAudioSwitch(microphone)
        val told = mutableListOf<String>()
        audio.onCaptureLost = { told += "old" }
        val oldRecording = microphone.onCaptureLost
        audio.onCaptureLost = { told += "new" }
        oldRecording?.invoke()
        assertEquals(listOf("old"), told)
        val sound = CallSound { }
        audio.enter(sound, backgroundScope)
        val forTheCallerAlone = microphone.onCaptureLost
        val captions = audio.startCapture()
        backgroundScope.launch { captions.collect {} }
        runCurrent()
        val opened = { microphone.calls.count { it == "startCapture" } }
        val before = opened()
        forTheCallerAlone?.invoke()
        runCurrent()
        assertEquals(before, opened())
        assertTrue(audio.isCapturing.value)
        microphone.onCaptureLost?.invoke()
        runCurrent()
        assertEquals(before + 1, opened())
        assertEquals(listOf("old"), told)
        audio.stopCapture()
        audio.leave()
        microphone.onCaptureLost?.invoke()
        assertEquals(listOf("old", "new"), told)
    }

    @Test
    fun `what captions had not taken when they stopped comes first the next time`() = runTest {
        val audio = CallAudioSwitch(FakeAudioCapturer())
        val caller = CallSound()
        audio.enter(caller, backgroundScope)
        caller.hear(floatArrayOf(0.1f))
        val first = audio.startCapture()
        for (value in listOf(0.2f, 0.3f, 0.4f)) caller.hear(floatArrayOf(value))
        assertEquals(listOf(0.1f, 0.2f), first.take(2).toList().map { it.single() })
        audio.stopCapture()
        assertEquals(0, first.toList().size)
        caller.hear(floatArrayOf(0.5f))
        // The caller hangs up before captions are back.
        caller.finish()
        audio.callerLeft()
        // It ends by itself: the recognizer hears that no more comes.
        assertEquals(listOf(0.3f, 0.4f, 0.5f), audio.startCapture().toList().map { it.single() })
        audio.leave()
    }

    @Test
    fun `a microphone lost while open for the caller alone is opened again`() = runTest {
        val microphone = FakeAudioCapturer()
        val audio = CallAudioSwitch(microphone)
        val sent = mutableListOf<Float>()
        val sound = CallSound { chunk -> chunk.forEach(sent::add) }
        sound.sendsRoom = true
        audio.enter(sound, backgroundScope)
        runCurrent()
        assertTrue(audio.isCapturing.value)
        microphone.onCaptureLost?.invoke()
        runCurrent()
        microphone.push(floatArrayOf(0.5f))
        runCurrent()
        assertEquals(listOf(0.5f), sent)
        audio.leave()
        assertFalse(audio.isCapturing.value || microphone.isCapturing)
    }

    @Test
    fun `the line follows the setting`() = runTest {
        val world = World(this)
        world.line.change(to = CallLineState.Off)
        world.calls.settingsChanged()
        assertEquals(CallLineState.Ready, world.line.state.value)
        world.settings.calls = CallSettings(takesCalls = false)
        world.calls.settingsChanged()
        assertEquals(CallLineState.Off, world.line.state.value)
    }

    @Test
    fun `a call answered before the rest of the app existed is taken up`() = runTest {
        val line = FakeCallLine()
        line.open(IncomingCall("p", source = CallSource.Line))
        line.answer()
        line.sound!!.hear(FloatArray(1_600) { 0.5f })
        val world = World(this, line = line)
        world.soon("captions") { world.pipeline.phase == PipelinePhase.Listening }
        world.soon("the first words") { world.hears.firstOrNull() == 0.5f }
        assertTrue(world.audio.isCapturing.value && !world.calls.microphoneIsOn.value)
        world.room(0.25f)
        assertTrue(world.calls.microphoneIsOn.value)
        line.hangUp()
        world.soon("off") { world.pipeline.phase == PipelinePhase.Idle }
    }

    // endregion
}

/** What a caller says just before the end, recognized by one that closes a line only at a silence, or when it is told that no more comes. */
@OptIn(ExperimentalCoroutinesApi::class)
class LastWordsTest {
    private fun TestScope.home(computer: ListeningComputer) = OnTestTime(HomeServerEngine("10.0.0.5", { "1234" }, computer), ::virtualNow)

    private fun TestScope.recognizers(): List<TranscriptionEngine> = listOf(
        ClosesAtSilence(TranscriptionEngineKind.WhisperKit),
        ClosesAtSilence(TranscriptionEngineKind.Cloud),
        home(ListeningComputer()),
    )

    private suspend fun hears(world: World, words: String) =
        world.soon("the guess") { world.written.lastOrNull()?.endsWith("$words (open)") == true }

    @Test
    fun `they are written to their end whoever hangs up`() = runTest {
        for (byThePerson in listOf(false, true)) {
            for (recognizer in recognizers()) {
                val world = World(this, recognizer = recognizer)
                world.call()
                world.callerSays("see you tomorrow")
                hears(world, "see you")
                if (byThePerson) world.line.hangUp() else world.line.end(CallEndReason.CallerLeft)
                world.line.clearEnded()
                world.soon("closed") { world.conversations.size == 2 }
                assertEquals(listOf("Dana: see you tomorrow"), world.written, recognizer.kind.name)
                assertEquals(listOf("Dana after ", "- after see you tomorrow"), world.conversations)
            }
        }
    }

    @Test
    fun `they are written whatever captions did before, and those are again what they were`() = runTest {
        for (before in listOf(PipelinePhase.Listening, PipelinePhase.Paused, PipelinePhase.Idle)) {
            val engine = ClosesAtSilence()
            val world = World(this, recognizer = engine)
            if (before != PipelinePhase.Idle) world.pipeline.start(world.settings)
            if (before == PipelinePhase.Paused) world.pipeline.pause()
            world.call()
            world.callerSays("see you tomorrow")
            hears(world, "see you")
            world.line.end(CallEndReason.CallerLeft)
            world.soon("closed") { world.conversations.size == 2 }
            assertEquals(listOf("Dana: see you tomorrow"), world.written)
            world.soon("as before") { world.pipeline.phase == before }
            if (before != PipelinePhase.Listening) continue
            world.room(0.625f)
            world.soon("the room") { 0.625f in engine.samplesSeen }
        }
    }

    @Test
    fun `the next call at once takes nothing from either of the two`() = runTest {
        for (recognizer in recognizers()) {
            val world = World(this, recognizer = recognizer)
            world.pipeline.start(world.settings)
            world.call("Dana")
            world.callerSays("see you tomorrow")
            hears(world, "see you")
            world.line.end(CallEndReason.CallerLeft)
            world.call("Noa")
            world.callerSays("good evening savta")
            world.soon("the first two, and the third as a guess") { world.written == listOf("Dana: see you tomorrow", "Noa : good evening (open)") }
            world.line.end(CallEndReason.CallerLeft)
            world.soon("closed") { world.conversations.size == 3 }
            assertEquals(listOf("Dana: see you tomorrow", "Noa : good evening savta"), world.written)
            assertEquals(
                listOf("Dana after ", "Noa after see you tomorrow", "- after see you tomorrow/good evening savta"),
                world.conversations,
            )
            world.soon("captions run again") { world.pipeline.phase == PipelinePhase.Listening }
        }
    }

    @Test
    fun `the next caller hears the room while the one before is still being written`() = runTest {
        val lastPass = PrepareGate()
        val engine = ClosesAtSilence(lastPass = lastPass)
        val world = World(this, recognizer = engine)
        world.call("Dana")
        world.callerSays("see you")
        hears(world, "see")
        world.line.end(CallEndReason.CallerLeft)
        world.soon("told that no more comes") { engine.toldTheEnd == 1 }
        world.call("Noa")
        world.callerSays("good evening")
        world.room(0.75f)
        assertTrue(0.75f in world.line.toCaller && world.calls.microphoneIsOn.value)
        assertEquals(listOf("Dana: see (open)"), world.written)
        assertEquals(1, world.conversations.size)
        // This one is over too before the first is done.
        world.line.end(CallEndReason.CallerLeft)
        world.call("Rina")
        world.callerSays("hello savta")
        lastPass.open()
        world.soon("all three") { world.written == listOf("Dana: see you", "Noa : good evening", "Rina: hello (open)") }
        world.line.hangUp()
        world.soon("off, as before the first") { world.pipeline.phase == PipelinePhase.Idle && world.conversations.size == 4 }
        assertEquals(listOf("Dana: see you", "Noa : good evening", "Rina: hello savta"), world.written)
    }

    @Test
    fun `what was said while the model loaded is written also after the hang-up`() = runTest {
        for (nextCall in listOf(false, true)) {
            val loading = PrepareGate()
            val world = World(this, recognizer = ClosesAtSilence(loading = loading))
            world.call("Dana")
            world.soon("loading") { world.pipeline.phase is PipelinePhase.PreparingEngine }
            world.callerSays("see you tomorrow")
            world.line.end(CallEndReason.CallerLeft)
            if (nextCall) {
                world.call("Noa")
                world.callerSays("good evening")
            }
            world.pass(20.0)
            assertTrue(world.pipeline.phase.isTransitioning && world.conversations.size == 1)
            loading.open()
            world.soon("written") { world.written.firstOrNull() == "Dana: see you tomorrow" }
            if (nextCall) {
                world.line.end(CallEndReason.CallerLeft)
                world.soon("the second") { world.written == listOf("Dana: see you tomorrow", "Noa : good evening") }
            }
            world.soon("off again") { world.pipeline.phase == PipelinePhase.Idle }
            assertFalse(world.microphone.isCapturing)
        }
    }

    /**
     * The captions' own connection to the home computer drops in the middle
     * of a sentence, and the caller goes on, or hangs up just then.
     */
    @Test
    fun `a break in the connection takes no word of the sentence it fell into`() = runTest {
        for (hangsUpInIt in listOf(false, true)) {
            val computer = ListeningComputer()
            val world = World(this, recognizer = home(computer), cover = ClosesAtSilence())
            world.call()
            world.callerSays("see you tomorrow")
            hears(world, "see you")
            computer.vanish()
            if (!hangsUpInIt) world.callerSays("good evening")
            world.line.end(CallEndReason.CallerLeft)
            world.soon("closed") { world.conversations.size == 2 }
            assertEquals("Dana: see you tomorrow" + if (hangsUpInIt) "" else " good evening", world.written.last())
            assertTrue(world.pipeline.segments.all { world.pipeline.isOfCall(it) && it.isCommitted })
        }
    }

    /**
     * It breaks after the computer was told that no more comes, before the
     * answer to what was still open.
     */
    @Test
    fun `a break after the end of the sound is no answer to it`() = runTest {
        for (how in listOf(ListeningComputer.AtTheEnd.Breaks, ListeningComputer.AtTheEnd.GoesAway)) {
            for (who in listOf("the phone", "the computer once it is back", "nobody")) {
                val computer = ListeningComputer(how)
                val world = World(this, recognizer = home(computer), cover = ClosesAtSilence(isMissing = who != "the phone"), recovery = AutoRecoveryPolicy())
                world.call()
                world.callerSays("see you tomorrow")
                hears(world, "see you")
                world.line.end(CallEndReason.CallerLeft)
                if (who == "the computer once it is back") {
                    world.soon("the break") { world.pipeline.phase is PipelinePhase.Failed }
                    world.pass(2.0)
                    computer.comesBack()
                }
                // Each of the phone's own tries starts the 8 seconds anew.
                world.pass(30.0)
                assertEquals(2, world.conversations.size, "$how, $who")
                assertEquals(listOf("Dana: " + if (who == "nobody") "see you…" else "see you tomorrow"), world.written, "$how, $who")
            }
        }
    }

    /**
     * One line finished after the hang-up says nothing about the next, which
     * may take a slow recognizer longer.
     */
    @Test
    fun `the last of two sentences has its own time`() = runTest {
        val lastPass = PrepareGate()
        val world = World(this, recognizer = OnTestTime(ClosesAtSilence(lastPass = lastPass, reportsSpeechPositions = true), ::virtualNow))
        world.call()
        world.line.sound!!.hear(Words.sound("see you").reduce(FloatArray::plus) + FloatArray(12_800) + Words.sound("good").first())
        world.line.end(CallEndReason.CallerLeft)
        world.soon("the first alone") { world.written == listOf("Dana: see you") }
        // More than 1.5 seconds, less than 8.
        world.pass(5.0)
        assertEquals(1, world.conversations.size)
        lastPass.open()
        world.soon("closed") { world.conversations.size == 2 }
        assertEquals(listOf("Dana: see you", "Dana: good"), world.written)
    }

    /**
     * After the last sentence comes a cough, or the click of the hang-up. The
     * computer finds no words in it, says so, and stays connected.
     */
    @Test
    fun `a cough after the last sentence holds up nobody`() = runTest {
        for (how in listOf(ListeningComputer.AtTheEnd.StaysConnected, ListeningComputer.AtTheEnd.StaysConnectedAndIsSlow)) {
            val world = World(this, recognizer = HomeServerEngine("10.0.0.5", { "1234" }, ListeningComputer(how)))
            world.call()
            world.callerSays("see you")
            world.callerIsSilent()
            world.callerCoughs()
            world.line.end(CallEndReason.CallerLeft)
            world.soon("the sentence") { world.written == listOf("Dana: see you") }
            // More than 1.5 seconds, less than 8.
            world.pass(3.0)
            assertEquals(2, world.conversations.size, "$how")
            assertEquals(listOf("Dana: see you"), world.written)
        }
    }

    /** That there were no words in a cough says nothing about the sentence after it. */
    @Test
    fun `a cough is no answer to the sentence after it`() = runTest {
        val lastPass = PrepareGate()
        val computer = ListeningComputer(ListeningComputer.AtTheEnd.StaysConnectedAndIsSlow, lastPass = lastPass)
        val world = World(this, recognizer = HomeServerEngine("10.0.0.5", { "1234" }, computer))
        world.call()
        world.callerSays("see you")
        world.callerIsSilent()
        world.callerCoughs()
        world.callerIsSilent()
        world.callerSays("good")
        world.line.end(CallEndReason.CallerLeft)
        world.soon("the first alone") { world.written == listOf("Dana: see you") }
        world.pass(5.0)
        assertEquals(1, world.conversations.size)
        lastPass.open()
        world.soon("closed") { world.conversations.size == 2 }
        assertEquals(listOf("Dana: see you", "Dana: good"), world.written)
    }

    /**
     * The computer is slow: when it answers the first of two sentences, the
     * caller has hung up already, and then the connection breaks.
     */
    @Test
    fun `the answer to one sentence is none to the next`() = runTest {
        for (byThePhone in listOf(true, false)) {
            val computer = ListeningComputer(ListeningComputer.AtTheEnd.AnswersOnce)
            val home = HomeServerEngine("10.0.0.5", { "1234" }, computer)
            val world = World(this, recognizer = home, cover = ClosesAtSilence(isMissing = !byThePhone), recovery = AutoRecoveryPolicy())
            world.call()
            world.callerSays("see you")
            world.callerIsSilent()
            world.callerSays("good evening")
            world.line.end(CallEndReason.CallerLeft)
            if (!byThePhone) {
                world.soon("the break") { world.pipeline.phase is PipelinePhase.Failed }
                computer.comesBack()
            }
            world.soon("closed") { world.conversations.size == 2 }
            assertEquals(listOf("Dana: see you", "Dana: good evening"), world.written, "$byThePhone")
        }
    }

    /**
     * Everything is answered when the connection breaks, by a computer that
     * says how far its answers reach and by one from before that.
     */
    @Test
    fun `what is answered is not recognized again`() = runTest {
        for (tellsHowFar in listOf(true, false)) {
            for (sentences in listOf(listOf("see you"), listOf("see you", "good evening"))) {
                val computer = ListeningComputer(ListeningComputer.AtTheEnd.AnswersAndBreaks, tellsHowFar)
                val cover = ClosesAtSilence()
                val world = World(this, recognizer = home(computer), cover = cover, recovery = AutoRecoveryPolicy())
                world.call()
                for (sentence in sentences) {
                    world.callerSays(sentence)
                    if (sentence != sentences.last()) world.callerIsSilent()
                }
                world.line.end(CallEndReason.CallerLeft)
                world.soon("closed") { world.conversations.size == 2 }
                assertEquals(sentences.map { "Dana: $it" }, world.written, "$tellsHowFar")
                assertEquals(0, cover.streamsStarted)
                assertTrue(world.pipeline.eventLog.events.none { it.kind is PipelineEvent.Kind.Failed })
            }
        }
    }

    /**
     * The phone says a phrase, and another before the recognizer has read
     * what it was given to hear again, or when it has read a part of it.
     */
    @Test
    fun `a second phrase takes nothing either`() = runTest {
        for (readsAPart in listOf(false, true)) {
            val engine = ClosesAtSilence(readsOnly = listOf(0, if (readsAPart) 16_000 else 0), reportsSpeechPositions = true)
            val world = World(this, recognizer = OnTestTime(engine, ::virtualNow))
            world.call()
            world.soon("listening") { engine.streamsStarted == 1 && world.pipeline.phase == PipelinePhase.Listening }
            world.callerSays("see you")
            world.callerIsSilent()
            world.callerSays("good evening")
            world.pipeline.pause(forSpeech = true)
            world.pipeline.resume(world.settings)
            world.soon("listening again") { engine.streamsStarted == 2 && world.pipeline.phase == PipelinePhase.Listening }
            if (readsAPart) world.soon("the first") { world.written == listOf("Dana: see you") }
            world.pipeline.pause(forSpeech = true)
            world.pipeline.resume(world.settings)
            world.line.end(CallEndReason.CallerLeft)
            world.soon("closed") { world.conversations.size == 2 }
            assertEquals(listOf("Dana: see you", "Dana: good evening"), world.written, "$readsAPart")
        }
    }

    /** Nothing is waited for then, but whoever comes next waits for the same model. */
    @Test
    fun `a call without a sound during a load that never ends holds up nobody`() = runTest {
        for (nextCall in listOf(false, true)) {
            val fresh = ClosesAtSilence()
            val world = World(this, recognizer = ClosesAtSilence(loading = PrepareGate()), another = fresh)
            backgroundScope.launch { world.pipeline.start(world.settings) }
            val loading = PipelinePhase.PreparingEngine(EnginePreparationProgress(EnginePreparationProgress.Stage.LoadingModel))
            world.soon("the room begins to load it") { world.pipeline.phase == loading }
            world.call("Dana")
            world.line.end(CallEndReason.CallerLeft)
            world.pass(1.0)
            assertEquals(2, world.conversations.size)
            if (nextCall) {
                world.call("Noa")
                world.callerSays("good evening")
            }
            world.pass(43.0)
            assertEquals(0, fresh.streamsStarted)
            world.pass(2.0)
            if (nextCall) {
                world.soon("a new one") { world.written == listOf("Noa : good evening") }
            } else {
                world.soon("a new one") { world.pipeline.phase == PipelinePhase.Listening }
                world.room(0.625f)
                world.soon("the room") { 0.625f in fresh.samplesSeen }
            }
        }
    }

    /**
     * What the recognizer hadn't read yet, or not finished, when the phone
     * began to say a phrase. A long sentence began before the last seconds,
     * which are all that is ever recognized again.
     */
    @Test
    fun `a phrase the phone says takes nothing of what the caller had said before and doubles nothing`() = runTest {
        for (sentence in listOf("unread", "guessed", "long", "finished")) {
            val reading = PrepareGate()
            val engine = ClosesAtSilence(reading = if (sentence == "unread") reading else null)
            val world = World(this, recognizer = OnTestTime(engine, ::virtualNow))
            world.call()
            world.soon("listening") { world.pipeline.phase == PipelinePhase.Listening }
            world.callerSays("see you")
            // When a line began is known from its first guess.
            if (sentence != "unread") hears(world, "see")
            repeat(if (sentence == "long") 249 else 0) { world.callerSays("you") }
            world.callerSays("tomorrow")
            if (sentence != "unread") hears(world, "see you")
            if (sentence == "finished") {
                world.callerIsSilent()
                world.soon("the line") { world.written == listOf("Dana: see you tomorrow") }
            }
            world.pipeline.pause(forSpeech = true)
            world.callerSays("good evening")
            world.pipeline.resume(world.settings)
            reading.open()
            world.line.end(CallEndReason.CallerLeft)
            world.soon("closed") { world.conversations.size == 2 }
            val expected = when (sentence) {
                "long" -> listOf("Dana: see you…", "Dana: tomorrow good evening")
                "finished" -> listOf("Dana: see you tomorrow", "Dana: good evening")
                else -> listOf("Dana: see you tomorrow good evening")
            }
            assertEquals(expected, world.written, sentence)
            if (sentence != "finished") continue
            assertEquals(1_600, engine.samplesSeen.count { it == Words.sound("tomorrow").first().first() }, "it isn't recognized again")
        }
    }

    /**
     * However long the phone talks, the last words have their time after it.
     * Only a pause that nothing ends isn't waited for.
     */
    @Test
    fun `their time starts after the phrase the phone says`() = runTest {
        for (resumes in listOf(true, false)) {
            val world = World(this, recognizer = ClosesAtSilence())
            world.call()
            world.soon("listening") { world.pipeline.phase == PipelinePhase.Listening }
            world.pipeline.pause(forSpeech = true)
            world.callerSays("see you tomorrow")
            world.line.end(CallEndReason.CallerLeft)
            world.pass(if (resumes) 60.0 else 127.0)
            assertEquals(1, world.conversations.size)
            if (resumes) world.pipeline.resume(world.settings) else world.pass(2.0)
            world.soon("closed") { world.conversations.size == 2 }
            assertEquals(if (resumes) listOf("Dana: see you tomorrow") else emptyList(), world.written)
        }
    }

    @Test
    fun `the next caller waits no longer for that phrase than their own first words are kept`() = runTest {
        val world = World(this, recognizer = ClosesAtSilence())
        world.call("Dana")
        world.callerSays("see you tomorrow")
        hears(world, "see you")
        world.pipeline.pause(forSpeech = true)
        world.line.end(CallEndReason.CallerLeft)
        // Longer than 45 seconds with nobody waiting.
        world.pass(50.0)
        assertEquals(1, world.conversations.size)
        world.call("Noa")
        world.callerSays("good evening")
        // As long as she may wait, in the pieces a page sends.
        repeat(2_250) { world.line.sound!!.hear(FloatArray(320)) }
        world.pass(44.5)
        assertEquals(1, world.conversations.size)
        world.pass(1.0)
        assertEquals(2, world.conversations.size)
        world.callerSays("hello savta")
        world.soon("from her first word") { world.written == listOf("Dana: see you…", "Noa : good evening", "Noa : hello savta") }
    }

    /**
     * The model that Dana's call waits for never gets there. The next call,
     * or the room, has a new one after her time is over; a download is no
     * such thing, and is waited for.
     */
    @Test
    fun `a model that never loads is not waited for by who comes next`() = runTest {
        for (stage in listOf(EnginePreparationProgress.Stage.LoadingModel, EnginePreparationProgress.Stage.DownloadingModel)) {
            for (nextCall in listOf(true, false)) {
                val never = PrepareGate()
                val stuck = ClosesAtSilence(loading = never, loadingShows = stage)
                val fresh = ClosesAtSilence()
                val world = World(this, recognizer = stuck, another = fresh)
                val shown = PipelinePhase.PreparingEngine(EnginePreparationProgress(stage))
                backgroundScope.launch { world.pipeline.start(world.settings) }
                world.soon("the room begins to load it") { world.pipeline.phase == shown }
                world.call("Dana")
                runCurrent()
                assertEquals(PipelinePhase.PreparingEngine(EnginePreparationProgress(EnginePreparationProgress.Stage.LoadingModel)), world.pipeline.phase)
                stuck.showsAgain()
                world.soon("how far it is") { world.pipeline.phase == shown }
                world.callerSays("see you tomorrow")
                world.line.end(CallEndReason.CallerLeft)
                if (nextCall) {
                    world.call("Noa")
                    world.callerSays("good evening")
                    // In the small pieces a page sends, far more than a minute of it.
                    repeat(5_000) { world.line.sound!!.hear(FloatArray(320)) }
                    world.callerSays("hello savta")
                }
                world.pass(44.0)
                assertEquals(1, world.conversations.size)
                world.pass(2.0)
                assertEquals(2, world.conversations.size)
                val waited = stage == EnginePreparationProgress.Stage.DownloadingModel
                if (waited) {
                    world.pass(5.0)
                    assertTrue(world.pipeline.phase.isTransitioning)
                    never.open()
                }
                if (nextCall) {
                    world.soon("from the first word") { world.written == listOf("Noa : good evening", "Noa : hello savta") }
                } else {
                    world.soon("listening") { world.pipeline.phase == PipelinePhase.Listening }
                    world.room(0.625f)
                    world.soon("the room") { 0.625f in (if (waited) stuck else fresh).samplesSeen }
                }
                never.open()
                world.pass(1.0)
                assertEquals(PipelinePhase.Listening, world.pipeline.phase)
            }
        }
    }

    @Test
    fun `what was said while the phone said a phrase is written also after the hang-up`() = runTest {
        val world = World(this, recognizer = ClosesAtSilence())
        world.call()
        world.soon("listening") { world.pipeline.phase == PipelinePhase.Listening }
        world.pipeline.pause(forSpeech = true)
        world.callerSays("see you tomorrow")
        world.line.end(CallEndReason.CallerLeft)
        world.pass(5.0)
        assertEquals(1, world.conversations.size)
        world.pipeline.resume(world.settings)
        world.soon("closed") { world.conversations.size == 2 }
        assertEquals(listOf("Dana: see you tomorrow"), world.written)
    }

    /**
     * Its answer never comes: the guess stays. And one that writes the line
     * but never says it is done isn't waited for as long.
     */
    @Test
    fun `a recognizer that never says it is done is not waited for forever`() = runTest {
        for ((afterTheEnd, line, seconds) in listOf(
            Triple(ClosesAtSilence.AfterTheEnd.SaysNothing, "see you…", 8.0),
            Triple(ClosesAtSilence.AfterTheEnd.StaysOpen, "see you tomorrow", 1.5),
        )) {
            val world = World(this, recognizer = ClosesAtSilence(afterTheEnd = afterTheEnd))
            world.call()
            world.callerSays("see you tomorrow")
            hears(world, "see you")
            world.line.end(CallEndReason.CallerLeft)
            world.pass(seconds - 0.1)
            assertEquals(1, world.conversations.size, "$afterTheEnd")
            world.pass(0.3)
            assertEquals(2, world.conversations.size, "$afterTheEnd")
            assertEquals(listOf("Dana: $line"), world.written)
        }
    }

    @Test
    fun `a person who stops captions stops them also during the last words`() = runTest {
        val engine = ClosesAtSilence(lastPass = PrepareGate())
        val world = World(this, recognizer = engine)
        world.pipeline.start(world.settings)
        world.call()
        world.callerSays("see you tomorrow")
        hears(world, "see you")
        world.line.end(CallEndReason.CallerLeft)
        world.soon("told that no more comes") { engine.toldTheEnd == 1 }
        world.pipeline.stop()
        world.pass(0.2)
        assertEquals(2, world.conversations.size)
        world.pass(10.0)
        assertEquals(PipelinePhase.Idle, world.pipeline.phase)
        assertFalse(world.microphone.isCapturing)
        world.pipeline.start(world.settings)
        world.room(0.625f)
        world.soon("the room") { 0.625f in engine.samplesSeen }
    }

    @Test
    fun `a call while captions are put back after the one before leaves them that way too`() = runTest {
        for (before in listOf(PipelinePhase.Listening, PipelinePhase.Idle)) {
            val world = World(this, recognizer = ClosesAtSilence())
            if (before == PipelinePhase.Listening) world.pipeline.start(world.settings)
            world.call("Dana")
            world.soon("listening") { world.pipeline.phase == PipelinePhase.Listening }
            var noaCalled = false
            world.onNextConversation = {
                // Exactly then: they still look paused.
                if (world.conversations.size == 2 && !noaCalled) {
                    noaCalled = true
                    world.call("Noa")
                }
            }
            world.line.end(CallEndReason.CallerLeft)
            world.soon("the second") { world.conversations.size == 3 && world.pipeline.phase == PipelinePhase.Listening }
            assertTrue(world.line.phase.value.isConnected)
            world.callerSays("good evening")
            world.line.end(CallEndReason.CallerLeft)
            world.soon("closed") { world.conversations.size == 4 }
            assertEquals(listOf("Noa : good evening"), world.written)
            world.soon("as before") { world.pipeline.phase == before }
        }
    }

    /**
     * Dana's last words come in while Noa is already connected but not yet
     * captioned, and the half second between two looks passes just then.
     */
    @Test
    fun `the next caller is never shown them`() = runTest {
        val lastPass = PrepareGate()
        val world = World(this, recognizer = ClosesAtSilence(afterTheEnd = ClosesAtSilence.AfterTheEnd.StaysOpen, lastPass = lastPass))
        world.call("Dana")
        world.callerSays("see you tomorrow")
        hears(world, "see you")
        world.pass(1.0)
        assertEquals(listOf("see you"), world.line.heardTexts)
        world.line.end(CallEndReason.CallerLeft)
        world.call("Noa")
        lastPass.open()
        world.soon("the last words") { world.written == listOf("Dana: see you tomorrow") }
        world.pass(1.0)
        assertEquals(listOf("Dana after "), world.conversations, "the second call's captions are held")
        assertEquals(listOf("see you"), world.line.heardTexts)
        assertTrue(world.line.cameTooLate.isEmpty(), "the sharing stops with the call")
        world.callerSays("good evening savta")
        world.soon("the words of the second") { world.line.heardTexts.last() == "good evening" }
        assertTrue(world.line.heardTexts.drop(1).all { "good evening".startsWith(it) }, "only their own words")
    }
}
