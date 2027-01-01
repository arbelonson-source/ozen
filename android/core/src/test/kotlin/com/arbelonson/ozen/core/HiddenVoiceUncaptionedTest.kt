package com.arbelonson.ozen.core

import java.io.File
import java.util.UUID
import kotlin.math.abs
import kotlin.math.roundToInt
import kotlin.math.sqrt
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.double
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive

/**
 * A hidden reader's speech that has no caption yet. The recognizer still
 * owes the words when hiding is switched off, the voice is deleted, captions
 * are cleared or a call comes in.
 */
class HiddenVoiceUncaptionedTest {
    private enum class Edit { UNHIDE, DELETE }

    private enum class Break { CLEAR, CALL }

    private val words = "Dana is coming tomorrow"
    private val reply = "Yes Dana"

    @Test fun roomNoiseDoesNotUndoTwoTimedMatchesInARow() = noisyPause(timed = true)

    @Test fun roomNoiseDoesNotUndoTwoUntimedMatchesInARow() = noisyPause(timed = false)

    private fun noisyPause(timed: Boolean) {
        val failures = Failures()
        // Recognizers end a line after 0.7 s of quiet, so this is one line.
        for (edit in Edit.entries) for (pause in listOf(2, 5)) failures.check("$edit, pause $pause") {
            room(timed) {
                val first = talk(0.5f, 24_000)
                quiet(pause, noisy = true)
                val last = talk(0.5f, 24_000)
                make(edit)
                quiet(8, noisy = true)
                write(words, first.first..last.last)
                expect()
                answer(reply)
                finish(reply)
            }
        }
        failures.report()
    }

    @Test fun aGuestsShortAnswerBetweenTwoMatchesStillAppears() {
        for (edit in Edit.entries) room(timed = true) {
            val first = talk(0.5f, 24_000)
            quiet(8)
            val answer = talk(-0.5f, 4_800)
            quiet(13)
            val last = talk(0.5f, 24_000)
            make(edit)
            quiet(8)
            write(words, first)
            write(reply, answer)
            write("Dana will bring the cake", last)
            finish(reply)
        }
    }

    @Test fun aBackupThatHeardTheReaderCannotCaptionTheUncheckedEnd() = backup(heardFirst = true)

    @Test fun aBackupThatHeardOnlyTheUncheckedEndCannotCaptionIt() = backup(heardFirst = false)

    private fun backup(heardFirst: Boolean) {
        val failures = Failures()
        for (edit in Edit.entries) for (noisy in listOf(false, true)) failures.check("$edit, noisy $noisy") {
            room(timed = true, home = true) {
                talk(0.5f, 24_000)
                quiet(2, noisy)
                talk(0.5f, 24_000)
                // Too short to have been checked when the edit comes.
                talk(0.5f, 8_000)
                if (!heardFirst) make(edit)
                loseHome()
                if (heardFirst) make(edit)
                quiet(8, noisy)
                writeAllHeard(words)
                expect()
                answer(reply)
                finish(reply)
            }
        }
        failures.report()
    }

    @Test fun aBackupStillCaptionsAGuestsQuickAnswerToTheReader() {
        for (edit in Edit.entries) for (pause in listOf(1, 4)) room(timed = true, home = true) {
            repeat(2) { talk(0.5f, 24_000) }
            quiet(pause)
            talk(-0.5f, 4_800)
            make(edit)
            loseHome()
            quiet(8)
            writeAllHeard(reply)
            finish(reply)
        }
    }

    @Test fun aGuestsOwnCaptionRightAfterTheReaderStillAppears() {
        val failures = Failures()
        for (edit in Edit.entries) for (pause in 0..2) for ((windows, length) in listOf(2 to 4_800, 2 to 8_000, 1 to 8_000)) {
            for (noisy in listOf(false, true)) failures.check("$edit, pause $pause, windows $windows, answer $length, noisy $noisy") {
                room(timed = true) {
                    repeat(windows) { talk(0.5f, 24_000) }
                    quiet(pause, noisy)
                    val answer = talk(-0.5f, length)
                    make(edit)
                    quiet(8, noisy)
                    write(words, 0..<(windows * 24_000))
                    write(reply, answer)
                    finish(reply)
                }
            }
        }
        failures.report()
    }

    @Test fun aShortTimedSentenceStaysPrivateWhileItsLastVoiceCheckIsWaiting() = shortSentence(timed = true, preview = false)

    @Test fun aShortUntimedSentenceStaysPrivateWhileItsLastVoiceCheckIsWaiting() = shortSentence(timed = false, preview = false)

    @Test fun aShortTimedPreviewStaysPrivateWhileItsLastVoiceCheckIsWaiting() = shortSentence(timed = true, preview = true)

    @Test fun aShortUntimedPreviewStaysPrivateWhileItsLastVoiceCheckIsWaiting() = shortSentence(timed = false, preview = true)

    private fun shortSentence(timed: Boolean, preview: Boolean) {
        val failures = Failures()
        for (edit in Edit.entries) for (guest in listOf(false, true)) failures.check("$edit, guest $guest") {
            room(timed) {
                val level = if (guest) -0.5f else 0.5f
                val id = UUID.randomUUID()
                talk(level, 24_000)
                if (preview) write("Dana is", 0..23_999, id, final = false)
                talk(level, 8_000)
                make(edit)
                if (!guest) expect()
                quiet(8)
                write(words, 0..31_999, id)
                waitOut()
                val earlier = if (guest) arrayOf(words) else emptyArray()
                expect(*earlier)
                answer(reply)
                waitOut()
                finish(*earlier, reply, draft = "Dana is".takeIf { guest })
            }
        }
        failures.report()
    }

    @Test fun clearingCaptionsKeepsATimedMatch() = matchBefore(Break.CLEAR, timed = true)

    @Test fun clearingCaptionsKeepsAnUntimedMatch() = matchBefore(Break.CLEAR, timed = false)

    @Test fun aCallKeepsATimedMatch() = matchBefore(Break.CALL, timed = true)

    @Test fun aCallKeepsAnUntimedMatch() = matchBefore(Break.CALL, timed = false)

    private fun matchBefore(boundary: Break, timed: Boolean) {
        val failures = Failures()
        for (edit in listOf(null) + Edit.entries) for (guest in listOf(false, true)) failures.check("then $edit, guest $guest") {
            room(timed) {
                val first = talk(if (guest) -0.5f else 0.5f, 24_000)
                val last = talk(if (guest) -0.5f else 0.5f, 24_000)
                interrupt(boundary)
                edit?.let(::make)
                quiet(8)
                write(words, first.first..last.last)
                waitOut()
                val earlier = if (guest) arrayOf(words) else emptyArray()
                expect(*earlier)
                answer(reply)
                waitOut()
                finish(*earlier, reply)
            }
        }
        failures.report()
    }

    @Test fun theReaderCannotJoinAGuestsTimedLineAfterClear() = openLine(Break.CLEAR, timed = true)

    @Test fun theReaderCannotJoinAGuestsUntimedLineAfterClear() = openLine(Break.CLEAR, timed = false)

    @Test fun theReaderCannotJoinAGuestsTimedLineAfterACall() = openLine(Break.CALL, timed = true)

    @Test fun theReaderCannotJoinAGuestsUntimedLineAfterACall() = openLine(Break.CALL, timed = false)

    private fun openLine(boundary: Break, timed: Boolean) {
        val question = "When is Dana coming to see us"
        val failures = Failures()
        for (edit in listOf(null) + Edit.entries) for (guest in listOf(false, true)) failures.check("then $edit, guest $guest") {
            room(timed) {
                val id = UUID.randomUUID()
                repeat(2) { talk(-0.5f, 24_000) }
                write(question, 0..47_999, id, final = false)
                waitOut()
                expect(question)
                repeat(2) { talk(if (guest) -0.5f else 0.5f, 24_000) }
                interrupt(boundary)
                edit?.let(::make)
                quiet(8)
                write("$question $words", 0..95_999, id)
                waitOut()
                val whole = listOfNotNull(question.takeIf { boundary == Break.CALL }, words.takeIf { guest })
                val line = if (whole.isEmpty()) emptyArray() else arrayOf(whole.joinToString(" "))
                expect(*line)
                answer(reply)
                waitOut()
                finish(*line, reply, draft = question, counted = false)
            }
        }
        failures.report()
    }

    @Test fun aWeakWindowInAHeldPreviewStillBelongsToTheReader() = mixedMatch(preview = true)

    @Test fun aWeakWindowBeforeTheFirstWordsStillBelongsToTheReader() = mixedMatch(preview = false)

    private fun mixedMatch(preview: Boolean) {
        val failures = Failures()
        for (edit in Edit.entries) for (guest in listOf(false, true)) failures.check("$edit, guest $guest") {
            val scores = listOf(0.676f, 0.345f, if (guest) 0.25f else 0.627f)
            room(timed = true, scores = scores) {
                scores.forEach { talk(it, 24_000) }
                val id = UUID.randomUUID()
                if (preview) write("Dana is", 0..71_999, id, final = false)
                make(edit)
                quiet(8)
                if (!guest) expect()
                write(words, 0..71_999, id)
                val earlier = if (guest) arrayOf(words) else emptyArray()
                expect(*earlier)
                answer(reply)
                finish(*earlier, reply, draft = "Dana is".takeIf { guest })
            }
        }
        failures.report()
    }

    private enum class Extra { NONE, BEFORE_EDIT, AFTER_EDIT }

    @Test fun aWeakWindowStaysWithItsReaderWhenAnotherPersonIsStillHidden() {
        val failures = Failures()
        for (edit in Edit.entries) for (extra in Extra.entries) for (guest in listOf(false, true)) {
            failures.check("$edit, extra $extra, guest $guest") {
                val scores = listOf(0.676f, 0.345f, if (guest) 0.25f else 0.627f)
                room(timed = true, another = true, scores = scores) {
                    scores.forEach { talk(it, 24_000) }
                    val id = UUID.randomUUID()
                    write("Dana is", 0..71_999, id, final = false)
                    if (extra == Extra.BEFORE_EDIT) talk(scores[2], 24_000)
                    make(edit)
                    if (extra == Extra.AFTER_EDIT) talk(scores[2], 24_000)
                    quiet(8)
                    if (!guest) expect()
                    write(words, 0..(if (extra == Extra.NONE) 71_999 else 95_999), id)
                    waitOut()
                    val earlier = if (guest) arrayOf(words) else emptyArray()
                    expect(*earlier)
                    answer(reply)
                    waitOut()
                    finish(*earlier, reply, draft = "Dana is".takeIf { guest })
                }
            }
        }
        failures.report()
    }

    @Test fun aCaptionThatIsBehindTheReaderStaysPrivateToo() = captionBehindReader(weak = false)

    @Test fun aCaptionThatIsBehindAWeakMatchStaysPrivateToo() = captionBehindReader(weak = true)

    private fun captionBehindReader(weak: Boolean) {
        val failures = Failures()
        for (edit in Edit.entries) for (another in listOf(false, true)) for (guest in listOf(false, true)) {
            failures.check("$edit, another $another, guest $guest") {
                val scores = if (weak) listOf(0.676f, 0.345f, if (guest) 0.25f else 0.627f) else List(2) { if (guest) -0.5f else 0.5f }
                room(timed = true, another = another, scores = scores.takeIf { weak }) {
                    scores.dropLast(1).forEach { talk(it, 24_000) }
                    val id = UUID.randomUUID()
                    val whole = scores.size * 24_000
                    write("Dana is", 0..<(whole - 24_000), id, final = false)
                    talk(scores.last(), 24_000)
                    make(edit)
                    quiet(8)
                    if (!guest) expect()
                    write(words, 0..<whole, id)
                    waitOut()
                    val earlier = if (guest) arrayOf(words) else emptyArray()
                    expect(*earlier)
                    answer(reply)
                    waitOut()
                    finish(*earlier, reply, draft = "Dana is".takeIf { guest })
                }
            }
        }
        failures.report()
    }

    /**
     * Tests/Fixtures/logic/hidden-voice-merged-lines.json says what each step
     * means. The iPhone test reads the same cases.
     */
    @Test fun aGuestsWordsAreNeverLostWithTheReaders() {
        val file = File(System.getProperty("ozen.fixtures"), "logic/hidden-voice-merged-lines.json")
        val cases = Json.parseToJsonElement(file.readText()).jsonObject.getValue("cases").jsonArray.map { it.jsonObject }
        assertTrue(cases.size >= 20)
        val failures = Failures()
        for (edit in Edit.entries) for (item in cases) {
            fun JsonObject.text(key: String) = get(key)?.jsonPrimitive?.content
            fun JsonObject.number(key: String) = get(key)?.jsonPrimitive?.double
            fun JsonObject.texts(key: String) = get(key)?.jsonArray.orEmpty().map { it.jsonPrimitive.content }
            val timed = item.getValue("timed").jsonPrimitive.boolean
            failures.check("$edit, timed $timed, ${item.text("note")}") {
                room(timed, another = "another" in item) {
                    val speech = mutableMapOf<String, IntRange>()
                    val lines = mutableMapOf<String, UUID>()
                    for (step in item.getValue("steps").jsonArray.map { it.jsonObject }) {
                        val seconds = step.number("reader") ?: step.number("guest")
                        when {
                            seconds != null -> speech[step.text("as")!!] = talk(if ("guest" in step) -0.5f else 0.5f, seconds)
                            "quiet" in step -> quiet((step.number("quiet")!! * 10).roundToInt())
                            "edit" in step -> make(edit)
                            "wait" in step -> waitOut()
                            "clear" in step -> interrupt(Break.CLEAR)
                            "call" in step -> interrupt(Break.CALL)
                            else -> {
                                val from = speech.getValue(step.text("from")!!)
                                val to = speech.getValue(step.text("to") ?: step.text("from")!!)
                                val id = step.text("line")?.let { lines.getOrPut(it, UUID::randomUUID) } ?: UUID.randomUUID()
                                write(step.text("write")!!, from.first..to.last, id, final = "draft" !in step)
                            }
                        }
                    }
                    waitOut()
                    val onScreen = pipeline.segments.map { it.text }
                    val shown = item.texts("shown").let { if (onScreen.joinToString(" ") == it.joinToString(" ")) onScreen else it }
                    finish(*shown.toTypedArray(), drafts = item.texts("drafts"), counted = "drafts" !in item)
                }
            }
        }
        failures.report()
    }

    @Test fun nothingIsHeldBackWhenNobodyWasEverHidden() {
        for (timed in listOf(false, true)) for (edit in Edit.entries) for (boundary in listOf(null) + Break.entries) {
            room(timed, hidden = false) {
                val first = talk(0.5f, 24_000)
                val last = talk(0.5f, 24_000)
                boundary?.let(::interrupt)
                make(edit)
                quiet(8, noisy = true)
                write(words, first.first..last.last)
                expect(words)
                answer(reply)
                finish(words, reply)
            }
        }
    }

    private class Failures {
        private val found = mutableListOf<String>()

        fun check(scenario: String, run: () -> Unit) {
            try {
                run()
            } catch (error: AssertionError) {
                found.add("$scenario: ${error.message}")
            }
        }

        fun report() = assertTrue(found.isEmpty(), found.joinToString("\n"))
    }

    private fun room(
        timed: Boolean, home: Boolean = false, hidden: Boolean = true, another: Boolean = false, scores: List<Float>? = null,
        run: suspend Room.() -> Unit,
    ) = runTest {
        val room = Room(this, timed, home, hidden, another, scores)
        try {
            room.pipeline.start(room.settings)
            room.run()
        } finally {
            room.pipeline.stop()
        }
    }

    private class Room(
        private val scope: TestScope, private val timed: Boolean, onHome: Boolean, hidden: Boolean, another: Boolean, scores: List<Float>?,
    ) {
        private val audio = FakeAudioCapturer()
        private val home = FakeEngine(kind = TranscriptionEngineKind.HomeServer)
        private val phone = FakeEngine(kind = TranscriptionEngineKind.WhisperKit).apply { reportsSpeechPositions = timed }
        private var engine = if (onHome) home else phone
        private val reader = SpeakerProfile(
            name = "Reader", embedding = FloatArray(if (scores == null) 3 else 512).apply { this[0] = 1f }, hidden = hidden,
        )
        private val others = if (another) {
            listOf(SpeakerProfile(name = "Pat", embedding = reader.embedding.reversedArray(), hidden = true))
        } else emptyList()
        val settings = AppSettings.default.apply {
            if (onHome) {
                engine = TranscriptionEngineKind.HomeServer
                homeServerAddress = "10.0.0.5"
            }
            speakerProfiles = listOf(reader) + others
            keywordAlerts = listOf(KeywordAlert(phrase = "Dana"))
        }
        val pipeline = scope.captionPipeline(
            audio, { if (it.engine == TranscriptionEngineKind.HomeServer) home else phone },
            if (scores == null) FakeEmbedder() else ScoredVoice(scores), recovery = AutoRecoveryPolicy.disabled(),
        )

        /** Where the engine's first sample was on the microphone. */
        private var origin = 0
        private var position = 0
        private val states = mutableListOf<List<String>>()
        private val alerts = mutableListOf<UUID>()

        init {
            pipeline.onCaptionsChanged = { states.add(lines()) }
            pipeline.onKeywordHits = { _, line -> alerts.add(line.id) }
            pipeline.enroll(reader)
        }

        private fun lines() = pipeline.segments.map { it.text }

        private fun hear(chunk: FloatArray) {
            audio.push(chunk)
            position += chunk.size
            scope.testScheduler.runCurrent()
            assertEquals(position - origin, engine.samplesSeen.size)
        }

        fun talk(level: Float, count: Int): IntRange {
            val start = position
            hear(FloatArray(count) { level })
            return start until position
        }

        /** In windows as long as a voice check, and what is left over. */
        fun talk(level: Float, seconds: Double): IntRange {
            val count = (seconds * 16_000).roundToInt()
            val start = position
            repeat(count / 24_000) { talk(level, 24_000) }
            if (count % 24_000 > 0) talk(level, count % 24_000)
            return start until position
        }

        /**
         * The noise has the odd louder sample every real microphone has. It is
         * below zero because the fake voice model takes the rest for the reader.
         */
        fun quiet(chunks: Int, noisy: Boolean = false) = repeat(chunks) {
            hear(FloatArray(1_600) { if (!noisy) 0f else if (it % 10 == 0) -0.002f else -0.0003f })
        }

        fun make(edit: Edit) {
            if (edit == Edit.DELETE) pipeline.forgetSpeakerName(reader.name)
            pipeline.setSpeakerProfiles(if (edit == Edit.DELETE) others else listOf(reader.copy(hidden = false)) + others)
        }

        fun interrupt(boundary: Break) {
            if (boundary == Break.CLEAR) {
                pipeline.clearTranscript()
                states.clear()
                alerts.clear()
                return
            }
            pipeline.systemInterruptionChanged(active = true)
            pipeline.systemInterruptionChanged(active = false)
        }

        suspend fun loseHome() {
            home.endStream(throwing = EngineUnavailability(EngineUnavailability.Kind.HomeServerUnreachable, "gone"))
            assertTrue(eventually { pipeline.isCoveringForCloud && pipeline.phase == PipelinePhase.Listening })
            // The replay comes first, so this marks its end.
            audio.push(FloatArray(1_600) { 0.0001f })
            position += 1_600
            assertTrue(eventually { phone.samplesSeen.lastOrNull() == 0.0001f })
            engine = phone
            origin = position - phone.samplesSeen.size
        }

        /**
         * Speech bounds as the phone's recognizer gives them: a line ends
         * 0.3 s into the quiet after it.
         */
        fun write(text: String, speech: IntRange, id: UUID = UUID.randomUUID(), final: Boolean = true) {
            val before = pipeline.stats.tokensReceived
            engine.emit(TranscriptToken(
                id, text, final, scope.virtualNow(),
                speechStartSample = (speech.first - origin).takeIf { timed },
                speechEndSample = (minOf(speech.last + 1 + 4_800, position) - origin).takeIf { timed },
            ))
            scope.testScheduler.runCurrent()
            assertEquals(before + 1, pipeline.stats.tokensReceived)
        }

        /**
         * One line over everything the backup was given. It has none to
         * write if that was all silence.
         */
        fun writeAllHeard(text: String) {
            val heard = phone.samplesSeen
            val first = heard.indexOfFirst { abs(it) > 0.01f }
            if (first >= 0) write(text, origin + first..origin + heard.indexOfLast { abs(it) > 0.01f })
        }

        fun answer(text: String) {
            val speech = talk(-0.5f, 4_800)
            quiet(8)
            write(text, speech)
        }

        /** Longer than any line is held. The microphone goes on meanwhile. */
        fun waitOut() = repeat(2) {
            scope.testScheduler.advanceTimeBy(4_100)
            scope.testScheduler.runCurrent()
            quiet(1)
        }

        fun expect(vararg texts: String) {
            assertEquals(texts.toList(), lines())
            assertEquals(mentions(), alerts)
        }

        /** One alert for each time the name is on screen. */
        private fun mentions() = pipeline.segments.flatMap { line -> line.text.split(" ").filter { it == "Dana" }.map { line.id } }

        fun finish(
            vararg texts: String, draft: String? = null, drafts: List<String> = listOfNotNull(draft), counted: Boolean = true,
        ) {
            expect(*texts)
            pipeline.pause()
            assertTrue(states.all { it == texts.take(it.size) || it.last() in drafts }, "$states")
            assertEquals(mentions(), pipeline.keywordHits.map { it.segmentID })
            val record = TranscriptSessionRecord.make(
                from = pipeline.segments, speakerName = { null }, id = UUID.randomUUID(),
                startedAt = 0.0, endedAt = scope.virtualNow(), engine = engine.kind, modelVariant = null, inputName = null,
            )
            assertEquals(texts.toList(), record.segments.map { it.text })
            if (counted) assertEquals(texts.size, pipeline.committedLineCount)
        }
    }

    /**
     * Same speaker direction, shared voice features and independent noise. The
     * first sample of a window says how much it sounds like the saved voice.
     */
    private class ScoredVoice(private val scores: List<Float>) : SpeakerEmbedding {
        override val embeddingLength = 512

        override fun embed(samples: FloatArray, sampleRate: Double) = FloatArray(512).apply {
            val x = samples.first()
            val index = scores.indexOf(x)
            if (index < 0) {
                this[1] = 1f
                return@apply
            }
            val y = if (index == 1) 0.45f else 0.50f
            this[0] = x
            this[1] = y
            this[index + 2] = sqrt(1f - x * x - y * y)
        }
    }
}
