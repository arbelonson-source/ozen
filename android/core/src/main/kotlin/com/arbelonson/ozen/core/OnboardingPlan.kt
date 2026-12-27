package com.arbelonson.ozen.core

enum class OnboardingPage { Welcome, HowItWorks, Language, Model, Microphone, Name, Ready }

enum class OnboardingReadiness { MicrophoneDenied, Pending, Ready }

object OnboardingPlan {
    fun pages(engine: TranscriptionEngineKind): List<OnboardingPage> =
        OnboardingPage.entries.filter { it != OnboardingPage.Model || usesPhoneModel(engine) }

    fun runsPhoneTest(engine: TranscriptionEngineKind): Boolean = usesPhoneModel(engine)

    fun showsDownloadNote(engine: TranscriptionEngineKind, modelFile: String, installed: Set<String>): Boolean =
        engine.firstRunNote == FirstRunNote.ModelDownload && modelFile !in installed

    fun readiness(microphone: Boolean?, needsDownload: Boolean, checking: Boolean): OnboardingReadiness = when {
        microphone == false -> OnboardingReadiness.MicrophoneDenied
        microphone == null || needsDownload || checking -> OnboardingReadiness.Pending
        else -> OnboardingReadiness.Ready
    }

    private fun usesPhoneModel(engine: TranscriptionEngineKind): Boolean = engine == TranscriptionEngineKind.WhisperKit
}
