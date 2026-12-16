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
    fun `Base and Small are not rated as usable for Hindi, and Turbo keeps its rating`() {
        Localization.withLanguage(UILanguage.English) {
            for (variant in listOf("base", "small")) {
                assertEquals(0, model(variant).quality(UILanguage.Hindi), variant)
                assertFalse(PhoneModelLanguage.writes(variant, UILanguage.Hindi), variant)
                assertEquals(hindiNote, PhoneModelLanguage.note(variant, UILanguage.Hindi), variant)
            }
            assertNull(PhoneModelLanguage.everyModelNote(UILanguage.Hindi))
            assertTrue(PhoneModelLanguage.anyModelWrites(UILanguage.Hindi))
            assertTrue(model("large-v3-v20240930_626MB").quality(UILanguage.Hindi) > 0)
            assertNull(PhoneModelLanguage.note("large-v3-v20240930_626MB", UILanguage.Hindi))
        }
    }

    @Test
    fun `every size variant of Tiny, Base and Small is treated alike for Hindi, whatever its compression`() {
        for (variant in listOf("tiny", "base", "small", "small_216MB", "small.en", "base_q5", "tiny_39MB")) {
            assertFalse(PhoneModelLanguage.writes(variant, UILanguage.Hindi), variant)
        }
        for (variant in listOf("medium", "large-v3-v20240930_626MB", "large-v3_947MB", "large-v3")) {
            assertTrue(PhoneModelLanguage.writes(variant, UILanguage.Hindi), variant)
        }
        for (model in PhoneModelCatalog.all.filter { it.variant.startsWith("small") || it.variant == "base" || it.variant == "tiny" }) {
            assertFalse(PhoneModelLanguage.writes(model.variant, UILanguage.Hindi), model.variant)
        }
    }

    @Test
    fun `Small keeps its rating and gets no note in every other language`() {
        for (language in UILanguage.entries - listOf(UILanguage.Amharic, UILanguage.Hindi)) {
            assertTrue(PhoneModelLanguage.writes("small", language), "$language")
            assertNull(PhoneModelLanguage.note("small", language), "$language")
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
        assertFalse(BackupModel.shouldOffer(unreachable, missing, UILanguage.Hindi, "small"))
        assertFalse(BackupModel.shouldOfferAfterPairing(missing, UILanguage.Hindi, "small"))
        assertTrue(BackupModel.shouldOffer(unreachable, missing, UILanguage.Hindi, "large-v3-v20240930_626MB"))
        assertTrue(BackupModel.shouldOfferAfterPairing(missing, UILanguage.Hindi, "large-v3-v20240930_626MB"))
        assertTrue(BackupModel.canStart(missing))
    }

    @Test
    fun `the walkthrough's button calls a model recommended only where it can write the language`() {
        Localization.withLanguage(UILanguage.English) {
            assertEquals("Keep the recommended model", PhoneModelLanguage.keepModelTitle("large-v3-v20240930_626MB", UILanguage.Hindi))
            assertEquals("Let Ozen choose the model", PhoneModelLanguage.keepModelTitle("small", UILanguage.Hindi))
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

    @Test
    fun `a slow phone that speaks Arabic is never recommended Base`() {
        for (memory in listOf(null, 2_000_000_000L, 4_000_000_000L, 8_000_000_000L)) {
            for (speed in listOf(null, 1.0, 5.0, 15.0, 27.0, 40.0)) {
                val picked = PhoneModelEstimate.recommend(UILanguage.Arabic, speed, memory).variant
                assertTrue(PhoneModelLanguage.writes(picked, UILanguage.Arabic), "$speed $memory $picked")
            }
            assertEquals("base", PhoneModelEstimate.recommend(UILanguage.English, 5.0, memory).variant)
            assertEquals("small", PhoneModelEstimate.recommend(UILanguage.Arabic, 5.0, memory).variant)
        }
        assertTrue(PhoneModelEstimate.onlyLightModelsFit(UILanguage.Arabic, 5.0, 4_000_000_000))
    }

    @Test
    fun `a Small that falls behind in Arabic is not offered a swap to Base`() {
        val small = model("small")
        val slow = LiveMeasurement(small.file, 5.3, 30, 15.0, 0.0, true)
        assertNull(ModelFitWatch.offer(slow, small, UILanguage.Arabic, 8_000_000_000, emptyList(), "test"))
        assertEquals("base", ModelFitWatch.offer(slow, small, UILanguage.English, 8_000_000_000, emptyList(), "test")?.variant)
    }

    @Test
    fun `a Turbo that is only a little behind is recommended for Hindi over a Small that can't write it`() {
        val speed = 200.0
        assertEquals("large-v3-v20240930_626MB", PhoneModelEstimate.recommend(UILanguage.Hindi, speed, 8_000_000_000).variant)
        assertEquals("small", PhoneModelEstimate.recommend(UILanguage.English, speed, 8_000_000_000).variant)
    }
}
