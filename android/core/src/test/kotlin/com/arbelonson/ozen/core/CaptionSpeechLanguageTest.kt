package com.arbelonson.ozen.core

import kotlin.test.Test
import kotlin.test.assertEquals

class CaptionSpeechLanguageTest {
    @Test
    fun hebrewLettersAreHebrewWhateverTheSettingSays() {
        assertEquals("he", CaptionSpeechLanguage.bcp47("שלום מה נשמע", "en"))
        assertEquals("he", CaptionSpeechLanguage.bcp47("hello שלום", "en"))
    }

    @Test
    fun aLatinOnlyLineUnderAHebrewSettingIsEnglish() {
        assertEquals("en", CaptionSpeechLanguage.bcp47("hello", "he"))
    }

    @Test
    fun aLineWithNoLettersFollowsTheSetting() {
        assertEquals("he", CaptionSpeechLanguage.bcp47("12:30", "he"))
        assertEquals("fr", CaptionSpeechLanguage.bcp47("", "fr"))
    }

    @Test
    fun aLatinLineUnderALatinScriptSettingKeepsTheSettingFullTagsIncluded() {
        assertEquals("fr", CaptionSpeechLanguage.bcp47("Bonjour", "fr"))
        assertEquals("pt-BR", CaptionSpeechLanguage.bcp47("Olá, tudo bem", "pt-BR"))
    }

    @Test
    fun aLatinOnlyLineUnderAnAmharicSettingIsEnglish() {
        assertEquals("en", CaptionSpeechLanguage.bcp47("hello", "am"))
        assertEquals("en", CaptionSpeechLanguage.bcp47("hello", "am-ET"))
    }

    @Test
    fun aTimeKeepsTheConversationVoiceAndABrandNameInHebrewTextIsHebrew() {
        assertEquals("he", CaptionSpeechLanguage.bcp47("10:30", "he"))
        assertEquals("he", CaptionSpeechLanguage.bcp47("ב-Zoom", "he"))
        assertEquals(CaptionSpeechLanguage.bcp47("Zoom", "he-IL"), CaptionSpeechLanguage.bcp47("Zoom", "he"))
        assertEquals("en", CaptionSpeechLanguage.bcp47("Zoom", "he"))
    }

    @Test
    fun otherNonLatinSettingsReadLatinLinesInEnglishAndOwnScriptLinesInTheSetting() {
        assertEquals("en", CaptionSpeechLanguage.bcp47("hello", "ar"))
        assertEquals("en", CaptionSpeechLanguage.bcp47("hello", "ru"))
        assertEquals("ru", CaptionSpeechLanguage.bcp47("привет", "ru"))
        assertEquals("ar", CaptionSpeechLanguage.bcp47("مرحبا", "ar"))
        assertEquals("ru", CaptionSpeechLanguage.bcp47("привет Zoom", "ru"))
        assertEquals("en", CaptionSpeechLanguage.bcp47("hello", " "))
    }

    @Test
    fun theSamePhoneVoiceIsOneWithTheSameLanguageWhateverTheRegion() {
        assertEquals(true, CaptionSpeechLanguage.sameVoice("pt-BR", "pt-PT"))
        assertEquals(true, CaptionSpeechLanguage.sameVoice("he", "iw-IL"))
        assertEquals(true, CaptionSpeechLanguage.sameVoice("en", "en_US"))
        assertEquals(false, CaptionSpeechLanguage.sameVoice("he", "en-US"))
    }

    @Test
    fun theTwoChineseScriptsAreNotTheSameVoice() {
        assertEquals(false, CaptionSpeechLanguage.sameVoice("zh-Hant", "zh-Hans-CN"))
        assertEquals(false, CaptionSpeechLanguage.sameVoice("zh-Hans", "zh-Hant-TW"))
        assertEquals(false, CaptionSpeechLanguage.sameVoice("zh-Hant", "zh-CN"))
        assertEquals(false, CaptionSpeechLanguage.sameVoice("zh-TW", "zh-Hans-CN"))
        assertEquals(true, CaptionSpeechLanguage.sameVoice("zh-Hans", "zh-Hans-CN"))
        assertEquals(true, CaptionSpeechLanguage.sameVoice("zh-Hant", "zh-TW"))
        assertEquals(true, CaptionSpeechLanguage.sameVoice("zh", "zh-Hans-CN"))
        assertEquals(true, CaptionSpeechLanguage.sameVoice("sr-Latn", "sr-Latn-RS"))
        assertEquals(false, CaptionSpeechLanguage.sameVoice("sr-Latn", "sr-Cyrl-RS"))
    }

    @Test
    fun simplifiedChineseCaptionsAreTaggedHansAndTraditionalPhonesGetTheTag() {
        assertEquals("zh-Hans", CaptionSpeechLanguage.bcp47("你好", "zh"))
        assertEquals("zh-CN", CaptionSpeechLanguage.bcp47("你好", "zh-CN"))
        assertEquals("zh-Hant", CaptionSpeechLanguage.bcp47("你好", "zh-Hant"))
        assertEquals("en", CaptionSpeechLanguage.bcp47("hello", "zh"))
        assertEquals(false, CaptionSpeechLanguage.sameVoice(CaptionSpeechLanguage.bcp47("你好", "zh"), "zh-Hant-TW"))
        assertEquals(true, CaptionSpeechLanguage.sameVoice(CaptionSpeechLanguage.bcp47("你好", "zh"), "zh-CN"))
        assertEquals(false, CaptionSpeechLanguage.sameVoice("zh", "zh-Hant-TW"))
    }

    @Test
    fun aLineInAnotherScriptGetsThatScriptsVoiceWhateverTheSettingIs() {
        assertEquals("ar", CaptionSpeechLanguage.bcp47("مرحبا بك", "en"))
        assertEquals("fa", CaptionSpeechLanguage.bcp47("مرحبا بك", "fa"))
        assertEquals("am", CaptionSpeechLanguage.bcp47("ሰላም ለዓለም", "en"))
        assertEquals("hi", CaptionSpeechLanguage.bcp47("नमस्ते दुनिया", "en"))
        assertEquals("zh-Hans", CaptionSpeechLanguage.bcp47("你好世界", "en"))
        assertEquals("zh-CN", CaptionSpeechLanguage.bcp47("你好世界", "zh-CN"))
        assertEquals("ru", CaptionSpeechLanguage.bcp47("привет мир", "en"))
        assertEquals("uk", CaptionSpeechLanguage.bcp47("привіт світ", "uk"))
        assertEquals("ru", CaptionSpeechLanguage.bcp47("привет Zoom", "fr"))
        assertEquals("he", CaptionSpeechLanguage.bcp47("שלום مرحبا", "ar"))
        assertEquals("ar", CaptionSpeechLanguage.bcp47("12:30 مرحبا", "he"))
    }

    @Test
    fun aCyrillicLineWithAUkrainianOnlyLetterGetsUkrainianUnderAnotherSetting() {
        assertEquals("uk", CaptionSpeechLanguage.bcp47("привіт світ", "en"))
        assertEquals("uk", CaptionSpeechLanguage.bcp47("Їжак і Ґанок", "fr"))
        assertEquals("ru", CaptionSpeechLanguage.bcp47("Європа", "ru"))
        assertEquals("uk", CaptionSpeechLanguage.bcp47("привет мир", "uk"))
        assertEquals("ru", CaptionSpeechLanguage.bcp47("привет мир", "en"))
    }

    @Test
    fun japaneseWithKanaIsNotChinese() {
        assertEquals("ja", CaptionSpeechLanguage.bcp47("今日は晴れです", "en"))
        assertEquals("ja", CaptionSpeechLanguage.bcp47("今日は晴れです", "zh"))
        assertEquals("ja", CaptionSpeechLanguage.bcp47("今日は晴れです", "ja"))
        assertEquals("zh-Hans", CaptionSpeechLanguage.bcp47("你好世界", "en"))
    }

    @Test
    fun koreanWithHanjaStaysKorean() {
        assertEquals("ko", CaptionSpeechLanguage.bcp47("韓國 한국", "ko"))
        assertEquals("ko", CaptionSpeechLanguage.bcp47("韓國 한국", "en"))
        assertEquals("ko", CaptionSpeechLanguage.bcp47("韓國", "ko"))
        assertEquals("zh-Hans", CaptionSpeechLanguage.bcp47("韓國", "en"))
    }
}
