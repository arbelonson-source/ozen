package com.arbelonson.ozen.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNotSame
import kotlin.test.assertNull
import kotlin.test.assertTrue

class StarterModelTest {
    private val baseFile = "ggml-base-q5_1.bin"

    private fun chosen(language: UILanguage, file: String? = null, engine: TranscriptionEngineKind = TranscriptionEngineKind.WhisperKit) =
        AppSettings.default.apply {
            this.engine = engine
            spokenLanguage = language
            phoneModelFile = file
        }

    @Test
    fun `the languages Base writes well get the starter, with the Base model and nothing else changed`() {
        val languages = listOf(
            UILanguage.English, UILanguage.Spanish, UILanguage.Portuguese, UILanguage.German,
            UILanguage.French, UILanguage.Russian, UILanguage.ChineseSimplified,
        )
        for (language in languages) {
            val mine = chosen(language).apply { allowCellularModelDownload = true; vocabulary = listOf("Ozen") }
            val starter = assertNotNull(StarterModel.settingsFor(mine), "$language")
            assertEquals(TranscriptionEngineKind.WhisperKit, starter.engine, "$language")
            assertEquals(baseFile, starter.phoneModel.file, "$language")
            assertEquals("base", starter.whisperModelVariant, "$language")
            assertEquals(language, starter.spokenLanguage, "$language")
            assertTrue(starter.allowCellularModelDownload, "$language")
            assertEquals(listOf("Ozen"), starter.vocabulary, "$language")
            assertNotSame(mine, starter, "$language")
        }
    }

    @Test
    fun `Hebrew, Arabic, Hindi, Amharic and Ukrainian keep the download first`() {
        for (language in listOf(UILanguage.Hebrew, UILanguage.Arabic, UILanguage.Hindi, UILanguage.Amharic, UILanguage.Ukrainian)) {
            assertNull(StarterModel.settingsFor(chosen(language)), "$language")
        }
    }

    @Test
    fun `a chosen model that is Base itself needs no starter`() {
        assertNull(StarterModel.settingsFor(chosen(UILanguage.English, baseFile)))
    }

    @Test
    fun `the other models get the starter, whichever is chosen`() {
        for (model in PhoneModelCatalog.offered(UILanguage.English).filter { it.file != baseFile }) {
            assertNotNull(StarterModel.settingsFor(chosen(UILanguage.English, model.file)), model.file)
        }
    }

    @Test
    fun `only the phone's own model has a starter`() {
        for (engine in listOf(TranscriptionEngineKind.AppleSpeech, TranscriptionEngineKind.HomeServer, TranscriptionEngineKind.Cloud)) {
            assertNull(StarterModel.settingsFor(chosen(UILanguage.English, engine = engine)), "$engine")
        }
    }

    @Test
    fun `the starter's settings are a copy, so the chosen ones stay as they were`() {
        val mine = chosen(UILanguage.English, "ggml-small-q5_1.bin")
        StarterModel.settingsFor(mine)
        assertEquals("ggml-small-q5_1.bin", mine.phoneModelFile)
        assertEquals(PhoneModelCatalog.byFile("ggml-small-q5_1.bin")!!.variant, mine.phoneModel.variant)
    }
}
