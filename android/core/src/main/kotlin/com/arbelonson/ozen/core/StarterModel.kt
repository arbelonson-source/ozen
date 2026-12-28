package com.arbelonson.ozen.core

object StarterModel {
    const val BASE_FILE = "ggml-base-q5_1.bin"

    private val LANGUAGES = setOf(
        UILanguage.English, UILanguage.Spanish, UILanguage.Portuguese, UILanguage.German,
        UILanguage.French, UILanguage.Russian, UILanguage.ChineseSimplified,
    )

    fun settingsFor(chosen: AppSettings): AppSettings? {
        if (chosen.engine != TranscriptionEngineKind.WhisperKit) return null
        if (chosen.spokenLanguage !in LANGUAGES || chosen.phoneModel.file == BASE_FILE) return null
        val base = PhoneModelCatalog.byFile(BASE_FILE) ?: return null
        if (!PhoneModelLanguage.writes(base.variant, chosen.spokenLanguage)) return null
        return chosen.copy().apply {
            phoneModelFile = base.file
            whisperModelVariant = base.variant
        }
    }

    fun resumeSettings(chosen: AppSettings, modelReady: Boolean): BuiltInWhileWaiting.Resume {
        val starter = if (modelReady) null else settingsFor(chosen)
        return if (starter == null) BuiltInWhileWaiting.Resume(chosen, keepsBuiltIn = false) else BuiltInWhileWaiting.Resume(starter, keepsBuiltIn = true)
    }

    fun wasOnlyCutOff(why: EngineUnavailability?): Boolean =
        why?.connectionLost == true && (why.kind == EngineUnavailability.Kind.ModelDownloadFailed ||
            why.kind == EngineUnavailability.Kind.WaitingForWiFi)

    fun waitsForConnection(why: EngineUnavailability?, canDownloadNow: Boolean): Boolean =
        why?.kind == EngineUnavailability.Kind.WaitingForWiFi || (wasOnlyCutOff(why) && !canDownloadNow)

    fun chosenIsFurtherAlong(chosenLeftMegabytes: Int, starterLeftMegabytes: Int?): Boolean =
        chosenLeftMegabytes > 0 && chosenLeftMegabytes <= (starterLeftMegabytes ?: 0)
}
