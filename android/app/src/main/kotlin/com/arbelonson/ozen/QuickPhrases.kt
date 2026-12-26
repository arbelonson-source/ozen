package com.arbelonson.ozen

import com.arbelonson.ozen.core.AppSettings
import com.arbelonson.ozen.core.UILanguage

object QuickPhrases {
    fun shown(stored: List<String>, language: UILanguage): List<String> = AppSettings.displayedQuickPhrases(stored, language)

    internal fun newEntry(phrase: String, shown: List<String>): String? =
        phrase.trim().takeIf { it.isNotEmpty() && it !in shown }

    fun adding(phrase: String, stored: List<String>, language: UILanguage): List<String> {
        val shown = shown(stored, language)
        val entry = newEntry(phrase, shown) ?: return stored
        return shown + entry
    }

    fun removing(phrase: String, stored: List<String>, language: UILanguage): List<String> = shown(stored, language) - phrase

    fun restoring(phrase: String, at: Int, stored: List<String>, language: UILanguage): List<String> {
        val shown = shown(stored, language)
        if (phrase.isBlank() || phrase in shown) return stored
        return shown.toMutableList().apply { add(at.coerceIn(0, size), phrase) }
    }

    fun moving(phrase: String, by: Int, stored: List<String>, language: UILanguage): List<String> {
        val shown = shown(stored, language)
        val from = shown.indexOf(phrase)
        val to = from + by
        if (from < 0 || to !in shown.indices) return stored
        return shown.toMutableList().apply { add(to, removeAt(from)) }
    }

    fun isDefault(stored: List<String>, language: UILanguage): Boolean = shown(stored, language) == AppSettings.defaultQuickPhrases(language)
}
