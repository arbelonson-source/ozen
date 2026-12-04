package com.arbelonson.ozen.core

import java.io.File
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class WhisperFilterKeepsRealSpeechTest {
    private val lines: Map<String, List<String>> = mapOf(
        "he" to listOf("תודה", "תודה.", "תודה רבה", "תודה רבה!", "תודה לכם", "שירה", "מוזיקה"),
        "en" to listOf("Thank you.", "Thank you", "Thanks.", "Bye.", "Okay.", "You.", "Music", "See you next time."),
        "ar" to listOf("شكرا", "شكرا لكم", "شكرا لك", "شكرا جزيلا"),
        "de" to listOf("Danke.", "Danke schön", "Vielen Dank.", "Dankeschön", "Bis zum nächsten Mal.", "Musik"),
        "es" to listOf("Gracias.", "Muchas gracias.", "Música"),
        "fr" to listOf("Merci.", "Merci beaucoup.", "Merci à tous.", "Musique"),
        "pt" to listOf("Obrigado.", "Obrigada.", "Muito obrigado.", "Muito obrigada."),
        "ru" to listOf("Спасибо.", "Спасибо большое.", "Большое спасибо.", "Музыка"),
        "uk" to listOf("Дякую.", "Дуже дякую.", "Дякуємо.", "Музика"),
        "zh" to listOf("谢谢。", "谢谢你。", "谢谢大家。", "謝謝。", "音乐"),
        "am" to listOf("አመሰግናለሁ።", "እሺ።"),
        "hi" to listOf("धन्यवाद।", "ठीक है।"),
    )

    private val signals = listOf(
        Triple(0.0001f, -0.2f, 1.0f),
        Triple(0.02f, -0.35f, 1.2f),
        Triple(0.15f, -0.6f, 1.5f),
        Triple(0.25f, -0.9f, 1.8f),
    )

    private fun referenceSentences(): List<String> {
        val root = generateSequence(File("").absoluteFile) { it.parentFile }.first { File(it, "scripts/model-release/clips/refs.jsonl").exists() }
        val refs = File(root, "scripts/model-release/clips/refs.jsonl").readLines().filter { it.isNotBlank() }.map {
            Regex("\"ref\": \"((?:[^\"\\\\]|\\\\.)*)\"").find(it)!!.groupValues[1].replace("\\\"", "\"")
        }
        val reading = File(root, "scripts/device-test-reading").listFiles { f -> f.extension == "txt" }!!.map { it.readText().trim() }
        return refs + reading
    }

    @Test
    fun `short everyday lines said by a person are kept in every language`() {
        val failures = mutableListOf<String>()
        for ((language, list) in lines) {
            val filter = WhisperResultFilter().forSpeech(language)
            for (line in list) for ((noSpeech, logprob, compression) in signals) {
                val kept = filter.acceptedText(listOf(WhisperSegmentSummary(" $line", noSpeech, logprob, compression)))
                if (kept != line) failures += "$language '$line' noSpeech=$noSpeech logprob=$logprob -> '$kept'"
            }
        }
        assertEquals(emptyList<String>(), failures)
    }

    @Test
    fun `the same lines survive a whole pass when the voice check heard speech`() {
        val failures = mutableListOf<String>()
        for ((language, list) in lines) {
            val filter = WhisperResultFilter().forSpeech(language)
            for (line in list) for (voiced in listOf(2, 3, 8)) {
                val pass = filter.passText(listOf(WhisperSegmentSummary(" $line", 0.02f, -0.3f, 1.1f)), voicedChunks = voiced)
                if (pass.text != line) failures += "$language '$line' voiced=$voiced -> '${pass.text}'"
            }
        }
        assertEquals(emptyList<String>(), failures)
    }

    @Test
    fun `reference sentences and the reading text are kept with speech signals in every language filter`() {
        val sentences = referenceSentences()
        assertTrue(sentences.size >= 6)
        val failures = mutableListOf<String>()
        for (language in lines.keys) {
            val filter = WhisperResultFilter().forSpeech(language)
            for (sentence in sentences) for ((noSpeech, logprob, compression) in signals) {
                val kept = filter.acceptedText(listOf(WhisperSegmentSummary(" $sentence", noSpeech, logprob, compression)))
                val expected = sentence.trim().split(Regex("\\s+")).joinToString(" ")
                if (kept != expected) failures += "$language '${sentence.take(30)}' noSpeech=$noSpeech logprob=$logprob -> '${kept.take(60)}'"
            }
        }
        assertEquals(emptyList<String>(), failures)
    }
}
