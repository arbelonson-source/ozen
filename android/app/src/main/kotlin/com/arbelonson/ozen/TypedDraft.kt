package com.arbelonson.ozen

internal object TypedDraft {
    fun call(before: String, after: String, typedIn: String?, now: String?): String? = when {
        after.isBlank() -> null
        letters(after) == letters(before) -> typedIn
        else -> now
    }

    fun isReturn(before: String, after: String): Boolean {
        if (after.length != before.length + 1) return false
        val at = before.commonPrefixWith(after).length
        return after.indices.any { it <= at && after[it] == '\n' && after.removeRange(it, it + 1) == before }
    }

    private fun letters(text: String) = text.filterNot(Char::isWhitespace)
}
