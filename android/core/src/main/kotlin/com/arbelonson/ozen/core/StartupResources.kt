package com.arbelonson.ozen.core

import kotlin.concurrent.thread

object StartupResources {
    @Volatile
    var onMainThread: () -> Boolean = { false }

    @Volatile
    var onMainThreadWaited: ((Long) -> Unit)? = null

    fun <T> awayFromMain(read: () -> T): T {
        if (!onMainThread()) return read()
        var result: Result<T>? = null
        val from = System.nanoTime()
        thread(name = "ozen-resource") { result = runCatching(read) }.join()
        onMainThreadWaited?.invoke(System.nanoTime() - from)
        return checkNotNull(result).getOrThrow()
    }

    fun load(appLanguage: UILanguage) {
        TranslationTable.table(appLanguage)
        TranscriptSessionSummary.isGenericLabel("")
        WhisperLanguageLines.lines(appLanguage)
        NumberWordProfile.isCountingWordInAnyLanguage("")
    }
}
