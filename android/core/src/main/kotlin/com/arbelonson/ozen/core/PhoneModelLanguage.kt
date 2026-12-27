package com.arbelonson.ozen.core

object PhoneModelLanguage {
    fun anyModelWrites(language: UILanguage): Boolean = language != UILanguage.Amharic

    fun writes(variant: String, language: UILanguage): Boolean =
        anyModelWrites(language) &&
            !(language == UILanguage.Hindi && variant.takeWhile { it.isLetter() } in LIGHT_FAMILIES) &&
            !(language == UILanguage.Arabic && variant.takeWhile { it.isLetter() } in setOf("tiny", "base"))

    private val LIGHT_FAMILIES = setOf("tiny", "base", "small")

    fun everyModelNote(language: UILanguage): String? =
        if (anyModelWrites(language)) {
            null
        } else {
            tr(
                "המודלים שבטלפון עדיין לא כותבים אמהרית כמו שצריך. שירות ענן שתומך באמהרית עשוי להצליח יותר.",
                "Phone models can’t write Amharic well yet. A cloud service that takes Amharic may do better.",
            )
        }

    fun modelPageIntro(language: UILanguage, usual: String, withoutModels: String): String = if (anyModelWrites(language)) usual else withoutModels

    fun keepModelTitle(variant: String, language: UILanguage): String =
        if (writes(variant, language)) {
            tr("להישאר עם המודל המומלץ", "Keep the recommended model")
        } else {
            tr("לתת לאוזן לבחור את המודל", "Let Ozen choose the model")
        }

    fun note(variant: String, language: UILanguage): String? =
        if (writes(variant, language)) {
            null
        } else {
            everyModelNote(language) ?: if (language == UILanguage.Arabic) arabicNote() else tr(
                "המודל הזה עדיין לא כותב הינדית כמו שצריך. לכתוביות בהינדית כדאי להשתמש במחשב בבית או בענן.",
                "This model can’t write Hindi well yet. For Hindi captions, use your home computer or the cloud.",
            )
        }

    private fun arabicNote(): String = tr(
        "המודל הזה עדיין לא כותב ערבית כמו שצריך. לכתוביות בערבית כדאי להשתמש במודל גדול יותר, במחשב בבית או בענן.",
        "This model can’t write Arabic well yet. For Arabic captions, use a larger model, your home computer or the cloud.",
    )
}
