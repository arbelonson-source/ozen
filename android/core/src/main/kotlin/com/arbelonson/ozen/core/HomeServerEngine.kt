package com.arbelonson.ozen.core

import java.net.URI
import java.util.UUID
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import kotlin.coroutines.cancellation.CancellationException
import kotlin.time.Duration
import kotlin.time.Duration.Companion.seconds
import kotlin.time.TimeMark
import kotlin.time.TimeSource
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.async
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.channels.SendChannel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.takeWhile
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.selects.select
import kotlinx.coroutines.supervisorScope
import kotlinx.coroutines.withContext

/**
 * Live captions from the family's own GPU computer (see `HomeServer`).
 * The server decides where lines start and end, exactly as the phone's
 * Whisper engine would; this side only streams the microphone and turns
 * each reply into a token for the line it belongs to.
 *
 * Anything that stops the server being reachable (no answer to the
 * hello, the connection dropping mid-sentence) ends the stream with
 * `homeServerUnreachable`, which `CloudCover` answers by carrying on with
 * the phone's own model; a pairing code the server turns down ends it
 * with `homeServerRejected`, which only a person can fix.
 *
 * The state a Swift actor would guard is behind one lock that is never
 * held across a suspension. [timeSource] measures the approval, the
 * pings and the handshake; tests hand in the test scheduler's. A socket's
 * calls are expected to end when the calling coroutine is cancelled.
 */
class HomeServerEngine(
    val address: String,
    private val token: () -> String?,
    private val connector: HomeServerConnecting,
    private val handshakeSeconds: Double = DEFAULT_HANDSHAKE_SECONDS,
    private val client: String = "",
    private val stallSeconds: Double = 35.0,
    private val pingSeconds: Double = 5.0,
    private val pongSeconds: Double = 8.0,
    private val beam: Int? = null,
    private val approvalSeconds: Double = DEFAULT_APPROVAL_SECONDS,
    private val timeSource: TimeSource = TimeSource.Monotonic,
    private val certificatePin: String? = null,
    private val droppedLines: DroppedLines = DroppedLines.shared,
    /** Told what release the computer says it runs, at each hello it answers. */
    private val onRelease: (address: String, release: String?) -> Unit = { _, _ -> },
    /** True while a pairing code is saved on the phone, also when [token] gives none because it would not open just now. */
    private val codeKept: () -> Boolean = { false },
) : TranscriptionEngine {
    override val kind: TranscriptionEngineKind = TranscriptionEngineKind.HomeServer

    /** Voice checks and resumed history need the time of the speech, even for late replies. */
    @Volatile
    internal var includeSpeechBounds = false

    private val pairingCode = token()

    internal fun hasCurrentCode(): Boolean = pairingCode == token()

    private class Target(val url: URI, val token: String, val pin: String?)

    private val lock = Any()
    private var speechDetector = EnergyVoiceDetector.forWhisperLines()
    private var samplesSent = 0
    private val speechBlock = FloatArray(EnergyVoiceDetector.BLOCK_SAMPLES)
    private var blockFill = 0
    private var answeredInBlock = 0
    private var speechSinceReply = 0

    // Where the last speech that was sent ended, and how far the finished
    // lines reach: what lies between has no answer yet. Null until a line
    // says how far it reaches. A computer that never does (all since 0.2.31
    // do) answers all that was sent with any answer.
    private var lastSpeechSent = 0
    private var answeredThrough: Int? = null
    private val owesAnswer: Boolean get() = answeredThrough?.let { lastSpeechSent > it + 8 } ?: (speechSinceReply > 0)

    // Another one for each stream: what a connection that is still closing
    // says must not count for the sound of the next. Zero is none.
    @Volatile private var wordless = AtomicInteger()
    override val wordlessThrough: Int? get() = wordless.get().takeIf { it > 0 }
    private var stalled = false
    private var pingSentAt: TimeMark? = null
    private var pongLost = false
    private var vocabulary: List<String> = emptyList()
    private var echo: PromptEchoDetector? = null
    private val filter = WhisperResultFilter()
    private var liveSocket: HomeServerSocket? = null

    /** Which run `liveSocket` belongs to, so only that run unhooks it. */
    private var liveSocketRun: UUID? = null
    private var verified: Target? = null

    /**
     * The last time the computer answered anything. An approval older
     * than `approvalSeconds` is checked again: trusted the next morning,
     * a computer that went to sleep overnight showed "Listening" for the
     * handshake's 5 s, and what was said then was thrown away when the
     * phone's model took over. Shorter than the minute between switch-back
     * checks (`CaptionPipeline.homeServerRecheckSeconds`), so each check
     * really asks the computer and the restart right after one trusts a
     * fresh answer, not one from a check a minute before. The closer checks
     * right after a fall-back call [forgetVerified] first.
     */
    private var lastHeardAt: TimeMark? = null
    private var endSent = false

    override suspend fun setVocabulary(terms: List<String>) {
        val detector = PromptEchoDetector(terms)
        val socket = synchronized(lock) {
            vocabulary = terms
            echo = if (detector.isEmpty) null else detector
            liveSocket
        }
        if (socket != null) {
            sendIgnoringFailure { socket.send(HomeServer.vocabularyUpdate(terms)) }
        }
    }

    override suspend fun prepare(languageCode: String, progress: (EnginePreparationProgress) -> Unit): EngineAvailability {
        progress(EnginePreparationProgress(EnginePreparationProgress.Stage.CheckingSupport))
        val target = try {
            destination()
        } catch (why: EngineUnavailability) {
            return EngineAvailability.Unavailable(why)
        }
        val trusted = synchronized(lock) {
            val known = verified
            val heard = lastHeardAt
            known != null && known.url == target.url && known.token == target.token && known.pin == target.pin &&
                heard != null && heard.elapsedNow() < approvalSeconds.seconds
        }
        if (trusted) return EngineAvailability.Available
        return try {
            val socket = handshake(target, languageCode, "check", currentVocabulary())
            withContext(NonCancellable) { socket.close() }
            synchronized(lock) {
                verified = target
                lastHeardAt = timeSource.markNow()
            }
            EngineAvailability.Available
        } catch (error: CancellationException) {
            throw error
        } catch (why: EngineUnavailability) {
            EngineAvailability.Unavailable(why)
        } catch (error: Exception) {
            EngineAvailability.Unavailable(EngineUnavailability.homeServerUnreachable("$error"))
        }
    }

    override fun stream(languageCode: String, audio: Flow<FloatArray>): Flow<TranscriptToken> {
        val wordless = AtomicInteger()
        this.wordless = wordless
        return tokenFlow { tokens -> run(languageCode, audio, tokens, wordless) }
    }

    /**
     * Sends a diagnostics report to the server, which keeps it in its
     * reports folder. True once the server says it was saved.
     */
    suspend fun sendReport(text: String, languageCode: String): Boolean {
        val target = try {
            destination()
        } catch (why: EngineUnavailability) {
            return false
        }
        val socket = try {
            handshake(target, languageCode, "report", currentVocabulary())
        } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) {
            return false
        }
        try {
            try {
                socket.send(HomeServer.report(text))
            } catch (error: CancellationException) {
                throw error
            } catch (error: Exception) {
                return false
            }
            val reply = try {
                firstReply(socket, handshakeSeconds)
            } catch (error: CancellationException) {
                throw error
            } catch (error: Exception) {
                return false
            }
            return HomeServerMessage.parse(reply) is HomeServerMessage.ReportSaved
        } finally {
            withContext(NonCancellable) { socket.close() }
        }
    }

    override suspend fun diagnosticsSummary(): String? = "home server $address"

    private fun currentVocabulary(): List<String> = synchronized(lock) { vocabulary }

    /** The next [prepare] asks the computer again however lately it answered. */
    internal fun forgetVerified() {
        synchronized(lock) { verified = null }
    }

    // MARK: - Streaming

    private suspend fun run(languageCode: String, audio: Flow<FloatArray>, tokens: SendChannel<TranscriptToken>, wordless: AtomicInteger) {
        val target = destination()
        val helloVocabulary = currentVocabulary()
        val socket = try {
            handshake(target, languageCode, "captions", helloVocabulary)
        } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) {
            forgetVerified()
            throw (error as? EngineUnavailability) ?: EngineUnavailability.homeServerUnreachable("$error")
        }
        val run = UUID.randomUUID()
        val changed = synchronized(lock) {
            liveSocket = socket
            liveSocketRun = run
            lastHeardAt = timeSource.markNow()
            vocabulary != helloVocabulary
        }
        // A name added while the hello waited for its answer found no live
        // socket to send on; the server would keep the old list all session.
        if (changed) {
            sendIgnoringFailure { socket.send(HomeServer.vocabularyUpdate(currentVocabulary())) }
        }
        synchronized(lock) {
            endSent = false
            stalled = false
            pongLost = false
            pingSentAt = null
            samplesSent = 0
            blockFill = 0
            answeredInBlock = 0
            speechSinceReply = 0
            lastSpeechSent = 0
            answeredThrough = null
            speechDetector = EnergyVoiceDetector.forWhisperLines()
        }
        // Not children of this call, as the Swift engine's tasks are not: a
        // send that does not end when cancelled must not hold the stream up.
        val workers = CoroutineScope(currentCoroutineContext().minusKey(Job))
        val sender = workers.launch {
            var stopped = false
            audio.takeWhile { chunk ->
                ensureActive()
                val pcm = HomeServer.pcm16(chunk)
                // A reply can reach receive() before send() resumes.
                noteSending(pcm)
                sendIgnoringFailure { socket.send(pcm) }
                ensureActive()
                if (noReplyAfterSpeech()) {
                    stopped = true
                    false
                } else {
                    true
                }
            }.collect { }
            if (stopped) {
                withContext(NonCancellable) { socket.close() }
                return@launch
            }
            // Marked before it is sent, as the cloud engine does: the server
            // closes the connection as soon as it has answered the last words.
            markEndSent()
            sendIgnoringFailure { socket.send(HomeServer.END) }
        }
        val heartbeat = workers.launch {
            var nextCheck = pingSeconds.seconds
            while (isActive) {
                delay(nextCheck)
                nextCheck = pingSeconds.seconds
                when (val step = heartbeatStep()) {
                    is HeartbeatStep.Wait -> {
                        // Checked again when the answer is overdue, not a whole
                        // ping later: that made 8 s mean 10, and 15 for a
                        // computer that hung just after answering.
                        nextCheck = minOf(nextCheck, step.overdueIn)
                    }
                    HeartbeatStep.Lost -> {
                        withContext(NonCancellable) { socket.close() }
                        return@launch
                    }
                    HeartbeatStep.Ping -> workers.launch {
                        sendIgnoringFailure {
                            socket.ping()
                            notePong()
                        }
                    }
                }
            }
        }
        // Stopping captions cancels this call, but a socket's receive
        // doesn't notice cancellation: without the close the connection
        // (and the receive loop) would stay open for as long as the server did.
        val stopping = AtomicBoolean(false)
        val receiver = workers.async { receive(socket, run, tokens, stopping, filter.forSpeech(languageCode), wordless) }
        try {
            receiver.await()
        } catch (error: CancellationException) {
            stopping.set(true)
            withContext(NonCancellable) { socket.close() }
            throw error
        } finally {
            sender.cancel()
            heartbeat.cancel()
        }
    }

    private suspend fun receive(
        socket: HomeServerSocket,
        run: UUID,
        tokens: SendChannel<TranscriptToken>,
        stopping: AtomicBoolean,
        speechFilter: WhisperResultFilter,
        wordless: AtomicInteger,
    ) {
        val ids = HashMap<Long, UUID>()
        val shown = HashMap<Long, String>()
        val spans = HashMap<Long, Pair<Int, Int>>()
        var previousEnd = 0
        var startKnown = true
        // A frame for a line that already got its final would otherwise
        // get a fresh id and show the same words again as a new line.
        var finished = HashSet<Long>()
        // An error frame the computer sends before it closes: it answered,
        // so the loss is not "can't be reached".
        var closedBecause: String? = null
        while (true) {
            val frame = try {
                socket.receive()
            } catch (error: Exception) {
                // Only its own: an old run whose connection closed late
                // unhooked the new run's, and names added after that never
                // reached the computer.
                synchronized(lock) {
                    if (liveSocketRun == run) {
                        liveSocket = null
                        liveSocketRun = null
                    }
                }
                withContext(NonCancellable) { socket.close() }
                val cancelled = stopping.get()
                // A line still showing a live guess never gets its final
                // pass now: the rest of that sentence is lost, so it is
                // marked as cut (as the cloud engine does when it gives up)
                // instead of settling as if it were finished. Stopping
                // captions cancels this call and leaves her lines as they are.
                if (!cancelled) {
                    for (number in shown.keys.sorted()) {
                        val id = ids[number] ?: continue
                        val words = shown[number]?.let { trimmingWhitespace(it) }
                        if (words.isNullOrEmpty()) continue
                        val span = if (includeSpeechBounds) spans[number] else null
                        tokens.trySend(
                            TranscriptToken(
                                utteranceID = id,
                                text = CaptionStabilizer.markingCutOff(words),
                                isFinal = true,
                                isCutOff = true,
                                timestamp = nowSeconds(),
                                speechStartSample = span?.first,
                                speechEndSample = span?.second,
                            ),
                        )
                    }
                }
                val state = synchronized(lock) {
                    // After the end the computer answers what is left and
                    // closes with 1000. A connection that breaks while an
                    // answer is still owed lost the last words: someone else
                    // has to recognize them.
                    val ended = endSent && ((error as? SocketClosed)?.code == 1_000 || (shown.isEmpty() && !owesAnswer))
                    val reason = when {
                        stalled -> "no reply for ${stallSeconds.toInt()} s of speech"
                        pongLost -> "no answer to a ping for ${pongSeconds.toInt()} s"
                        else -> null
                    }
                    if (reason != null || !(cancelled || ended)) verified = null
                    reason to ended
                }
                if (state.first != null) throw EngineUnavailability.homeServerUnreachable(state.first!!)
                if (cancelled) throw CancellationException("cancelled")
                if (state.second) return
                // Checked again for real next time: the pipeline asks
                // whether the computer is back.
                val said = closedBecause
                if (said != null) throw EngineUnavailability.homeServerUnreachable("${HomeServer.ANSWERED_WRONGLY_PREFIX}server said $said")
                throw EngineUnavailability.homeServerUnreachable("connection lost: $error")
            }
            // Only a frame the phone understands proves the server is
            // working: garbage arriving often enough would otherwise keep
            // the stall check from ever handing captions to the phone.
            val message = HomeServerMessage.parse(frame) ?: continue
            val sent = noteReply()
            if (message is HomeServerMessage.Refused && message.code.isNotEmpty()) closedBecause = message.code
            if (message !is HomeServerMessage.Text || message.utterance in finished) continue
            val number = message.utterance
            // end_s counts from the first sample sent. It rounds to milliseconds,
            // so a valid reply may be up to eight samples ahead at 16 kHz.
            val end = message.endSample?.takeIf { it.toLong() <= sent.toLong() + 8 }
                ?.coerceAtMost(sent)?.takeIf { it > previousEnd }
            val span = if (includeSpeechBounds && startKnown && end != null) previousEnd to end else null
            // A final can trim silence from a longer live pass. Only finals
            // advance the boundary, including ones that produced no words.
            if (message.isFinal) {
                message.endSample?.let { synchronized(lock) { answeredThrough = maxOf(answeredThrough ?: 0, it.toInt()) } }
                startKnown = end != null
                if (end != null) previousEnd = end
                spans.remove(number)
            } else if (span != null) {
                spans[number] = span
            }
            val id = ids[number] ?: UUID.randomUUID()
            ids[number] = id
            // The same checks the phone's own model gets: the names list
            // read back in a quiet moment, a TV sign-off, a "thanks" the
            // model barely heard. A server that sends no segments gets its
            // whole text checked as one, without Whisper's numbers.
            val echo = synchronized(lock) { echo }
            val pass = speechFilter.passText(
                message.segments ?: listOf(WhisperSegmentSummary(message.text, 0f, 0f, 1f)),
                null,
                echo,
            )
            val text = pass.text
            // A final pass that comes back empty (the model changed its
            // mind about a quiet tail) keeps what was already on screen.
            val words = if (text.isEmpty()) (shown[number] ?: "") else text
            if (message.isFinal) {
                if (text.isNotEmpty() || words.isEmpty()) droppedLines.add(pass.dropped)
                ids.remove(number)
                shown.remove(number)
                finished.add(number)
                if (finished.size > 200) finished = finished.filterTo(HashSet()) { it > number - 100 }
            } else {
                shown[number] = words
            }
            if (words.isEmpty()) {
                if (message.isFinal) message.endSample?.let { wordless.set(it.toInt().coerceAtMost(sent)) }
                continue
            }
            tokens.trySend(
                TranscriptToken(
                    utteranceID = id,
                    text = words,
                    isFinal = message.isFinal,
                    timestamp = nowSeconds(),
                    confidence = message.confidence,
                    speechStartSample = span?.first,
                    speechEndSample = span?.second,
                ),
            )
        }
    }

    private fun markEndSent() {
        synchronized(lock) { endSent = true }
    }

    /**
     * Count speech in the same blocks as the server, even when a block
     * crosses two sends. A brief noise followed by silence must never
     * turn into 35 seconds of unanswered speech.
     */
    private fun noteSending(pcm: ByteArray) = synchronized(lock) {
        val sentBefore = samplesSent
        samplesSent += pcm.size / 2
        for (offset in pcm.indices step 2) {
            val value = (pcm[offset].toInt() and 0xff) or (pcm[offset + 1].toInt() shl 8)
            speechBlock[blockFill++] = value / 32768f
            if (blockFill == speechBlock.size) {
                if (speechDetector.isSpeech(speechBlock)) {
                    speechSinceReply += blockFill - answeredInBlock
                    lastSpeechSent = sentBefore + offset / 2 + 1
                }
                blockFill = 0
                answeredInBlock = 0
            }
        }
    }

    private fun noReplyAfterSpeech(): Boolean = synchronized(lock) {
        if (speechSinceReply < stallSeconds * 16_000) return@synchronized false
        stalled = true
        true
    }

    private fun noteReply(): Int = synchronized(lock) {
        speechSinceReply = 0
        answeredInBlock = blockFill
        lastHeardAt = timeSource.markNow()
        samplesSent
    }

    /**
     * A connection that died without closing (Wi-Fi dropped under a
     * router that never says so) sends no error, and the stall check
     * only notices after `stallSeconds` of speech. The server answers a
     * ping even while it is busy on a line, so one left unanswered for
     * `pongSeconds` means the path is gone: true here closes it, and the
     * phone's own model takes over. A ping is only sent once the last
     * one was answered.
     */
    private fun heartbeatStep(): HeartbeatStep = synchronized(lock) {
        val sent = pingSentAt
        if (sent == null) {
            pingSentAt = timeSource.markNow()
            return@synchronized HeartbeatStep.Ping
        }
        val overdueIn = pongSeconds.seconds - sent.elapsedNow()
        if (overdueIn > Duration.ZERO) return@synchronized HeartbeatStep.Wait(overdueIn)
        pongLost = true
        HeartbeatStep.Lost
    }

    private sealed class HeartbeatStep {
        data object Ping : HeartbeatStep()

        data class Wait(val overdueIn: Duration) : HeartbeatStep()

        data object Lost : HeartbeatStep()
    }

    private fun notePong() {
        synchronized(lock) {
            pingSentAt = null
            lastHeardAt = timeSource.markNow()
        }
    }

    // MARK: - Connecting

    private fun destination(): Target {
        val url = HomeServer.url(address)
            ?: throw EngineUnavailability.homeServerUnreachable(if (HomeServer.needsEncryptedAddress(address)) HomeServer.NEEDS_ENCRYPTION else HomeServer.NO_ADDRESS)
        val code = pairingCode
        if (code.isNullOrEmpty()) throw missingCode()
        return Target(url, code, certificatePin)
    }

    /**
     * No code to send. With none saved, only the person can help. A saved one
     * the phone could not open just now was taken for none: nothing tried
     * again, and the person was told to pair again over a hiccup that had
     * passed a second later. It is tried again like a computer that did not answer.
     */
    private fun missingCode(): EngineUnavailability =
        if (codeKept()) EngineUnavailability.homeServerUnreachable(HomeServer.CODE_NOT_OPENED) else EngineUnavailability.homeServerRejected(HomeServer.NO_CODE)

    /**
     * Opens a connection, says hello and waits for the server's answer.
     * A server that never answers is closed after `handshakeSeconds`, so
     * a dead address doesn't leave captions waiting.
     */
    private suspend fun handshake(target: Target, languageCode: String, purpose: String, terms: List<String>): HomeServerSocket {
        val socket = try {
            if (target.pin != null) connector.openPinned(target.url, target.pin) else connector.open(target.url)
        } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) {
            if (error.isCertificateMismatch()) throw EngineUnavailability.homeServerRejected(HomeServer.PAIRING_CHANGED)
            throw HomeServer.connectionFailure(error, "could not connect: ")
        }
        try {
            // Sent inside the timed wait: a connection that never completes
            // (a computer asleep, a route that goes nowhere) holds the send
            // itself, for the system's minute rather than these seconds.
            // The hello is made only once the connection is open: opening
            // can take seconds, and a code deleted meanwhile must not be
            // sent. A replaced one is not looked up: this engine keeps the
            // code it was built with for its own computer, and the pipeline
            // builds a new engine for the new code.
            val reply = firstReply(socket, handshakeSeconds) {
                if (token().isNullOrEmpty()) throw missingCode()
                HomeServer.hello(target.token, languageCode, terms, purpose, client, beam)
            }
            return when (val message = HomeServerMessage.parse(reply)) {
                is HomeServerMessage.Ready -> socket.also { onRelease(address, message.release) }
                is HomeServerMessage.Refused ->
                    if (message.code == "unauthorized") {
                        throw EngineUnavailability.homeServerRejected("pairing code refused ${message.detail}")
                    } else if (message.code == "unsupported_language") {
                        throw EngineUnavailability.homeServerUnreachable(HomeServer.UNSUPPORTED_LANGUAGE)
                    } else {
                        throw EngineUnavailability.homeServerUnreachable("${HomeServer.ANSWERED_WRONGLY_PREFIX}server said ${message.code} ${message.detail}")
                    }
                else -> throw EngineUnavailability.homeServerUnreachable("${HomeServer.ANSWERED_WRONGLY_PREFIX}unexpected reply")
            }
        } catch (error: CancellationException) {
            withContext(NonCancellable) { socket.close() }
            throw error
        } catch (error: Exception) {
            withContext(NonCancellable) { socket.close() }
            if (error.isCertificateMismatch()) throw EngineUnavailability.homeServerRejected(HomeServer.PAIRING_CHANGED)
            throw (error as? EngineUnavailability) ?: HomeServer.connectionFailure(error)
        }
    }

    private fun Throwable.isCertificateMismatch(): Boolean =
        generateSequence(this) { it.cause }.any { it.message == PinnedTrustManager.MISMATCH }

    private suspend fun firstReply(socket: HomeServerSocket, seconds: Double, after: (() -> String)? = null): String = supervisorScope {
        val reply = async {
            if (after != null) {
                socket.opened()
                socket.send(after())
            }
            socket.receive()
        }
        val timer = async<String> {
            delay(seconds.seconds)
            // Closing is what makes a receive that ignores
            // cancellation give up.
            withContext(NonCancellable) { socket.close() }
            throw EngineUnavailability.homeServerUnreachable("no answer within $seconds s")
        }
        try {
            select {
                reply.onAwait { it }
                timer.onAwait { it }
            }
        } finally {
            reply.cancel()
            timer.cancel()
        }
    }

    companion object {
        const val DEFAULT_APPROVAL_SECONDS: Double = 30.0
        const val DEFAULT_HANDSHAKE_SECONDS: Double = 5.0
    }
}

private suspend fun sendIgnoringFailure(send: suspend () -> Unit) {
    try {
        send()
    } catch (error: CancellationException) {
        throw error
    } catch (error: Exception) {
    }
}

private fun nowSeconds(): Double = System.currentTimeMillis() / 1000.0

private fun trimmingWhitespace(text: String): String {
    val scalars = text.codePoints().toArray()
    var from = 0
    var to = scalars.size
    fun isSpace(scalar: Int) = Character.getType(scalar).toByte() == Character.SPACE_SEPARATOR || scalar == 0x09
    while (from < to && isSpace(scalars[from])) from++
    while (to > from && isSpace(scalars[to - 1])) to--
    return String(scalars, from, to - from)
}

private fun tokenFlow(run: suspend (SendChannel<TranscriptToken>) -> Unit): Flow<TranscriptToken> = flow {
    val tokens = Channel<TranscriptToken>(Channel.UNLIMITED)
    coroutineScope {
        val producer = launch {
            try {
                run(tokens)
                tokens.close()
            } catch (error: CancellationException) {
                tokens.close()
                throw error
            } catch (error: Throwable) {
                tokens.close(error)
            }
        }
        try {
            for (token in tokens) emit(token)
        } finally {
            producer.cancel()
        }
    }
}
