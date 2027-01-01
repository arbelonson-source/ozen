package com.arbelonson.ozen.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class VoiceDestinationTest {
    @Test
    fun namesOnlyTheServiceThatReceivesTheVoice() = Localization.withLanguage(UILanguage.English) {
        for (provider in CloudProvider.entries) {
            assertTrue(voiceDestination(TranscriptionEngineKind.Cloud, provider).contains(provider.displayName))
            assertEquals("Voice stays on this phone", voiceDestination(TranscriptionEngineKind.WhisperKit, provider))
            assertEquals("Voice stays on this phone", voiceDestination(TranscriptionEngineKind.AppleSpeech, provider))
            assertEquals("Voice goes to your computer", voiceDestination(TranscriptionEngineKind.HomeServer, provider))
        }
    }
}
