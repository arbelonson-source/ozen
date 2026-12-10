package com.arbelonson.ozen.core

data class MeasuredModel(val language: UILanguage, val model: String, val wordsWrong: Double, val source: String)

class MeasuredAccuracy(val entries: List<MeasuredModel>) {
    fun wordsWrong(variant: String, language: UILanguage): Double? =
        entries.firstOrNull { it.language == language && it.model == family(variant) }?.wordsWrong

    fun <T> best(todaysOrder: List<T>, language: UILanguage, variant: (T) -> String): T? {
        val first = todaysOrder.firstOrNull() ?: return null
        if (wordsWrong(variant(first), language) == null) return first
        val measured = todaysOrder.mapNotNull { model -> wordsWrong(variant(model), language)?.let { model to it } }
        val limit = measured.minOf { it.second } + SAME_WITHIN_POINTS
        return measured.first { it.second <= limit }.first
    }

    companion object {
        const val SAME_WITHIN_POINTS = 1.0

        fun family(variant: String): String = when {
            variant.startsWith("ozen-") -> "ozen-hebrew"
            variant.startsWith("ivrit-") -> "ivrit-hebrew"
            variant.startsWith("large-v3-v20240930") -> "turbo"
            variant == "small" || variant.startsWith("small_") -> "small"
            else -> variant
        }

        private const val LANGUAGES_DOC = "docs/android-wer-fleurs-languages.md"
        private const val HEBREW_DOC = "docs/android-wer-fleurs.md"

        val phones = MeasuredAccuracy(
            listOf(
                MeasuredModel(UILanguage.Arabic, "turbo", 17.1, LANGUAGES_DOC),
                MeasuredModel(UILanguage.Arabic, "small", 28.3, LANGUAGES_DOC),
                MeasuredModel(UILanguage.Arabic, "base", 51.9, LANGUAGES_DOC),
                MeasuredModel(UILanguage.Hindi, "turbo", 50.4, LANGUAGES_DOC),
                MeasuredModel(UILanguage.Hindi, "small", 79.3, LANGUAGES_DOC),
                MeasuredModel(UILanguage.Hindi, "base", 103.6, LANGUAGES_DOC),
                MeasuredModel(UILanguage.Hebrew, "ozen-hebrew", 22.8, HEBREW_DOC),
                MeasuredModel(UILanguage.Hebrew, "ivrit-hebrew", 22.4, HEBREW_DOC),
                MeasuredModel(UILanguage.Hebrew, "small", 56.2, HEBREW_DOC),
            ),
        )
    }
}
