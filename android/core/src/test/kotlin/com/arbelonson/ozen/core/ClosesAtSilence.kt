package com.arbelonson.ozen.core

import java.io.IOException
import java.net.URI
import java.util.UUID
import kotlin.math.roundToInt
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.awaitCancellation

/**
 * What a recognizer does with speech, as the real ones do: a guess while
 * someone talks, with the newest word still missing, and the finished line
 * only at 0.7 s of silence or at the end of the sound. A word is a chunk of
 * one loudness ([Words.sound]).
 */
private class SpokenLine {
    private var words = emptyList<String>()
    private var last = 0f
    private var quiet = 0
    var heard = 0
        private set
    private var spokenTo = 0

    /** [end] is where its last word ended. */
    class News(val text: String, val isFinal: Boolean, val end: Int)

    fun hear(samples: FloatArray): List<News> = buildList {
        for (sample in samples) {
            heard += 1
            if (sample != 0f) spokenTo = heard
            if (sample == 0f) {
                last = 0f
                quiet += 1
                if (quiet == SILENCE) addAll(end())
            } else if (sample != last) {
                last = sample
                quiet = 0
                words = words + Words.at(sample)
                if (words.size > 1) add(News(words.dropLast(1).joinToString(" "), isFinal = false, end = heard - 1))
            }
        }
    }

    fun end(): List<News> {
        val said = words
        words = emptyList()
        return if (said.isEmpty()) emptyList() else listOf(News(said.joinToString(" "), isFinal = true, end = spokenTo))
    }

    private companion object {
        const val SILENCE = 11_200
    }
}

internal object Words {
    private val all = listOf("", "see", "you", "tomorrow", "good", "evening", "hello", "savta")

    const val COUGH = "noise"

    /** Anything louder is the room, which says nothing, or a cough. */
    fun at(level: Float): String = all.getOrElse((level * 64).roundToInt()) { COUGH }

    fun sound(words: String): List<FloatArray> = words.split(" ").map { word -> FloatArray(1_600) { all.indexOf(word) / 64f } }
}

/** A recognizer on the phone or in the cloud that closes a line that way. */
internal class ClosesAtSilence(
    override val kind: TranscriptionEngineKind = TranscriptionEngineKind.WhisperKit,
    private val afterTheEnd: AfterTheEnd = AfterTheEnd.Finishes,
    private val loading: PrepareGate? = null,
    private val loadingShows: EnginePreparationProgress.Stage = EnginePreparationProgress.Stage.LoadingModel,
    /** Its model isn't on the phone. */
    private val isMissing: Boolean = false,
    /** Holds the first look at the sound it was given. */
    private val reading: PrepareGate? = null,
    /** Holds what the end of the sound brings: the last pass takes a while. */
    private val lastPass: PrepareGate? = null,
    /** How many samples its first streams read before they hang, one after the other. */
    private val readsOnly: List<Int> = emptyList(),
    /** Whether it says where its lines end. */
    override val reportsSpeechPositions: Boolean = false,
) : TranscriptionEngine {
    enum class AfterTheEnd { Finishes, StaysOpen, SaysNothing }

    val samplesSeen = mutableListOf<Float>()
    var streamsStarted = 0
        private set

    /** How many streams were told that no more sound comes. */
    var toldTheEnd = 0
        private set

    private var report: ((EnginePreparationProgress) -> Unit)? = null

    /** How far the loading is, as a download says again and again. */
    fun showsAgain() = report?.invoke(EnginePreparationProgress(loadingShows))

    override suspend fun setVocabulary(terms: List<String>) {}

    override suspend fun pendingDownloadMegabytes(): Int? = if (isMissing) 500 else null

    override suspend fun prepare(languageCode: String, progress: (EnginePreparationProgress) -> Unit): EngineAvailability {
        report = progress
        showsAgain()
        loading?.wait()
        return EngineAvailability.Available
    }

    override fun stream(languageCode: String, audio: Flow<FloatArray>): Flow<TranscriptToken> = flow {
        val most = readsOnly.getOrElse(streamsStarted) { Int.MAX_VALUE }
        streamsStarted += 1
        val line = SpokenLine()
        var id = UUID.randomUUID()
        suspend fun write(news: List<SpokenLine.News>) = news.forEach {
            val end = if (it.isFinal && reportsSpeechPositions) it.end else null
            emit(TranscriptToken(utteranceID = id, text = it.text, isFinal = it.isFinal, timestamp = 1_000.0, speechEndSample = end))
            if (it.isFinal) id = UUID.randomUUID()
        }
        reading?.wait()
        if (most == 0) awaitCancellation()
        audio.collect { chunk ->
            chunk.forEach(samplesSeen::add)
            write(line.hear(chunk))
            if (line.heard >= most) awaitCancellation()
        }
        toldTheEnd += 1
        lastPass?.wait()
        if (afterTheEnd == AfterTheEnd.SaysNothing) awaitCancellation()
        write(line.end())
        if (afterTheEnd == AfterTheEnd.StaysOpen) awaitCancellation()
    }
}

/** An engine that goes by the machine's time, in a test that goes by its own. */
internal class OnTestTime(private val engine: TranscriptionEngine, private val now: () -> Double) : TranscriptionEngine by engine {
    override fun stream(languageCode: String, audio: Flow<FloatArray>): Flow<TranscriptToken> =
        engine.stream(languageCode, audio).map { it.copy(timestamp = now()) }
}

/**
 * The home computer's end of the captions' own connection, for the real
 * [HomeServerEngine]: it too writes a line down at a silence, or when it is
 * told `end`, and then closes. A connection that is just gone finishes
 * nothing.
 */
internal class ListeningComputer(
    private val atTheEnd: AtTheEnd = AtTheEnd.Answers,
    /** Whether its answers say how far in the sound they reach, as those of every computer since 0.2.31 do. */
    private val tellsHowFar: Boolean = true,
    private val lastPass: PrepareGate? = null,
) : HomeServerConnecting {
    /** What becomes of the connection once it is told `end`. */
    enum class AtTheEnd {
        Answers,
        Breaks,
        GoesAway,

        /** It is slow, has said nothing by then, and breaks after its first answer. */
        AnswersOnce,

        /** It has answered everything, and then the connection breaks. */
        AnswersAndBreaks,

        /** It answers and doesn't close. */
        StaysConnected,

        /** The same, but it has said nothing by then, and its last answer waits for `lastPass`. */
        StaysConnectedAndIsSlow,
        ;

        val isSlow: Boolean get() = this == AnswersOnce || this == StaysConnectedAndIsSlow
    }

    private val opened = mutableListOf<Socket>()
    private var isGone = false
    private var hasBeenGone = false

    override suspend fun open(url: URI): HomeServerSocket {
        if (isGone) throw IOException("nobody there")
        val how = if (hasBeenGone) AtTheEnd.Answers else atTheEnd
        return Socket(how, tellsHowFar, lastPass) {
            isGone = true
            hasBeenGone = true
        }.also(opened::add)
    }

    fun comesBack() {
        isGone = false
    }

    /** The Wi-Fi drops: every connection is gone, and none can be made. */
    suspend fun vanish() {
        isGone = true
        opened.forEach { it.close() }
    }

    private class Socket(
        private val atTheEnd: AtTheEnd,
        private val tellsHowFar: Boolean,
        private val lastPass: PrepareGate?,
        private val gone: () -> Unit,
    ) : HomeServerSocket {
        private val line = SpokenLine()
        private var number = 0
        private val late = mutableListOf<String>()
        private val frames = Channel<String>(Channel.UNLIMITED)
        private var isClosed = false
        private var closing: Exception = IOException("closed")

        override suspend fun send(text: String) {
            if (isClosed) throw IOException("closed")
            if (""""type":"hello"""" in text) frames.trySend("""{"type":"ready","model":"ivrit","version":1}""")
            if (text == HomeServer.END) {
                when (atTheEnd) {
                    AtTheEnd.StaysConnected -> return write(line.end())
                    AtTheEnd.StaysConnectedAndIsSlow -> {
                        write(line.end())
                        late.dropLast(1).forEach(frames::trySend)
                        lastPass?.wait()
                        late.lastOrNull()?.let(frames::trySend)
                        return
                    }
                    AtTheEnd.Answers -> {
                        write(line.end())
                        closing = SocketClosed(1_000, "")
                    }
                    AtTheEnd.Breaks -> gone()
                    AtTheEnd.AnswersAndBreaks -> {
                        write(line.end())
                        gone()
                    }
                    AtTheEnd.AnswersOnce -> {
                        write(line.end())
                        late.firstOrNull()?.let(frames::trySend)
                        gone()
                    }
                    AtTheEnd.GoesAway -> {
                        gone()
                        closing = SocketClosed(1_001, "going away")
                    }
                }
                close()
            }
        }

        override suspend fun send(data: ByteArray) {
            if (isClosed) throw IOException("closed")
            write(line.hear(CallPCM.samples(data) ?: FloatArray(0)))
        }

        /** It finds no words in a cough, and says so. */
        private fun write(news: List<SpokenLine.News>) = news.forEach {
            val text = if (it.text == Words.COUGH) "" else it.text
            val reach = if (tellsHowFar) ""","end_s":${it.end / 16_000.0}""" else ""
            val frame = """{"type":"text","utterance":$number,"text":"$text","final":${it.isFinal},"confidence":0.9$reach}"""
            if (!atTheEnd.isSlow) frames.trySend(frame) else if (it.isFinal) late += frame
            if (it.isFinal) number += 1
        }

        override suspend fun receive(): String = frames.receive()

        override suspend fun ping() {
            if (isClosed) throw IOException("closed")
        }

        override suspend fun close() {
            isClosed = true
            frames.close(closing)
        }
    }
}
