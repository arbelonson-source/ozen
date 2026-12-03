package com.arbelonson.ozen

import com.arbelonson.ozen.core.KeywordAlert
import com.arbelonson.ozen.core.WordFix
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

class WordsPush(
    private val scope: CoroutineScope,
    private val settings: SettingsHolder,
    private val setVocabulary: suspend (List<String>) -> Unit,
    private val setFixes: suspend (List<WordFix>) -> Unit,
    private val setAlerts: (List<KeywordAlert>) -> Unit = {},
) {
    private val oneAtATime = Mutex()

    fun words() {
        scope.launch { oneAtATime.withLock { setVocabulary(settings.current.value.vocabulary) } }
    }

    fun alerts() {
        scope.launch {
            oneAtATime.withLock {
                setAlerts(settings.current.value.keywordAlerts)
                setVocabulary(settings.current.value.vocabulary)
            }
        }
    }

    fun fixes() {
        scope.launch { oneAtATime.withLock { setFixes(settings.current.value.wordFixes) } }
    }
}
