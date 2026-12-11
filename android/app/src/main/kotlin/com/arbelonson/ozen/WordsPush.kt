package com.arbelonson.ozen

import com.arbelonson.ozen.core.KeywordAlert
import com.arbelonson.ozen.core.WordFix
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withTimeoutOrNull

class WordsPush(
    private val scope: CoroutineScope,
    private val settings: SettingsHolder,
    private val setVocabulary: suspend (List<String>) -> Unit,
    private val setFixes: suspend (List<WordFix>) -> Unit,
    private val setAlerts: (List<KeywordAlert>) -> Unit = {},
    private val sendLimitMillis: Long = 10_000,
) {
    private val oneVocabularyAtATime = Mutex()
    private val oneStateChangeAtATime = Mutex()

    fun words() {
        scope.launch { pushVocabulary() }
    }

    fun alerts() {
        scope.launch {
            oneStateChangeAtATime.withLock { setAlerts(settings.current.value.keywordAlerts) }
            pushVocabulary()
        }
    }

    fun fixes() {
        scope.launch { oneStateChangeAtATime.withLock { setFixes(settings.current.value.wordFixes) } }
    }

    private suspend fun pushVocabulary() {
        oneVocabularyAtATime.withLock { withTimeoutOrNull(sendLimitMillis) { setVocabulary(settings.current.value.vocabulary) } }
    }
}
