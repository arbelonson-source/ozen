package com.arbelonson.ozen.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class PhoneSoundListeningInCallTest {
    @Test
    fun `in a call the microphone chosen before is heard, and the phone's sound again after it`() {
        val sound = PhoneSoundListening()
        assertEquals("usb", sound.microphone("usb"))
        sound.begin("usb")
        assertTrue(sound.heard && !sound.heedsMicrophoneSilence)
        sound.microphoneOnly = true
        assertTrue(sound.active && sound.heedsMicrophoneSilence)
        assertFalse(sound.heard)
        assertEquals("usb", sound.microphone(PhoneSound.UID))
        sound.microphoneOnly = false
        assertTrue(sound.heard)
        assertEquals("usb", sound.leave())
    }
}
