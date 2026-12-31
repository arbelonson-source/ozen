package com.arbelonson.ozen

import com.arbelonson.ozen.core.KeywordAlert
import com.arbelonson.ozen.core.VocabularyHints
import com.arbelonson.ozen.core.WordFix
import com.arbelonson.ozen.core.WordFixes

class SettingsLists(private val settings: SettingsHolder) {
    class SavedFix(val words: List<String>?, val fixes: List<WordFix>?)

    fun setWords(words: List<String>) = editWords { words }

    fun changeWords(edit: (List<String>) -> List<String>) = editWords(edit)

    fun changeWordFixes(edit: (List<WordFix>) -> List<WordFix>): List<WordFix> {
        var kept = emptyList<WordFix>()
        settings.change {
            it.wordFixes = WordFixes.normalized(edit(it.wordFixes))
            kept = it.wordFixes
        }
        return kept
    }

    fun changeAlerts(edit: (List<KeywordAlert>) -> List<KeywordAlert>) = editAlerts(edit)

    fun renamePerson(from: String, to: String) {
        settings.change { current ->
            current.speakerProfiles = current.speakerProfiles.map { if (it.name == from) it.copy(name = to) else it }
            if (from in current.vocabulary) current.vocabulary = VocabularyHints.normalized(current.vocabulary.map { if (it == from) to else it })
        }
    }

    private fun withHint(word: String, terms: List<String>): List<String> {
        if (terms.size < VocabularyHints.maximumTerms) return listOf(word) + terms
        // A name alert or correction can move a hint up without changing its spelling.
        val saved = VocabularyHints.listedEntry(word, terms) ?: return terms
        return listOf(saved) + terms
    }

    fun addWord(word: String) = editWords { withHint(word, it) }

    fun setWordFixes(fixes: List<WordFix>) = changeWordFixes { fixes }

    fun setAlerts(alerts: List<KeywordAlert>) = editAlerts { alerts }

    fun addAlert(phrase: String): List<KeywordAlert> {
        val id = java.util.UUID.randomUUID()
        return editAlerts { ImportantWords.adding(phrase, it, id) }
    }

    fun saveWordFix(fix: WordFix, everyTime: Boolean): SavedFix {
        val word = fix.written.trim()
        var words: List<String>? = null
        var fixes: List<WordFix>? = null
        settings.change { current ->
            val updated = VocabularyHints.normalized(withHint(word, current.vocabulary))
            if (updated != current.vocabulary) {
                current.vocabulary = updated
                words = updated
            }
            if (everyTime && WordFixes.canAdd(fix, current.wordFixes)) {
                current.wordFixes = WordFixes.normalized(WordFixes.adding(fix, current.wordFixes))
                fixes = current.wordFixes
            }
        }
        return SavedFix(words, fixes)
    }

    private fun editWords(edit: (List<String>) -> List<String>): List<String> {
        var kept = emptyList<String>()
        settings.change {
            it.vocabulary = VocabularyHints.normalized(edit(it.vocabulary))
            kept = it.vocabulary
        }
        return kept
    }

    private fun editAlerts(edit: (List<KeywordAlert>) -> List<KeywordAlert>): List<KeywordAlert> {
        var kept = emptyList<KeywordAlert>()
        settings.change {
            it.keywordAlerts = edit(it.keywordAlerts)
            kept = it.keywordAlerts
        }
        return kept
    }
}
