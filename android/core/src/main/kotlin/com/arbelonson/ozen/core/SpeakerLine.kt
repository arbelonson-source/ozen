package com.arbelonson.ozen.core

object SpeakerLine {
    data class Parts(val mark: String, val name: String, val text: String)

    fun joined(name: String?, text: String): String = parts(name, text).let { it.mark + it.name + it.text }

    fun parts(name: String?, text: String): Parts {
        if (name.isNullOrEmpty()) return Parts("", "", text)
        val rightToLeftMark = TextDirection.RIGHT_TO_LEFT_MARK
        val leftToRightMark = TextDirection.LEFT_TO_RIGHT_MARK
        val lead = if (text.startsWith(rightToLeftMark)) rightToLeftMark else ""
        val body = text.removePrefix(lead)
        val rightToLeft = if (lead.isEmpty()) direction(body) else true
        if (rightToLeft == null) return Parts(lead, "$name: ", body)
        val letters = name.codePoints().toArray().filter { Character.isAlphabetic(it) }
        val foreign = letters.any { TextDirection.isRightToLeftLetter(it) != rightToLeft }
        val mixed = foreign && letters.any { TextDirection.isRightToLeftLetter(it) == rightToLeft }
        val loose = name.codePoints().anyMatch { !Character.isAlphabetic(it) && !Character.isWhitespace(it) && !Character.isSpaceChar(it) && Character.getType(it) != Character.NON_SPACING_MARK.toInt() }
        val isolated = foreign && (mixed || loose)
        val shown = if (isolated) "⁨$name⁩" else name
        val opens = firstLetterReadsRightToLeft(name + body)
        val mark = if (isolated || (opens != null && opens != rightToLeft)) (if (rightToLeft) rightToLeftMark else leftToRightMark) else lead
        return Parts(mark, "$shown: ", body)
    }

    private fun direction(text: String): Boolean? = when {
        TextDirection.containsRightToLeftLetter(text) -> true
        text.codePoints().anyMatch { Character.isAlphabetic(it) } -> false
        else -> null
    }

    private fun firstLetterReadsRightToLeft(text: String): Boolean? =
        text.codePoints().toArray().firstOrNull { Character.isAlphabetic(it) }?.let { TextDirection.isRightToLeftLetter(it) }
}
