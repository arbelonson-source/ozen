package com.arbelonson.ozen.core

import java.net.URI

data class PhoneModel(
    val file: String,
    val variant: String,
    val nameText: () -> String,
    val noteText: () -> String,
    val source: PhoneModelSource,
    val isHebrewOnly: Boolean,
    val hebrewQuality: Int,
    val otherQuality: Int,
    val passGflop: Double,
    val stateBytes: Long,
    val finishedLineMinimumWindowSeconds: Double = WhisperAudioContext.FINISHED_LINE_MINIMUM_SECONDS,
) {
    fun installedAt(path: java.io.File): Boolean = source.installedAt(path)

    val displayName: String get() = nameText()

    val note: String get() = noteText()

    val bytes: Long get() = source.totalBytes

    val comfortableRamBytes: Long get() = source.totalBytes * PhoneModelCatalog.RAM_PER_FILE_BYTE

    /** The weights and working memory after the first pass. */
    val workingBytes: Long get() = source.totalBytes + stateBytes

    /**
     * The least total memory this model can run in at all: what makes it
     * comfortable, or its [workingBytes] with
     * [PhoneModelCatalog.RESERVE_BESIDE_MODEL_BYTES] beside it, whichever
     * is less. A phone the recommendation would give it is never below.
     */
    val leastRamBytes: Long get() = minOf(comfortableRamBytes, workingBytes + PhoneModelCatalog.RESERVE_BESIDE_MODEL_BYTES)

    fun runsIn(totalMemoryBytes: Long?): Boolean = totalMemoryBytes == null || totalMemoryBytes >= leastRamBytes

    val megabytes: Int get() = ((source.totalBytes + 999_999) / 1_000_000).toInt()

    /** The accuracy shown to people: 0 where the model can't write the language; see [PhoneModelLanguage]. */
    fun quality(language: UILanguage): Int = if (PhoneModelLanguage.writes(variant, language)) rank(language) else 0

    /** Which model is picked ahead of which. It stays above 0 where no model can write the language, so Amharic still gets the most accurate one that keeps up. */
    fun rank(language: UILanguage): Int = if (language == UILanguage.Hebrew) hebrewQuality else otherQuality
}

object PhoneModelCatalog {
    const val OZEN_HEBREW_FILE = "ggml-ozen-a3-q5_0.bin"
    const val LIVE_HEBREW_FILE = "zipformer2-he"
    private const val LIVE = "https://huggingface.co/thewh1teagle/zipformer2-66m-streaming-he/resolve/6c07526ebfdfc71d12ed4ce6aaebe32774a2613a/sherpa-onnx"
    const val GENERAL_FILE = "ggml-large-v3-turbo-q5_0.bin"

    /**
     * The ivrit.ai file is float16 weights, 1.62 GB against 574 MB for the
     * q5_0 files, so a pass moves about 2.8 times the bytes and a phone's
     * memory bandwidth, not its arithmetic, sets the pace. Costed as the
     * q5_0 pass (470) scaled by the byte ratio.
     */
    private const val FULL_PRECISION_PASS_GFLOP = 1330.0

    /**
     * A model is comfortable only when the phone has this many times the
     * file in total memory: the weights, the working buffers of a pass and
     * the system and the app itself. The 2.5 GB test emulator was killed
     * loading the 1.62 GB file (needs 4.9 GB by this rule) and holds the
     * 574 MB files (1.7 GB) fine. whisper.cpp 1.9.5 itself, measured at its
     * peak after loading each file and making one pass (see [TURBO_STATE_BYTES]),
     * takes 2.7 times the Base file, 1.9 times Small, 1.3 times the 574 MB
     * files and 1.1 times the 1.62 GB one: the rule covers it for every
     * model, and at the 574 MB files' 1.7 GB leaves about 1 GB to Android and
     * the rest of the app, about what the 2 GB test emulator that runs them
     * has left.
     */
    const val RAM_PER_FILE_BYTE = 3L

    /**
     * What Android and the rest of the app need beside a loaded model, at
     * the least. The 2.5 GB test emulator was ended loading the 1.62 GB
     * file, which takes 1.82 GB: 0.68 GB beside it was too little. The 2 GB
     * one runs the 574 MB files, which take 761 MB, with about 1.2 GB
     * beside them. A phone with less than 0.7 GB beside a model cannot run
     * it; one with more may, and is let try: Android ends background apps
     * to make room for the app in front before it ends that one, and the
     * caption screen offers a lighter model after a load that ended the
     * app. On the phones it matters for, the 1.62 GB file needs 2.52 GB
     * and the 574 MB files 1.46 GB.
     */
    const val RESERVE_BESIDE_MODEL_BYTES = 700_000_000L

    /**
     * whisper.cpp's caches and working buffers besides the weights, by the
     * peak memory of a load and one 10-second pass of each file (whisper.cpp
     * 1.9.5 on a laptop's x86-64 processor, CPU only, flash attention on, as
     * the app runs it): 761 MB for the 574 MB files, 1.82 GB for the 1.62 GB
     * one, 364 MB for Small, and 251 MB for the 148 MB full-precision Base,
     * whose buffers are those of the 60 MB one. The same shape of model has
     * the same buffers.
     */
    private const val TURBO_STATE_BYTES = 187_000_000L
    private const val FULL_PRECISION_STATE_BYTES = 194_000_000L
    private const val SMALL_STATE_BYTES = 175_000_000L
    private const val BASE_STATE_BYTES = 104_000_000L

    /**
     * A finished line reads only its own length and margin, so it comes
     * sooner, unless the phone is fast and cool enough to read the full
     * 30 s window anyway (`FinalPassWindow`). With whisper.cpp's
     * stale-window fault patched, 15 s of minimum no longer paid for its
     * wait on Ozen Hebrew, Small and Base. Turbo still
     * lost words without it, and the ivrit.ai file lost 2.3 points on the 36
     * Hebrew clips, so both keep it (docs/android-wer-fleurs-languages.md).
     */
    private const val NO_FINISHED_LINE_MINIMUM_SECONDS = 0.0

    private const val OZEN_MODELS = "https://github.com/arbelonson-source/ozen-models/releases/download"
    private const val WHISPER_CPP = "https://huggingface.co/ggerganov/whisper.cpp/resolve/5359861c739e955e79d9a303bcbc70fb988958b1"
    private const val IVRIT = "https://huggingface.co/ivrit-ai/whisper-large-v3-turbo-ggml/resolve/2130c78e4a9cb4914cc4df91a1c3031407789705"

    val all: List<PhoneModel> = listOf(
        PhoneModel(
            file = OZEN_HEBREW_FILE,
            variant = "ozen-turbo-hebrew-a3-8bit",
            nameText = { tr("טורבו עברית של אוזן", "Ozen Turbo Hebrew") },
            noteText = { tr("אומן גם על דיבור מרחוק, ברעש וכשטלוויזיה פועלת ברקע. המדויק ביותר בעברית.", "Trained further on speech from across a room, in noise and over a TV. The most accurate in Hebrew.") },
            source = PhoneModelSource(URI("$OZEN_MODELS/model-ozen-turbo-hebrew-a3-ggml-q5_0-1/$OZEN_HEBREW_FILE"), 574_041_195, "c74b66691f8f97b4a38d43b5d8ee4ec1b32b3951a99520250f36883822c910af"),
            isHebrewOnly = true, hebrewQuality = 5, otherQuality = 0, passGflop = 470.0, stateBytes = TURBO_STATE_BYTES,
            finishedLineMinimumWindowSeconds = NO_FINISHED_LINE_MINIMUM_SECONDS,
        ),
        PhoneModel(
            file = "ggml-ivrit-large-v3-turbo.bin",
            variant = "ivrit-large-v3-turbo-8bit",
            nameText = { tr("טורבו עברית של ivrit.ai", "Turbo Hebrew by ivrit.ai") },
            noteText = { tr("אומן על 5,000 שעות של עברית. הקובץ המלא, בלי דחיסה: הורדה גדולה, וכבד לטלפון.", "Trained on 5,000 hours of Hebrew. The full file, not compressed: a big download and heavy for a phone.") },
            source = PhoneModelSource(URI("$IVRIT/ggml-model.bin"), 1_624_555_275, "c8090411113357097bfafc2b8e228ec1639fa7f5fe4ecb5d054ac0ccef8641b1"),
            isHebrewOnly = true, hebrewQuality = 5, otherQuality = 0, passGflop = FULL_PRECISION_PASS_GFLOP, stateBytes = FULL_PRECISION_STATE_BYTES,
        ),
        PhoneModel(
            file = GENERAL_FILE,
            variant = "large-v3-v20240930_626MB",
            nameText = { tr("טורבו", "Turbo") },
            noteText = { tr("המודל הכללי המדויק ביותר, לכל השפות. טוב בעברית, אבל פחות ממודלי העברית.", "The most accurate general model, for every language. Good in Hebrew, but behind the Hebrew models.") },
            source = PhoneModelSource(URI("$WHISPER_CPP/$GENERAL_FILE"), 574_041_195, "394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2"),
            isHebrewOnly = false, hebrewQuality = 4, otherQuality = 5, passGflop = 470.0, stateBytes = TURBO_STATE_BYTES,
        ),
        PhoneModel(
            file = LIVE_HEBREW_FILE,
            variant = "zipformer-he",
            nameText = { tr("עברית בזמן אמת", "Live Hebrew") },
            noteText = { tr("לטלפונים איטיים יותר. מילים באנגלית עשויות להופיע אות־אות או בתרגום לעברית. שמות עשויים להופיע באותיות עבריות או עם טעויות.", "For slower phones. English words may be spelled out letter by letter or translated into Hebrew. Names may appear in Hebrew letters or come out wrong.") },
            source = PhoneModelSource(
                URI("$LIVE/encoder.int8.onnx"), 70_478_964, "6c6febcb74a09435315a1d872a6539f6e7fc2c333533f14c74edc0e85c49ffcd",
                companions = listOf(
                    PhoneModelSource(URI("$LIVE/decoder.int8.onnx"), 1_049_105, "feb03e7c8aa761593a9284a6fa1e91259be3702de75f630062256c1a59c5a906"),
                    PhoneModelSource(URI("$LIVE/joiner.int8.onnx"), 771_805, "1d2c6d8e6dabc5eb52de52e95718e9bdfbffbfe7ead3808fb5ffd74e83bd9cae"),
                    PhoneModelSource(URI("$LIVE/tokens.txt"), 17_086, "e4ebb5e72a6aeef47437a55fa2308ebbedb7c51c557de7a89bf965c23ea9af4a"),
                ),
            ),
            isHebrewOnly = true, hebrewQuality = 4, otherQuality = 0, passGflop = 14.0, stateBytes = 121_000_000L,
            finishedLineMinimumWindowSeconds = NO_FINISHED_LINE_MINIMUM_SECONDS,
        ),
        PhoneModel(
            file = "ggml-small-q5_1.bin",
            variant = "small",
            nameText = { tr("קטן", "Small") },
            noteText = { tr("קל יותר, לטלפון איטי. מובן, אבל עם טעויות. חלש יותר בעברית.", "Lighter for a slower phone. Understandable, with mistakes. Weaker in Hebrew.") },
            source = PhoneModelSource(URI("$WHISPER_CPP/ggml-small-q5_1.bin"), 190_085_487, "ae85e4a935d7a567bd102fe55afc16bb595bdb618e11b2fc7591bc08120411bb"),
            isHebrewOnly = false, hebrewQuality = 2, otherQuality = 3, passGflop = 76.0, stateBytes = SMALL_STATE_BYTES,
            finishedLineMinimumWindowSeconds = NO_FINISHED_LINE_MINIMUM_SECONDS,
        ),
        PhoneModel(
            file = "ggml-base-q5_1.bin",
            variant = "base",
            nameText = { tr("בסיסי", "Base") },
            noteText = { tr("הקל והמהיר ביותר, לטלפון ישן. בעברית רוב המילים יוצאות שגויות.", "The lightest and fastest, for an old phone. In Hebrew most words come out wrong.") },
            source = PhoneModelSource(URI("$WHISPER_CPP/ggml-base-q5_1.bin"), 59_707_625, "422f1ae452ade6f30a004d7e5c6a43195e4433bc370bf23fac9cc591f01a8898"),
            isHebrewOnly = false, hebrewQuality = 1, otherQuality = 2, passGflop = 17.0, stateBytes = BASE_STATE_BYTES,
            finishedLineMinimumWindowSeconds = NO_FINISHED_LINE_MINIMUM_SECONDS,
        ),
    )

    fun byFile(file: String): PhoneModel? = all.firstOrNull { it.file == file }

    fun recommended(language: UILanguage): PhoneModel = byFile(if (language == UILanguage.Hebrew) OZEN_HEBREW_FILE else GENERAL_FILE)!!

    fun offered(language: UILanguage): List<PhoneModel> {
        val usable = all.filter { language == UILanguage.Hebrew || !it.isHebrewOnly }
        val first = recommended(language)
        return listOf(first) + usable.filter { it != first }.sortedByDescending { it.rank(language) }
    }

    fun effective(language: UILanguage, chosenFile: String?): PhoneModel =
        offered(language).firstOrNull { it.file == chosenFile } ?: recommended(language)

    val managedFiles: Set<String> get() = all.map { it.file }.toSet()
}

enum class PhoneModelFit { KeepsUp, ALittleBehind, TooSlow }

object PhoneModelEstimate {
    const val REAL_PASS_SHARE = 0.95
    const val KEEPS_UP_SECONDS = 1.5
    const val BEHIND_SECONDS = 3.0

    fun passSeconds(model: PhoneModel, measuredGflops: Double): Double =
        model.passGflop / (measuredGflops * REAL_PASS_SHARE)

    fun fit(model: PhoneModel, measuredGflops: Double, totalMemoryBytes: Long? = null): PhoneModelFit {
        val seconds = passSeconds(model, measuredGflops)
        return when {
            !(measuredGflops > 0) -> PhoneModelFit.TooSlow
            totalMemoryBytes != null && totalMemoryBytes < model.comfortableRamBytes -> PhoneModelFit.TooSlow
            seconds <= KEEPS_UP_SECONDS -> PhoneModelFit.KeepsUp
            seconds <= BEHIND_SECONDS -> PhoneModelFit.ALittleBehind
            else -> PhoneModelFit.TooSlow
        }
    }

    /**
     * A model that can write the language is picked over one that can't
     * ([PhoneModelLanguage.writes]): among those that keep up or are only a
     * little behind, and failing that the lightest of them, as long as it is
     * no heavier than Small and the memory runs it, so a slow phone that
     * speaks Arabic gets Small and not Base.
     *
     * "Most accurate" is the measured words wrong ([MeasuredAccuracy]) where
     * the language has it, and the hand-set [PhoneModel.rank] where it doesn't.
     *
     * Only a model that keeps up is recommended; one that is a little behind
     * is picked only when none keeps up. A real mid-range phone (an octa-core
     * Snapdragon 7s Gen 3 class chip, one A720 at 2.5 GHz, three at 2.4 GHz
     * and four A520, with dotprod/i8mm) needed about a minute for a line, or
     * never answered, with the Turbo-sized model. A phone at half the speed
     * of a Snapdragon 8 Gen 3 (about 125 GFLOPS here) must therefore land
     * on Live Hebrew for Hebrew or Small or Base for other languages.
     *
     * Without a speed figure (the phone test failed or never ran) a phone
     * whose memory is known still gets a model that memory holds: the most
     * accurate one, ties going to the smaller file, or the smallest file
     * when none fits. A phone below [LIGHT_WITHOUT_SPEED_BELOW_BYTES] gets
     * no model heavier than Small then. With neither figure the catalog's
     * choice stands.
     */
    fun recommend(
        language: UILanguage,
        measuredGflops: Double?,
        totalMemoryBytes: Long? = null,
        accuracy: MeasuredAccuracy = MeasuredAccuracy.phones,
    ): PhoneModel {
        if (measuredGflops == null || !(measuredGflops > 0)) return heldBy(language, totalMemoryBytes, accuracy)
        val offered = PhoneModelCatalog.offered(language)
        val writers = offered.filter { PhoneModelLanguage.writes(it.variant, language) }
        if (writers.isNotEmpty() && writers.size < offered.size) {
            bestThatRuns(writers, language, measuredGflops, totalMemoryBytes, accuracy)?.let { return it }
            val small = PhoneModelCatalog.all.first { it.variant == "small" }
            writers.filter { it.passGflop <= small.passGflop && it.runsIn(totalMemoryBytes) }
                .minByOrNull { it.passGflop }
                ?.let { return it }
        }
        return bestThatRuns(offered, language, measuredGflops, totalMemoryBytes, accuracy)
            ?: offered.filter { it.runsIn(totalMemoryBytes) }.ifEmpty { offered }.minBy { it.passGflop }
    }

    private fun bestThatRuns(
        models: List<PhoneModel>,
        language: UILanguage,
        measuredGflops: Double,
        totalMemoryBytes: Long?,
        accuracy: MeasuredAccuracy = MeasuredAccuracy.phones,
    ): PhoneModel? =
        listOf(PhoneModelFit.KeepsUp, PhoneModelFit.ALittleBehind).firstNotNullOfOrNull { wanted ->
            val ranked = models.filter { fit(it, measuredGflops, totalMemoryBytes) == wanted }
                .sortedWith(compareByDescending<PhoneModel> { it.rank(language) }.thenBy { it.passGflop })
            accuracy.best(ranked, language) { it.variant }
        }

    /**
     * A 2 or 3 GB phone: one of 3 GB reports about 2.8 GB to the app, one of
     * 4 GB about 3.6. Its memory holds the 574 MB models by
     * [PhoneModelCatalog.RAM_PER_FILE_BYTE], but such phones come with
     * entry-level processors, and a pass of those models needs 165 GFLOPS
     * here just to fall a little behind: a flagship's speed. Going by
     * memory alone, a slow 2 GB phone was sent a 574 MB download that wrote
     * captions far behind the speech, where any measured speed up to 40
     * GFLOPS would have given it Base. Small needs 27 GFLOPS to fall only a
     * little behind, and if it falls further behind in use, the caption
     * screen offers a lighter model.
     */
    const val LIGHT_WITHOUT_SPEED_BELOW_BYTES = 3_200_000_000L

    private fun heldBy(language: UILanguage, totalMemoryBytes: Long?, accuracy: MeasuredAccuracy): PhoneModel {
        if (totalMemoryBytes == null) return PhoneModelCatalog.recommended(language)
        val offered = PhoneModelCatalog.offered(language)
        val small = PhoneModelCatalog.all.first { it.variant == "small" }
        val runnable = if (totalMemoryBytes < LIGHT_WITHOUT_SPEED_BELOW_BYTES) offered.filter { it.passGflop <= small.passGflop } else offered
        val held = runnable.filter { it.comfortableRamBytes <= totalMemoryBytes }
        val ranked = held.filter { PhoneModelLanguage.writes(it.variant, language) }.ifEmpty { held }
            .sortedWith(compareByDescending<PhoneModel> { it.rank(language) }.thenBy { it.bytes })
        return accuracy.best(ranked, language) { it.variant } ?: offered.minBy { it.bytes }
    }

    /** At or below this quality a model makes many mistakes in the language ("Small" and "Base" in Hebrew, "Base" in others). */
    const val LIGHT_QUALITY = 2

    /**
     * The best model for this phone, by its speed and memory, is at
     * [LIGHT_QUALITY] or below (it may even fall behind), so the captions
     * will have many mistakes: a home computer or a cloud service would
     * write better ones.
     */
    fun onlyLightModelsFit(language: UILanguage, measuredGflops: Double, totalMemoryBytes: Long? = null): Boolean {
        val offered = PhoneModelCatalog.offered(language)
        val fitting = bestThatRuns(offered, language, measuredGflops, totalMemoryBytes)
            ?: offered.filter { it.runsIn(totalMemoryBytes) }.ifEmpty { offered }.minBy { it.passGflop }
        return fitting.rank(language) <= LIGHT_QUALITY
    }
}
