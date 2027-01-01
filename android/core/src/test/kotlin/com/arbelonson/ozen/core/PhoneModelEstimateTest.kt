package com.arbelonson.ozen.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class PhoneModelEstimateTest {
    private fun model(name: String) = PhoneModelCatalog.all.first { it.file.contains(name) }

    private fun speedFor(model: PhoneModel, passSeconds: Double): Double = model.passGflop / (passSeconds * PhoneModelEstimate.REAL_PASS_SHARE)

    @Test
    fun `a pass takes the model's compute cost over the phone's measured speed`() {
        val turbo = model("large-v3-turbo-q5_0")
        val fast = PhoneModelEstimate.passSeconds(turbo, 400.0)
        val slow = PhoneModelEstimate.passSeconds(turbo, 100.0)
        assertEquals(4.0, slow / fast, 1e-9)
        assertEquals(turbo.passGflop / (400.0 * PhoneModelEstimate.REAL_PASS_SHARE), fast, 1e-9)
    }

    @Test
    fun `a model keeps up when a pass fits the live rhythm, falls a little behind within twice that, and is too slow beyond`() {
        val small = model("small")
        assertEquals(PhoneModelFit.KeepsUp, PhoneModelEstimate.fit(small, speedFor(small, PhoneModelEstimate.KEEPS_UP_SECONDS - 0.05)))
        assertEquals(PhoneModelFit.KeepsUp, PhoneModelEstimate.fit(small, speedFor(small, PhoneModelEstimate.KEEPS_UP_SECONDS)))
        assertEquals(PhoneModelFit.ALittleBehind, PhoneModelEstimate.fit(small, speedFor(small, PhoneModelEstimate.KEEPS_UP_SECONDS + 0.05)))
        assertEquals(PhoneModelFit.ALittleBehind, PhoneModelEstimate.fit(small, speedFor(small, PhoneModelEstimate.BEHIND_SECONDS)))
        assertEquals(PhoneModelFit.TooSlow, PhoneModelEstimate.fit(small, speedFor(small, PhoneModelEstimate.BEHIND_SECONDS + 0.05)))
        assertEquals(2.0, PhoneModelEstimate.BEHIND_SECONDS / PhoneModelEstimate.KEEPS_UP_SECONDS, 1e-9)
    }

    @Test
    fun `a speed that is zero, negative or not a number keeps up with nothing`() {
        for (speed in listOf(0.0, -5.0, Double.NaN)) {
            for (model in PhoneModelCatalog.all) assertEquals(PhoneModelFit.TooSlow, PhoneModelEstimate.fit(model, speed))
        }
    }

    @Test
    fun `a heavier model is never judged better than a lighter one on the same phone`() {
        for (speed in listOf(5.0, 20.0, 60.0, 150.0, 400.0, 1500.0)) {
            val ordered = PhoneModelCatalog.all.sortedBy { it.passGflop }.map { PhoneModelEstimate.fit(it, speed).ordinal }
            assertEquals(ordered.sorted(), ordered, "at $speed")
        }
    }

    @Test
    fun `a very fast phone is recommended the most accurate model for the language`() {
        assertEquals("ggml-ozen-a3-q5_0.bin", PhoneModelEstimate.recommend(UILanguage.Hebrew, 5_000.0).file)
        assertEquals("ggml-large-v3-turbo-q5_0.bin", PhoneModelEstimate.recommend(UILanguage.English, 5_000.0).file)
    }

    @Test
    fun `a middling phone is recommended the best model that keeps up, which is a lighter one`() {
        val small = model("small")
        val turbo = model("large-v3-turbo-q5_0")
        val speed = speedFor(small, 1.0)
        assertEquals(PhoneModelFit.KeepsUp, PhoneModelEstimate.fit(small, speed))
        assertTrue(PhoneModelEstimate.fit(turbo, speed) != PhoneModelFit.KeepsUp)
        assertEquals(small.file, PhoneModelEstimate.recommend(UILanguage.English, speed).file)
        assertEquals(PhoneModelCatalog.LIVE_HEBREW_FILE, PhoneModelEstimate.recommend(UILanguage.Hebrew, speed).file)
    }

    @Test
    fun `the Hebrew only models are never recommended for another language, however fast the phone`() {
        for (language in UILanguage.entries.filter { it != UILanguage.Hebrew }) {
            for (speed in listOf(1.0, 50.0, 5_000.0)) {
                assertTrue(!PhoneModelEstimate.recommend(language, speed).isHebrewOnly)
            }
        }
    }

    @Test
    fun `when nothing keeps up the best one that is only a little behind is recommended, and when even that fails the lightest`() {
        val base = model("base")
        val behind = speedFor(base, (PhoneModelEstimate.KEEPS_UP_SECONDS + PhoneModelEstimate.BEHIND_SECONDS) / 2)
        assertEquals(PhoneModelFit.ALittleBehind, PhoneModelEstimate.fit(base, behind))
        assertTrue(PhoneModelCatalog.offered(UILanguage.English).none { it !== base && PhoneModelEstimate.fit(it, behind) != PhoneModelFit.TooSlow })
        assertEquals(base.file, PhoneModelEstimate.recommend(UILanguage.English, behind).file)
        assertEquals(base.file, PhoneModelEstimate.recommend(UILanguage.English, speedFor(base, PhoneModelEstimate.BEHIND_SECONDS * 4)).file)
        assertEquals(PhoneModelCatalog.LIVE_HEBREW_FILE, PhoneModelEstimate.recommend(UILanguage.Hebrew, 0.5).file)
    }

    @Test
    fun `without a measurement the usual recommendation stands`() {
        assertEquals("ggml-ozen-a3-q5_0.bin", PhoneModelEstimate.recommend(UILanguage.Hebrew, null).file)
        assertEquals("ggml-large-v3-turbo-q5_0.bin", PhoneModelEstimate.recommend(UILanguage.Russian, null).file)
        assertEquals("ggml-large-v3-turbo-q5_0.bin", PhoneModelEstimate.recommend(UILanguage.Russian, Double.NaN).file)
    }

    @Test
    fun `without a speed figure a phone whose memory is known is recommended the best model that memory holds`() {
        assertEquals(PhoneModelCatalog.LIVE_HEBREW_FILE, PhoneModelEstimate.recommend(UILanguage.Hebrew, null, 1_500_000_000).file)
        assertEquals("ggml-small-q5_1.bin", PhoneModelEstimate.recommend(UILanguage.English, null, 1_500_000_000).file)
        assertEquals(PhoneModelCatalog.LIVE_HEBREW_FILE, PhoneModelEstimate.recommend(UILanguage.Hebrew, Double.NaN, 1_500_000_000).file)
        assertEquals(PhoneModelCatalog.LIVE_HEBREW_FILE, PhoneModelEstimate.recommend(UILanguage.Hebrew, 0.0, 1_500_000_000).file)
    }

    @Test
    fun `without a speed figure a phone whose memory holds not even Base is recommended Base, the lightest`() {
        val base = model("base")
        assertEquals(base.file, PhoneModelEstimate.recommend(UILanguage.Hebrew, null, base.comfortableRamBytes - 1).file)
        assertEquals(base.file, PhoneModelEstimate.recommend(UILanguage.English, null, 100_000_000).file)
    }

    @Test
    fun `without a speed figure a roomy phone keeps the best model and is not sent the bigger file of the same quality`() {
        assertEquals("ggml-ozen-a3-q5_0.bin", PhoneModelEstimate.recommend(UILanguage.Hebrew, null, 8_000_000_000).file)
        assertEquals("ggml-large-v3-turbo-q5_0.bin", PhoneModelEstimate.recommend(UILanguage.English, null, 8_000_000_000).file)
    }

    @Test
    fun `without a speed figure a 2 or 3 GB phone gets Live Hebrew or Small`() {
        for (memory in listOf(1_850_000_000L, 1_900_000_000L, 2_800_000_000L, 3_000_000_000L)) {
            for (language in listOf(UILanguage.Hebrew, UILanguage.English)) {
                assertEquals(if (language == UILanguage.Hebrew) PhoneModelCatalog.LIVE_HEBREW_FILE else "ggml-small-q5_1.bin", PhoneModelEstimate.recommend(language, null, memory).file, "$language, $memory bytes")
            }
        }
        assertEquals(PhoneModelCatalog.LIVE_HEBREW_FILE, PhoneModelEstimate.recommend(UILanguage.Hebrew, Double.NaN, 1_850_000_000).file)
    }

    @Test
    fun `without a speed figure a 4 GB phone keeps the best model, as before`() {
        for (memory in listOf(3_600_000_000L, 3_800_000_000L)) {
            assertEquals("ggml-ozen-a3-q5_0.bin", PhoneModelEstimate.recommend(UILanguage.Hebrew, null, memory).file)
            assertEquals("ggml-large-v3-turbo-q5_0.bin", PhoneModelEstimate.recommend(UILanguage.English, null, memory).file)
        }
    }

    @Test
    fun `with a speed figure a 2 GB phone is judged by its speed as before, so a fast one still gets the best model`() {
        assertEquals(PhoneModelCatalog.LIVE_HEBREW_FILE, PhoneModelEstimate.recommend(UILanguage.Hebrew, 40.0, 1_850_000_000).file)
        assertEquals("ggml-ozen-a3-q5_0.bin", PhoneModelEstimate.recommend(UILanguage.Hebrew, 500.0, 1_850_000_000).file)
    }

    @Test
    fun `the least memory a model runs in is its working memory with 700 MB beside it, or what makes it comfortable when that is less`() {
        assertEquals(1_461_041_195, model("ggml-ozen-a3-q5_0").leastRamBytes)
        assertEquals(1_461_041_195, model("ggml-large-v3-turbo-q5_0").leastRamBytes)
        assertEquals(2_518_555_275, model("ivrit").leastRamBytes)
        assertEquals(model("small").comfortableRamBytes, model("small").leastRamBytes)
        assertEquals(model("base").comfortableRamBytes, model("base").leastRamBytes)
    }

    @Test
    fun `the test emulator that was ended loading the full-precision ivrit file cannot run it, and runs the 574 MB files`() {
        assertFalse(model("ivrit").runsIn(2_500_000_000))
        assertTrue(model("ggml-ozen-a3-q5_0").runsIn(2_500_000_000))
    }

    @Test
    fun `a 2 GB phone runs every model but the full-precision ivrit file, a 3 and a 4 GB phone every model, and one of unknown memory any`() {
        for (candidate in PhoneModelCatalog.all) {
            assertEquals(candidate.variant != "ivrit-large-v3-turbo-8bit", candidate.runsIn(1_850_000_000), candidate.variant)
            assertTrue(candidate.runsIn(2_800_000_000), candidate.variant)
            assertTrue(candidate.runsIn(3_600_000_000), candidate.variant)
            assertTrue(candidate.runsIn(null), candidate.variant)
        }
    }

    @Test
    fun `no phone is refused the model its recommendation gives it, with or without a speed figure`() {
        for (language in UILanguage.entries) {
            for (memory in 900_000_000L..16_000_000_000L step 50_000_000L) {
                for (speed in listOf(null, 5.0, 20.0, 40.0, 60.0, 125.0, 200.0, 400.0, 1_000.0)) {
                    val picked = PhoneModelEstimate.recommend(language, speed, memory)
                    assertTrue(picked.runsIn(memory), "$language, $memory bytes, $speed GFLOPS: ${picked.variant}")
                }
            }
        }
    }

    @Test
    fun `on the test emulator, measured at 77 GFLOPS, the estimate agrees within a tenth with the real pass of each model`() {
        val measured = mapOf("ggml-ozen-a3-q5_0.bin" to 6.23, "ggml-large-v3-turbo-q5_0.bin" to 6.20, "ggml-small-q5_1.bin" to 1.01, "ggml-base-q5_1.bin" to 0.26)
        for ((file, seconds) in measured) {
            val estimate = PhoneModelEstimate.passSeconds(PhoneModelCatalog.byFile(file)!!, 77.2)
            assertEquals(seconds, estimate, maxOf(0.1 * seconds, 0.05), file)
        }
    }

    @Test
    fun `that emulator is told Turbo is too slow and Small and Base keep up, and gets Live Hebrew for Hebrew and Small for English`() {
        val labels = PhoneModelCatalog.all.associate { it.file to PhoneModelEstimate.fit(it, 77.2) }
        assertEquals(PhoneModelFit.TooSlow, labels.getValue("ggml-ozen-a3-q5_0.bin"))
        assertEquals(PhoneModelFit.TooSlow, labels.getValue("ggml-large-v3-turbo-q5_0.bin"))
        assertEquals(PhoneModelFit.KeepsUp, labels.getValue("ggml-small-q5_1.bin"))
        assertEquals(PhoneModelFit.KeepsUp, labels.getValue("ggml-base-q5_1.bin"))
        assertEquals(PhoneModelCatalog.LIVE_HEBREW_FILE, PhoneModelEstimate.recommend(UILanguage.Hebrew, 77.2).file)
        assertEquals("ggml-small-q5_1.bin", PhoneModelEstimate.recommend(UILanguage.English, 77.2).file)
    }

    @Test
    fun `a phone four times as fast as that emulator is still a little behind on Turbo, and one six times as fast keeps up`() {
        assertEquals(PhoneModelFit.ALittleBehind, PhoneModelEstimate.fit(model("large-v3-turbo-q5_0"), 77.2 * 4))
        assertEquals(PhoneModelFit.KeepsUp, PhoneModelEstimate.fit(model("large-v3-turbo-q5_0"), 77.2 * 6))
        assertEquals("ggml-ozen-a3-q5_0.bin", PhoneModelEstimate.recommend(UILanguage.Hebrew, 77.2 * 6).file)
    }

    @Test
    fun `a mid-range phone is never recommended a Turbo sized model`() {
        for (speed in listOf(20.0, 40.0, 80.0, 125.0, 160.0)) {
            for (language in listOf(UILanguage.Hebrew, UILanguage.English)) {
                val file = PhoneModelEstimate.recommend(language, speed).file
                if (language == UILanguage.Hebrew) assertEquals(PhoneModelCatalog.LIVE_HEBREW_FILE, file)
                else assertTrue(file == "ggml-small-q5_1.bin" || file == "ggml-base-q5_1.bin", "$speed $language $file")
            }
        }
    }

    @Test
    fun `the full-precision file costs about as many times more as it has more bytes, so a speed that suits the compressed file does not suit it`() {
        val turbo = model("large-v3-turbo-q5_0")
        val full = model("ivrit")
        val byteRatio = full.bytes.toDouble() / turbo.bytes
        assertEquals(byteRatio, full.passGflop / turbo.passGflop, 0.05 * byteRatio)
        val speed = speedFor(turbo, PhoneModelEstimate.KEEPS_UP_SECONDS)
        assertEquals(PhoneModelFit.KeepsUp, PhoneModelEstimate.fit(turbo, speed))
        assertEquals(PhoneModelFit.TooSlow, PhoneModelEstimate.fit(full, speed))
    }

    @Test
    fun `a model is too slow when the phone's memory is under three times its file, however fast the phone is`() {
        val full = model("ivrit")
        val turbo = model("large-v3-turbo-q5_0")
        val fast = 50_000.0
        assertEquals(full.bytes * 3, full.comfortableRamBytes)
        assertEquals(PhoneModelFit.KeepsUp, PhoneModelEstimate.fit(full, fast, full.comfortableRamBytes))
        assertEquals(PhoneModelFit.TooSlow, PhoneModelEstimate.fit(full, fast, full.comfortableRamBytes - 1))
        assertEquals(PhoneModelFit.TooSlow, PhoneModelEstimate.fit(full, fast, 2_500_000_000))
        assertEquals(PhoneModelFit.KeepsUp, PhoneModelEstimate.fit(turbo, fast, 2_500_000_000))
        assertEquals(PhoneModelFit.KeepsUp, PhoneModelEstimate.fit(full, fast, null))
    }

    @Test
    fun `a model the phone's memory cannot hold is never recommended`() {
        val full = model("ivrit")
        val roomy = PhoneModelEstimate.recommend(UILanguage.Hebrew, 50_000.0, full.comfortableRamBytes)
        assertTrue(roomy.file in PhoneModelCatalog.offered(UILanguage.Hebrew).map { it.file })
        val tight = PhoneModelEstimate.recommend(UILanguage.Hebrew, 50_000.0, 2_500_000_000)
        assertTrue(tight.file != full.file)
        assertEquals(PhoneModelFit.KeepsUp, PhoneModelEstimate.fit(tight, 50_000.0, 2_500_000_000))
    }

    @Test
    fun `a phone where only a light model fits is told so, by language and by memory, even when that one falls behind`() {
        val turbo = model("ozen-a3")
        val small = model("small")
        val fast = speedFor(turbo, PhoneModelEstimate.KEEPS_UP_SECONDS - 0.1)
        val middling = speedFor(small, PhoneModelEstimate.KEEPS_UP_SECONDS - 0.1)
        assertEquals(PhoneModelFit.TooSlow, PhoneModelEstimate.fit(turbo, middling))
        val crawling = speedFor(model("base"), PhoneModelEstimate.BEHIND_SECONDS - 0.1)

        assertFalse(PhoneModelEstimate.onlyLightModelsFit(UILanguage.Hebrew, fast))
        assertFalse(PhoneModelEstimate.onlyLightModelsFit(UILanguage.Hebrew, middling))
        assertFalse(PhoneModelEstimate.onlyLightModelsFit(UILanguage.English, middling))
        assertTrue(PhoneModelEstimate.onlyLightModelsFit(UILanguage.English, crawling))
        val stuck = speedFor(model("base"), PhoneModelEstimate.BEHIND_SECONDS + 1)
        assertEquals(PhoneModelFit.TooSlow, PhoneModelEstimate.fit(model("base"), stuck))
        assertFalse(PhoneModelEstimate.onlyLightModelsFit(UILanguage.Hebrew, stuck))
        assertFalse(PhoneModelEstimate.onlyLightModelsFit(UILanguage.Hebrew, fast, turbo.comfortableRamBytes - 1))
        assertFalse(PhoneModelEstimate.onlyLightModelsFit(UILanguage.Hebrew, fast, turbo.comfortableRamBytes))
    }
}
