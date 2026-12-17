package com.arbelonson.ozen.core

import java.io.File
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.Socket
import java.util.UUID
import kotlin.math.PI
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.math.sqrt
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.Duration.Companion.seconds
import kotlin.time.TimeSource
import kotlinx.coroutines.cancelChildren
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.buffer
import kotlinx.coroutines.flow.channelFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import org.junit.jupiter.api.Tag

private const val RATE = 16_000
private const val CHUNK = RATE / 10
private const val WORD = RATE * 3 / 10
private const val WORD_GAP = RATE / 5
private const val WORDS_PER_LINE = 6
private const val BASE_HZ = 400
private const val STEP_HZ = 10

/** Endless talk: each word is a tone whose pitch is its number, so a lost or doubled word shows. */
private class ToneTalk(private val lineGap: Int) {
    private var position = 0
    private val line = WORDS_PER_LINE * (WORD + WORD_GAP) - WORD_GAP + lineGap
    @Volatile var stopAfterLine = false
    @Volatile var finished = false
        private set
    @Volatile var wordsSaid = 0
        private set

    fun next(): FloatArray = FloatArray(CHUNK) {
        val inLine = position % line
        if (inLine == 0 && stopAfterLine) finished = true
        if (finished) return@FloatArray 0f
        position++
        val slot = inLine / (WORD + WORD_GAP)
        val inWord = inLine % (WORD + WORD_GAP)
        if (slot >= WORDS_PER_LINE || inWord >= WORD) return@FloatArray 0f
        val word = (position - 1) / line * WORDS_PER_LINE + slot
        wordsSaid = maxOf(wordsSaid, word + 1)
        check(BASE_HZ + STEP_HZ * word < RATE / 2) { "word $word has no tone of its own at $RATE Hz" }
        (0.3 * sin(2 * PI * (BASE_HZ + STEP_HZ * word) * inWord / RATE)).toFloat()
    }

    val isMidSentence: Boolean get() = position % line in (2 * (WORD + WORD_GAP) + WORD / 2)..(3 * (WORD + WORD_GAP))
}

private fun toneWords(audio: FloatArray): List<String> {
    val frame = 320
    val words = ArrayList<String>()
    var start = -1
    for (i in 0..audio.size / frame) {
        val loud = i < audio.size / frame && sqrt((i * frame until (i + 1) * frame).sumOf { (audio[it] * audio[it]).toDouble() } / frame) > 0.02
        if (loud && start < 0) start = i
        if (!loud && start >= 0) {
            if (i - start >= 7) {
                var crossings = 0
                var first = -1
                var last = -1
                for (s in start * frame + 1 until i * frame) {
                    if (audio[s - 1] < 0 && audio[s] >= 0) {
                        if (first < 0) first = s else crossings++
                        last = s
                    }
                }
                if (crossings > 0) words.add("w${((crossings.toDouble() * RATE / (last - first) - BASE_HZ) / STEP_HZ).roundToInt()}")
            }
            start = -1
        }
    }
    return words
}

/** The phone's own model, standing in: it ends a line at a 0.7 s pause, as the real one does. */
private class TonePhoneEngine : TranscriptionEngine {
    override val kind = TranscriptionEngineKind.WhisperKit
    override val reportsSpeechPositions = true

    override suspend fun prepare(languageCode: String, progress: (EnginePreparationProgress) -> Unit): EngineAvailability {
        delay(LOAD_SECONDS.seconds)
        return EngineAvailability.Available
    }

    override suspend fun hasModelOnPhone() = true

    override suspend fun setVocabulary(terms: List<String>) {}

    override fun stream(languageCode: String, audio: Flow<FloatArray>): Flow<TranscriptToken> = channelFlow {
        val waiting = Channel<FloatArray>(Channel.UNLIMITED)
        launch {
            audio.collect { waiting.send(it) }
            waiting.close()
        }
        var heard = FloatArray(0)
        var id = UUID.randomUUID()
        var shown = ""
        var gone = 0
        suspend fun say(words: FloatArray, final: Boolean) {
            val text = toneWords(words).joinToString(" ")
            if (text.isNotEmpty() && (final || text != shown)) {
                shown = text
                send(TranscriptToken(utteranceID = id, text = text, isFinal = final, timestamp = System.currentTimeMillis() / 1000.0, speechEndSample = gone + words.size))
            }
        }
        for (first in waiting) {
            heard += first
            while (true) heard += waiting.tryReceive().getOrNull() ?: break
            while (true) {
                val end = pauseEnd(heard) ?: break
                say(heard.copyOfRange(0, end), final = true)
                heard = heard.copyOfRange(end, heard.size)
                gone += end
                id = UUID.randomUUID()
                shown = ""
            }
            say(heard, final = false)
        }
        say(heard, final = true)
    }.buffer(Channel.UNLIMITED)

    private fun pauseEnd(audio: FloatArray): Int? {
        var spoke = false
        var quiet = 0
        for (i in audio.indices) {
            if (audio[i] > 0.02f || audio[i] < -0.02f) {
                spoke = true
                quiet = 0
            } else if (spoke && ++quiet == RATE * 7 / 10) {
                return i + 1
            }
        }
        return null
    }

    companion object {
        const val LOAD_SECONDS = 2
    }
}

/** The real server from this checkout, with a tone reader in place of the speech model. */
private class ToneServer(private val port: Int, private val code: String) {
    private val script = File(System.getProperty("ozen.repo"), "scripts/home-server-kill/tone_server.py")
    private val log = File.createTempFile("ozen-kill-server", ".log").apply { deleteOnExit() }
    private var process: Process? = null

    fun start() {
        val builder = ProcessBuilder(System.getenv("OZEN_PYTHON") ?: "python3", script.path, "$port")
        builder.environment()["OZEN_TOKEN"] = code
        builder.redirectErrorStream(true).redirectOutput(ProcessBuilder.Redirect.appendTo(log))
        process = builder.start()
        val deadline = TimeSource.Monotonic.markNow() + 30.seconds
        while (runCatching { Socket().use { it.connect(InetSocketAddress("127.0.0.1", port), 200) } }.isFailure) {
            check(process!!.isAlive && deadline.hasNotPassedNow()) { "the server did not start:\n${log.readText()}" }
            Thread.sleep(20)
        }
    }

    fun signal(name: String) {
        check(ProcessBuilder("kill", "-$name", "${process!!.pid()}").start().waitFor() == 0)
    }

    fun end() {
        process?.destroyForcibly()?.waitFor()
    }
}

private data class Run(val lineGap: Int, val failure: String, val recheckSeconds: Double?, val downSeconds: Double)

@Tag("home-server-kill")
class HomeServerKillTest {
    private fun setting(name: String): String? = System.getProperty("ozen.kill.$name")?.takeIf { it.isNotEmpty() }

    @Test
    fun `killing the home computer mid-sentence and starting it again loses and doubles no words`() {
        val run = Run(
            lineGap = ((setting("lineGap")?.toDouble() ?: 3.0) * RATE).toInt(),
            failure = setting("failure") ?: "KILL",
            recheckSeconds = setting("recheck")?.toDouble(),
            downSeconds = setting("down")?.toDouble() ?: 8.0,
        )
        val port = ServerSocket(0).use { it.localPort }
        val code = UUID.randomUUID().toString()
        val server = ToneServer(port, code)
        server.start()
        try {
            runBlocking {
                session(run, server, port, code)
                coroutineContext.cancelChildren()
            }
        } finally {
            server.end()
        }
    }

    private suspend fun kotlinx.coroutines.CoroutineScope.session(run: Run, server: ToneServer, port: Int, code: String) {
        val audio = FakeAudioCapturer()
        val talk = ToneTalk(run.lineGap)
        val captions = CaptionPipeline(
            scope = this,
            audio = audio,
            engineFactory = { settings ->
                if (settings.engine == TranscriptionEngineKind.HomeServer) {
                    HomeServerEngine(settings.homeServerAddress, { code }, WebSocketConnector())
                } else {
                    TonePhoneEngine()
                }
            },
            embedder = FakeEmbedder(),
            recovery = AutoRecoveryPolicy.disabled(),
        )
        run.recheckSeconds?.let { captions.homeServerRecheckSeconds = it }
        val clock = TimeSource.Monotonic.markNow()
        fun note(text: String) = println("%7.2f s  %s".format(clock.elapsedNow().inWholeMilliseconds / 1000.0, text))
        captions.onEvent = { note(it.description) }
        suspend fun waitFor(what: String, seconds: Int, done: () -> Boolean): Double {
            val from = TimeSource.Monotonic.markNow()
            assertTrue(eventually(seconds.seconds, done), "$what: still ${captions.phase} on ${captions.activeEngineKind}")
            return from.elapsedNow().inWholeMilliseconds / 1000.0
        }
        fun listening(on: TranscriptionEngineKind) = captions.phase == PipelinePhase.Listening && captions.activeEngineKind == on

        val settings = AppSettings.default
        settings.engine = TranscriptionEngineKind.HomeServer
        settings.homeServerAddress = "127.0.0.1:$port"
        captions.start(settings)
        waitFor("captions from the computer", 15) { listening(TranscriptionEngineKind.HomeServer) }
        launch {
            val from = TimeSource.Monotonic.markNow()
            var sent = 0
            while (true) {
                audio.push(talk.next())
                sent++
                delay((100 * sent).milliseconds - from.elapsedNow())
            }
        }
        delay(10.seconds)
        waitFor("the middle of a sentence", 10) { talk.isMidSentence }
        note("SIG${run.failure} to the server, word ${talk.wordsSaid} being said")
        server.signal(run.failure)
        val toPhone = waitFor("captions from the phone", 40) { listening(TranscriptionEngineKind.WhisperKit) }
        val wordsAtCover = talk.wordsSaid
        waitFor("the phone captioning what is said", 30) { words(captions).any { it >= wordsAtCover } }
        delay(run.downSeconds.seconds)
        if (run.failure == "STOP") server.signal("CONT") else {
            server.end()
            server.start()
        }
        note("the server answers again")
        val back = waitFor("captions from the computer again", 300) { listening(TranscriptionEngineKind.HomeServer) }
        delay(10.seconds)
        talk.stopAfterLine = true
        waitFor("the last line", 10) { talk.finished }
        delay(3.seconds)

        val heard = words(captions)
        val said = (0 until talk.wordsSaid).toList()
        val missing = said - heard.toSet()
        val doubled = heard.groupingBy { it }.eachCount().filterValues { it > 1 }.keys
        captions.segments.forEach { note("line: ${it.text}${if (it.isCommitted) "" else " (open)"}") }
        captions.stop()
        println("fallback to the phone: $toPhone s (the stand-in model takes ${TonePhoneEngine.LOAD_SECONDS} s of it to load)")
        println("server answering to captions on it again: $back s")
        println("words said: ${said.size}, caption lines: ${captions.segments.size}, missing: $missing, doubled: $doubled")
        assertEquals(said, heard)
    }

    private fun words(captions: CaptionPipeline): List<Int> =
        captions.segments.flatMap { segment -> Regex("w(\\d+)").findAll(segment.text).map { it.groupValues[1].toInt() }.toList() }
}
