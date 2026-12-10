package com.arbelonson.ozen.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

class PhoneModelLanguageTest {
    private val amharicNote = "Phone models can’t write Amharic well yet. A cloud service that takes Amharic may do better."
    private val hindiNote = "This model can’t write Hindi well yet. For Hindi captions, use your home computer or the cloud."

    private fun model(variant: String) = PhoneModelCatalog.all.first { it.variant == variant }

    @Test
    fun `no phone model is rated as usable for Amharic, and every one says so`() {
        Localization.withLanguage(UILanguage.English) {
            assertEquals(amharicNote, PhoneModelLanguage.everyModelNote(UILanguage.Amharic))
            for (model in PhoneModelCatalog.offered(UILanguage.Amharic)) {
                assertEquals(0, model.quality(UILanguage.Amharic), model.variant)
                assertFalse(PhoneModelLanguage.writes(model.variant, UILanguage.Amharic), model.variant)
                assertEquals(amharicNote, PhoneModelLanguage.note(model.variant, UILanguage.Amharic), model.variant)
            }
        }
    }

    @Test
    fun `Base is not rated as usable for Hindi, and the larger models keep their rating`() {
        Localization.withLanguage(UILanguage.English) {
            assertEquals(0, model("base").quality(UILanguage.Hindi))
            assertEquals(hindiNote, PhoneModelLanguage.note("base", UILanguage.Hindi))
            assertNull(PhoneModelLanguage.everyModelNote(UILanguage.Hindi))
            for (variant in listOf("small", "large-v3-v20240930_626MB")) {
                assertTrue(model(variant).quality(UILanguage.Hindi) > 0, variant)
                assertNull(PhoneModelLanguage.note(variant, UILanguage.Hindi), variant)
            }
        }
    }

    @Test
    fun `Tiny, never measured on Hindi and smaller than Base, is treated like Base`() {
        Localization.withLanguage(UILanguage.English) {
            assertFalse(PhoneModelLanguage.writes("tiny", UILanguage.Hindi))
            assertEquals(hindiNote, PhoneModelLanguage.note("tiny", UILanguage.Hindi))
            assertTrue(PhoneModelLanguage.writes("tiny", UILanguage.English))
        }
    }

    @Test
    fun `the walkthrough's model page doesn't say a model is already chosen for Amharic, and leaves what works to the note above the list`() {
        Localization.withLanguage(UILanguage.English) {
            assertEquals("short", PhoneModelLanguage.modelPageIntro(UILanguage.Amharic, "usual", "short"))
            assertEquals(amharicNote, PhoneModelLanguage.everyModelNote(UILanguage.Amharic))
            for (language in UILanguage.entries - UILanguage.Amharic) {
                assertEquals("usual", PhoneModelLanguage.modelPageIntro(language, "usual", "short"), "$language")
            }
        }
    }

    @Test
    fun `the other languages keep their ratings and get no note`() {
        for (language in UILanguage.entries - listOf(UILanguage.Amharic, UILanguage.Hindi)) {
            assertNull(PhoneModelLanguage.everyModelNote(language), "$language")
            for (model in PhoneModelCatalog.offered(language).filterNot { language == UILanguage.Arabic && it.variant in listOf("tiny", "base") }) {
                assertTrue(model.quality(language) > 0, "$language ${model.variant}")
                assertNull(PhoneModelLanguage.note(model.variant, language), "$language ${model.variant}")
            }
        }
    }

    @Test
    fun `the zero rating does not change which model an Amharic phone gets`() {
        for (speed in listOf(null, 15.0, 40.0, 80.0, 500.0)) {
            assertEquals(
                PhoneModelEstimate.recommend(UILanguage.English, speed, 8_000_000_000),
                PhoneModelEstimate.recommend(UILanguage.Amharic, speed, 8_000_000_000),
                "$speed",
            )
        }
        assertFalse(PhoneModelEstimate.onlyLightModelsFit(UILanguage.Amharic, 500.0, 8_000_000_000))
    }

    @Test
    fun `a model that can't write the language is not offered as a backup, unasked`() {
        val missing = BackupModelStatus.Missing(626)
        val unreachable = EngineUnavailability.Kind.HomeServerUnreachable
        assertFalse(BackupModel.shouldOffer(unreachable, missing, UILanguage.Amharic))
        assertFalse(BackupModel.shouldOfferAfterPairing(missing, UILanguage.Amharic))
        assertFalse(BackupModel.shouldOffer(unreachable, missing, UILanguage.Hindi, "base"))
        assertFalse(BackupModel.shouldOfferAfterPairing(missing, UILanguage.Hindi, "base"))
        assertTrue(BackupModel.shouldOffer(unreachable, missing, UILanguage.Hindi, "small"))
        assertTrue(BackupModel.shouldOfferAfterPairing(missing, UILanguage.Hindi, "small"))
        assertTrue(BackupModel.canStart(missing))
    }

    @Test
    fun `the walkthrough's button calls a model recommended only where it can write the language`() {
        Localization.withLanguage(UILanguage.English) {
            assertEquals("Keep the recommended model", PhoneModelLanguage.keepModelTitle("small", UILanguage.Hindi))
            assertEquals("Let Ozen choose the model", PhoneModelLanguage.keepModelTitle("base", UILanguage.Hindi))
            assertEquals("Let Ozen choose the model", PhoneModelLanguage.keepModelTitle("large-v3-v20240930_626MB", UILanguage.Amharic))
        }
    }

    private val arabicNote = "This model can’t write Arabic well yet. For Arabic captions, use a larger model, your home computer or the cloud."

    @Test
    fun `Base and Tiny are not rated as usable for Arabic, and Small and Turbo keep their rating`() {
        Localization.withLanguage(UILanguage.English) {
            for (variant in listOf("base", "base_q5", "tiny")) {
                assertFalse(PhoneModelLanguage.writes(variant, UILanguage.Arabic), variant)
                assertEquals(arabicNote, PhoneModelLanguage.note(variant, UILanguage.Arabic), variant)
            }
            assertEquals(0, model("base").quality(UILanguage.Arabic))
            assertNull(PhoneModelLanguage.everyModelNote(UILanguage.Arabic))
            assertTrue(PhoneModelLanguage.anyModelWrites(UILanguage.Arabic))
            for (variant in listOf("small", "small_216MB", "large-v3-v20240930_626MB")) {
                assertTrue(PhoneModelLanguage.writes(variant, UILanguage.Arabic), variant)
                assertNull(PhoneModelLanguage.note(variant, UILanguage.Arabic), variant)
            }
            assertTrue(model("small").quality(UILanguage.Arabic) > 0)
            assertEquals("Let Ozen choose the model", PhoneModelLanguage.keepModelTitle("base", UILanguage.Arabic))
            assertEquals("Keep the recommended model", PhoneModelLanguage.keepModelTitle("small", UILanguage.Arabic))
        }
    }

    @Test
    fun `Base keeps its rating in every language but Amharic, Hindi and Arabic`() {
        for (language in UILanguage.entries - listOf(UILanguage.Amharic, UILanguage.Hindi, UILanguage.Arabic)) {
            assertTrue(PhoneModelLanguage.writes("base", language), "$language")
            assertNull(PhoneModelLanguage.note("base", language), "$language")
        }
    }
}
