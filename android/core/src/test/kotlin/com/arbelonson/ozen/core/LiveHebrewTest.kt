package com.arbelonson.ozen.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class LiveHebrewTest {
    @Test
    fun storageListsAndDeletesOneBundle() {
        val folder = java.nio.file.Files.createTempDirectory("live-hebrew").toFile()
        try {
            val model = PhoneModelCatalog.byFile(PhoneModelCatalog.LIVE_HEBREW_FILE)!!
            val target = folder.resolve(model.file)
            target.mkdir()
            for (item in model.source.files) target.resolve(item.name).writeBytes(ByteArray(7))
            assertTrue(model.installedAt(target))
            assertEquals(28L, PhoneModelStorage(folder, "").list().single().bytes)
            assertEquals(PhoneModelDeletion.Result.Refused, PhoneModelDeletion(folder, model.file).delete(model.file))
            assertEquals(PhoneModelDeletion.Result.Freed(28), PhoneModelDeletion(folder, "").delete(model.file))
            assertTrue(!target.exists())
        } finally {
            folder.deleteRecursively()
        }
    }

    @Test
    fun keepSmallOrBaseUntilTheOfferIsAccepted() {
        for (variant in listOf("small", "base")) {
            val settings = AppSettings.default.apply {
                hasCompletedOnboarding = true
                engine = TranscriptionEngineKind.WhisperKit
                phoneModelFile = PhoneModelCatalog.all.first { it.variant == variant }.file
            }
            val offer = settings.modelFitOffer(null, "phone") { true }!!
            assertEquals("zipformer-he", offer.variant)
            assertEquals(variant, settings.phoneModel.variant)
            settings.dismissModelFitOffer(offer.variant, "phone")
            val saved = AppSettings.fromJson(settings.toJson())
            assertEquals(null, saved.modelFitOffer(null, "phone") { true })
            assertEquals(variant, saved.phoneModel.variant)
            saved.spokenLanguage = UILanguage.English
            assertEquals(null, saved.modelFitOffer(null, "other") { true })
        }
    }

    @Test
    fun hebrewOnlyOnSlowerPhones() {
        for (speed in listOf(5.0, 125.0, null)) {
            assertEquals("zipformer-he", PhoneModelEstimate.recommend(UILanguage.Hebrew, speed, 2_000_000_000).variant)
        }
        assertEquals(PhoneModelCatalog.OZEN_HEBREW_FILE, PhoneModelEstimate.recommend(UILanguage.Hebrew, 500.0).file)
        for (language in UILanguage.entries - UILanguage.Hebrew) {
            assertTrue(PhoneModelCatalog.offered(language).none { it.variant == "zipformer-he" })
        }
    }
}
