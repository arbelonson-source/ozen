package com.arbelonson.ozen.core

import kotlin.concurrent.thread

object StartupResources {
    @Volatile
    var onMainThread: () -> Boolean = { false }

    fun <T> awayFromMain(read: () -> T): T {
        if (!onMainThread()) return read()
        var result: Result<T>? = null
        thread(name = "ozen-resource") { result = runCatching(read) }.join()
        return checkNotNull(result).getOrThrow()
    }

    fun load(appLanguage: UILanguage) {
        TranslationTable.table(appLanguage)
        TranscriptSessionSummary.isGenericLabel("")
        WhisperLanguageLines.lines(appLanguage)
        NumberWordProfile.isCountingWordInAnyLanguage("")
    }
}
