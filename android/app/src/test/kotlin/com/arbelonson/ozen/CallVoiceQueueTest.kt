package com.arbelonson.ozen

import android.media.AudioDeviceInfo
import com.arbelonson.ozen.core.AudioCapturing
import com.arbelonson.ozen.core.AudioInputDescriptor
import com.arbelonson.ozen.core.AudioPermission
import com.arbelonson.ozen.core.CallAudioSwitch
import com.arbelonson.ozen.core.CallSound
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

    @Test
    fun `the ear sensor works only while the voice is in the earpiece`() {
        val phone = listOf(AudioDeviceInfo.TYPE_BUILTIN_EARPIECE, AudioDeviceInfo.TYPE_BUILTIN_SPEAKER)
        assertEquals(CallVoiceWay(isHeard = true, isAtTheEar = true, cancelsEcho = false), CallVoiceWay.of(phone, aloud = false, phoneSpeaks = false))
        assertEquals(CallVoiceWay(isHeard = true, isAtTheEar = false, cancelsEcho = false), CallVoiceWay.of(phone + AudioDeviceInfo.TYPE_HEARING_AID, aloud = false, phoneSpeaks = false))
        assertEquals(CallVoiceWay(isHeard = true, isAtTheEar = false, cancelsEcho = true), CallVoiceWay.of(phone, aloud = true, phoneSpeaks = false))
        assertEquals(CallVoiceWay.Silent, CallVoiceWay.of(listOf(AudioDeviceInfo.TYPE_BUILTIN_SPEAKER), aloud = false, phoneSpeaks = false))
    }

    @Test
    fun `while the phone says a reply the caller's voice waits and nothing takes the reply out of the microphone`() {
        val phone = listOf(AudioDeviceInfo.TYPE_BUILTIN_EARPIECE, AudioDeviceInfo.TYPE_BUILTIN_SPEAKER)
        for (aloud in listOf(true, false)) assertEquals(CallVoiceWay.Silent, CallVoiceWay.of(phone, aloud, phoneSpeaks = true))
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
