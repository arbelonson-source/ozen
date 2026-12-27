package com.arbelonson.ozen.core

import java.util.UUID

class SilencePhraseGuard(
    phrases: Set<String> = WhisperResultFilter.defaultAmbiguousHallucinations,
    private val dropped: DroppedLines = DroppedLines.shared,
) {
    private val phrases: List<List<String>> = phrases
        .map { wordsOf(it) }
        .filter { it.isNotEmpty() }
        .sortedByDescending { it.size }
    private var lastPhraseAt: Double? = null
    private var shownPhraseLine: UUID? = null
    private var waitingForVoice: UUID? = null

    private var listedTags: Set<String> = emptySet()

    fun setListedWords(words: List<String>) {
        listedTags = soundTags intersect words.map { WhisperResultFilter.normalize(it) }.toSet()
    }

    fun admits(token: TranscriptToken, time: Double, hasPreview: Boolean = false): Boolean {
        val reason = rejection(token, time) ?: return true
        if (token.isFinal && !hasPreview) dropped.add(listOf(reason))
        return false
    }

    private fun rejection(token: TranscriptToken, time: Double): DropReason? {
        val words = Words(token.text)
        if (!words.has(0)) return null
        val matched = phrases(words)
        if (matched == null || matched.map { it in soundTags }.toSet().size != 1 || namesSomeone(matched, token.text)) {
            lastPhraseAt = null
            shownPhraseLine = null
            waitingForVoice = null
            return null
        }
        val plausible = matched.size == 1 || isVoicedRepeat(matched, token.voicedChunks)
        if (token.utteranceID == shownPhraseLine && plausible) {
            lastPhraseAt = time
            return null
        }
        val stillThisLine = token.utteranceID == waitingForVoice
        val cameBack = !stillThisLine && (lastPhraseAt?.let { time - it < QUIET_SECONDS } ?: false)
        lastPhraseAt = time
        if (cameBack) {
            waitingForVoice = null
            return DropReason.CameBack
        }
        if (!plausible) {
            waitingForVoice = token.utteranceID
            return DropReason.UnsurePhrase
        }
        waitingForVoice = null
        shownPhraseLine = token.utteranceID
        return null
    }

    private fun namesSomeone(matched: List<String>, text: String): Boolean =
        listedTags.isNotEmpty() && matched.all { it in listedTags } && !WhisperResultFilter.isBracketed(text.trim())

    private fun phrases(words: Words): List<String>? {
        var index = 0
        val matched = ArrayList<String>()
        while (words.has(index)) {
            val phrase = phrases.firstOrNull { startsWith(words, index, it) } ?: return null
            index += phrase.size
            matched.add(phrase.joinToString(" "))
        }
        return matched
    }

    private fun startsWith(words: Words, from: Int, phrase: List<String>): Boolean {
        for (offset in phrase.indices) {
            if (!words.has(from + offset) || words[from + offset] != phrase[offset]) return false
        }
        return true
    }

    private class Words(text: String) {
        private val source = WhisperResultFilter.normalizedWords(text)
        private val read = ArrayList<String>()

        fun has(index: Int): Boolean {
            while (read.size <= index && source.hasNext()) read.add(source.next())
            return index < read.size
        }

        operator fun get(index: Int): String = read[index]
    }

    companion object {
        const val QUIET_SECONDS: Double = 15.0
        const val MINIMUM_VOICED_CHUNKS_PER_PHRASE: Int = 2

        private val soundTags: Set<String> =
            setOf("מוזיקה", "שירה", "צחוק").map { WhisperResultFilter.normalize(it) }.toSet()

        private fun isVoicedRepeat(matched: List<String>, voicedChunks: Int?): Boolean {
            if (voicedChunks == null || matched.first() in soundTags) return false
            if (matched.map { it.substringBefore(' ') }.toSet().size != 1) return false
            return voicedChunks >= MINIMUM_VOICED_CHUNKS_PER_PHRASE * matched.size
        }

        private fun wordsOf(text: String): List<String> =
            WhisperResultFilter.normalize(text).split(" ").filter { it.isNotEmpty() }
    }
}
