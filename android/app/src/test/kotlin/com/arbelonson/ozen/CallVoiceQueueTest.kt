package com.arbelonson.ozen

import android.media.AudioDeviceInfo
import com.arbelonson.ozen.core.AudioCapturing
import com.arbelonson.ozen.core.AudioInputDescriptor
import com.arbelonson.ozen.core.AudioPermission
import com.arbelonson.ozen.core.CallAudioSwitch
import com.arbelonson.ozen.core.CallSound
import com.arbelonson.ozen.core.CallerVoice
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertSame
import kotlin.test.assertTrue
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.collect
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.withTimeoutOrNull

class CallVoiceQueueTest {
    @Test
    fun `a voice that falls behind drops its oldest sound`() {
        val queue = CallVoiceQueue()
        repeat(10) { queue.add(FloatArray(1_600) { _ -> it / 100f }) }
        val left = generateSequence { queue.take(1) }.toList()
        assertEquals(CallVoiceQueue.LIMIT, left.sumOf { it.size })
        assertEquals((0.09f * Short.MAX_VALUE).toInt().toShort(), left.last()[0])
    }

    @Test
    fun `loud sound is held at full scale and nothing waits forever`() {
        val queue = CallVoiceQueue()
        queue.add(floatArrayOf(3f, -3f, 0f))
        assertContentEquals(shortArrayOf(Short.MAX_VALUE, (-Short.MAX_VALUE).toShort(), 0), queue.take(1))
        assertNull(queue.take(1))
        queue.wake()
        assertNull(queue.take(60_000))
    }

    @Test
    fun `only what a person listens through plays without being asked`() {
        for (type in listOf(AudioDeviceInfo.TYPE_BUILTIN_EARPIECE, AudioDeviceInfo.TYPE_HEARING_AID, AudioDeviceInfo.TYPE_WIRED_HEADSET, AudioDeviceInfo.TYPE_BLUETOOTH_A2DP)) assertTrue(CallVoicePlayer.isPrivate(type))
        for (type in listOf(AudioDeviceInfo.TYPE_BUILTIN_SPEAKER, AudioDeviceInfo.TYPE_HDMI, AudioDeviceInfo.TYPE_BLE_SPEAKER)) assertFalse(CallVoicePlayer.isPrivate(type))
    }

    private val phone = listOf(AudioDeviceInfo.TYPE_BUILTIN_EARPIECE, AudioDeviceInfo.TYPE_BUILTIN_SPEAKER)
    private var outputs = phone
    private var ended = 0

    private fun voice() = CallVoiceChoice({ outputs }) { ended += 1 }.apply { begin() }

    @Test
    fun `the ear sensor works only while the voice is in the earpiece`() {
        val voice = voice()
        assertEquals(CallVoiceWay(isHeard = true, isAtTheEar = true, cancelsEcho = false), voice.way(AudioDeviceInfo.TYPE_BUILTIN_EARPIECE))
        assertEquals(CallVoiceWay(isHeard = true, isAtTheEar = false, cancelsEcho = false), voice.way(AudioDeviceInfo.TYPE_HEARING_AID))
        voice.choose(true)
        assertEquals(CallVoiceWay(isHeard = true, isAtTheEar = false, cancelsEcho = true), voice.way(AudioDeviceInfo.TYPE_BUILTIN_SPEAKER))
    }

    @Test
    fun `while the phone says a reply the caller's voice waits and nothing takes the reply out of the microphone`() {
        for (aloud in listOf(true, false)) {
            val voice = voice().apply { choose(aloud) }
            voice.phoneSpeaks = true
            voice.taken()
            assertEquals(CallVoiceWay.Silent, voice.way(AudioDeviceInfo.TYPE_BUILTIN_EARPIECE))
            voice.phoneSpeaks = false
            assertEquals(aloud, voice.aloud)
            assertTrue(voice.way(AudioDeviceInfo.TYPE_BUILTIN_EARPIECE).isHeard)
        }
    }

    @Test
    fun `nobody chose the loudspeaker, so a phone that plays there anyway is silent`() {
        for (on in listOf(null, AudioDeviceInfo.TYPE_BUILTIN_SPEAKER, AudioDeviceInfo.TYPE_BLE_SPEAKER, AudioDeviceInfo.TYPE_HDMI)) assertEquals(CallVoiceWay.Silent, voice().way(on))
    }

    @Test
    fun `a headset that goes silences the voice at once, and then it plays at the ear or not at all`() {
        outputs = phone + AudioDeviceInfo.TYPE_WIRED_HEADSET
        val voice = voice()
        assertTrue(voice.way(AudioDeviceInfo.TYPE_WIRED_HEADSET).isHeard)
        voice.headsetGoes()
        assertEquals(CallVoiceWay.Silent, voice.way(AudioDeviceInfo.TYPE_WIRED_HEADSET))
        outputs = phone
        voice.outputsChanged()
        assertEquals(CallVoiceWay.Silent, voice.way(AudioDeviceInfo.TYPE_BUILTIN_SPEAKER))
        assertTrue(voice.way(AudioDeviceInfo.TYPE_BUILTIN_EARPIECE).isAtTheEar)
        voice.headsetGoes()
        voice.headsetWent()
        assertTrue(voice.way(AudioDeviceInfo.TYPE_BUILTIN_EARPIECE).isAtTheEar)
    }

    @Test
    fun `only a choice makes the voice loud, and every other change ends that`() {
        val changes = mapOf<String, (CallVoiceChoice) -> Unit>(
            "headphones pulled out" to { it.headsetGoes() },
            "a hearing aid connected" to { outputs = phone + AudioDeviceInfo.TYPE_HEARING_AID; it.outputsChanged() },
            "Bluetooth gone" to { outputs = phone; it.outputsChanged() },
            "another app's sound" to { it.taken() },
            "the next call" to { it.begin() },
        )
        for ((what, change) in changes) {
            outputs = if (what == "Bluetooth gone") phone + AudioDeviceInfo.TYPE_BLUETOOTH_A2DP else phone
            val voice = voice().apply { choose(true) }
            ended = 0
            change(voice)
            assertFalse(voice.aloud, what)
            assertFalse(voice.way(AudioDeviceInfo.TYPE_BUILTIN_SPEAKER).isHeard, what)
            assertEquals(if (what == "the next call") 0 else 1, ended, what)
            voice.choose(true)
            assertTrue(voice.way(AudioDeviceInfo.TYPE_BUILTIN_SPEAKER).isHeard, "$what, and then chosen again")
        }
    }

    @Test
    fun `a call begins the way the family chose, and no voice stays none until the loudspeaker is asked for`() {
        val voice = voice()
        voice.begin(CallerVoice.Aloud)
        assertTrue(voice.aloud && voice.way(AudioDeviceInfo.TYPE_BUILTIN_SPEAKER).isHeard)
        voice.headsetGoes()
        voice.headsetWent()
        assertFalse(voice.aloud || voice.way(AudioDeviceInfo.TYPE_BUILTIN_SPEAKER).isHeard)
        outputs = phone + AudioDeviceInfo.TYPE_HEARING_AID
        voice.begin(CallerVoice.Aloud)
        assertFalse(voice.aloud, "somebody has hearing aids on")
        assertTrue(voice.way(AudioDeviceInfo.TYPE_HEARING_AID).isHeard)
        outputs = phone
        voice.begin(CallerVoice.Off)
        for (on in phone + AudioDeviceInfo.TYPE_HEARING_AID) assertEquals(CallVoiceWay.Silent, voice.way(on))
        voice.outputsChanged()
        assertEquals(CallVoiceWay.Silent, voice.way(AudioDeviceInfo.TYPE_BUILTIN_EARPIECE))
        voice.choose(true)
        assertTrue(voice.way(AudioDeviceInfo.TYPE_BUILTIN_SPEAKER).isHeard)
    }

    @Test
    fun `a list of the same outputs, as the phone gives when asked for changes, ends nothing`() {
        val voice = voice().apply { choose(true) }
        voice.outputsChanged()
        outputs = phone + AudioDeviceInfo.TYPE_HDMI
        voice.outputsChanged()
        assertTrue(voice.aloud)
    }

    @Test
    fun `another app's sound silences the voice until it is over, and it comes back at the ear`() {
        val voice = voice().apply { choose(true) }
        voice.taken()
        assertEquals(CallVoiceWay.Silent, voice.way(AudioDeviceInfo.TYPE_BUILTIN_EARPIECE))
        voice.isTaken = false
        assertTrue(voice.way(AudioDeviceInfo.TYPE_BUILTIN_EARPIECE).isAtTheEar)
        assertEquals(CallVoiceWay.Silent, voice.way(AudioDeviceInfo.TYPE_BUILTIN_SPEAKER))
    }

    @Test
    fun `the screen is given back once, when the voice leaves the earpiece`() {
        val did = mutableListOf<String>()
        val ear = ScreenOffAtTheEar(object : TimedLock {
            override fun acquire(timeoutMillis: Long) { did += "off near an ear" }

            override fun release() { did += "on" }
        })
        listOf(false, true, true, false, false).forEach(ear::set)
        assertEquals(listOf("off near an ear", "on"), did)
        listOf(true, false).forEach(ScreenOffAtTheEar(null)::set)
    }

    private class Microphone(val sound: Flow<FloatArray>) : AudioCapturing {
        override val availableInputs = emptyList<AudioInputDescriptor>()
        override val selectedInputUID: String? = null
        override val inputLevel = 0f
        override var onInputsChanged: (() -> Unit)? = null
        override var onCaptureLost: (() -> Unit)? = null
        override suspend fun requestPermission() = AudioPermission.Granted
        override suspend fun prepareSession(preferredInputUID: String?) = Unit
        override fun startCapture() = sound
        override fun stopCapture() = Unit
        override fun selectInput(uid: String) = Unit
        override fun refreshInputs() = Unit
    }

    @Test
    fun `with no call the microphone's own sound comes through untouched and nothing is played`() {
        val sound = flowOf(floatArrayOf(1f))
        assertSame(sound, CallerVoiceTap(CallAudioSwitch(Microphone(sound))) { error("played the room") }.startCapture())
    }

    @Test
    fun `in a call only the caller is played`() = runTest {
        val room = flow { repeat(20) { emit(FloatArray(1_600) { 0.5f }); delay(100) } }
        val capture = CallAudioSwitch(Microphone(room))
        val call = CallSound()
        repeat(5) { call.hear(FloatArray(1_600) { 0.25f }) }
        capture.enter(call, backgroundScope)
        val played = mutableListOf<Float>()
        withTimeoutOrNull(3_000) { CallerVoiceTap(capture) { played += it.toList() }.startCapture().collect() }
        assertEquals(8_000, played.count { it == 0.25f })
        assertFalse(0.5f in played)
    }
}
