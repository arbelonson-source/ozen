package com.arbelonson.ozen.core

object StartupResources {
    fun load(appLanguage: UILanguage) {
        TranslationTable.table(appLanguage)
        TranscriptSessionSummary.isGenericLabel("")
        WhisperLanguageLines.lines(appLanguage)
        NumberWordProfile.isCountingWordInAnyLanguage("")
    }
}
