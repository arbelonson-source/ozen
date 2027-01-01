package com.arbelonson.ozen.core

fun phoneVoiceDestination(): String = tr("הקול נשאר בטלפון הזה", "Voice stays on this phone")

fun voiceDestination(engine: TranscriptionEngineKind, provider: CloudProvider): String = when (engine) {
    TranscriptionEngineKind.WhisperKit, TranscriptionEngineKind.AppleSpeech -> phoneVoiceDestination()
    TranscriptionEngineKind.HomeServer -> tr("הקול עובר למחשב שלכם", "Voice goes to your computer")
    TranscriptionEngineKind.Cloud -> tr("הקול עובר ל־%1", "Voice goes to %1", listOf(provider.displayName))
}
