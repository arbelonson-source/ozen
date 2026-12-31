package com.arbelonson.ozen.core

import kotlin.test.Test
import kotlin.test.assertEquals

class SpokenLanguageOnSkipTest {
    private val italian = listOf("it-IT")

    private fun skip(
        settings: AppSettings = AppSettings.default,
        phone: List<String> = italian,
        picked: Boolean = false,
        past: Boolean = false,
        ranBefore: Boolean = false,
    ) = settings.spokenLanguageOnSkip(phone, pickedByHand = picked, pastTheQuestion = past, ranBefore = ranBefore)

    @Test
    fun `on a phone in none of the app's languages Skip takes the app's language`() {
        assertEquals(UILanguage.English, skip())
        assertEquals(UILanguage.English, skip(phone = listOf("pl-PL", "ja-JP")))
    }

    @Test
    fun `a phone that lists a supported language, or none at all, is left alone`() {
        assertEquals(null, skip(phone = listOf("it-IT", "he-IL")))
        assertEquals(null, skip(phone = listOf("en-US")))
        assertEquals(null, skip(phone = listOf("ru-RU")))
        assertEquals(null, skip(phone = emptyList()))
    }

    @Test
    fun `what the person chose or already saw is kept`() {
        assertEquals(null, skip(picked = true))
        assertEquals(null, skip(past = true))
        assertEquals(null, skip(ranBefore = true))
        assertEquals(null, skip(AppSettings.default.also { it.appLanguage = AppLanguage.Hebrew }))
        assertEquals(null, skip(AppSettings.default.also { it.spokenLanguage = UILanguage.Russian }))
    }
}
