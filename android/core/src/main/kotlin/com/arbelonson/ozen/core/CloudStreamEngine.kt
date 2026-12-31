package com.arbelonson.ozen.core

import kotlin.coroutines.cancellation.CancellationException
import kotlin.time.Duration
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.Duration.Companion.seconds
import kotlin.time.TimeMark
import kotlin.time.TimeSource
import java.util.concurrent.atomic.AtomicBoolean
import kotlinx.coroutines.CompletableDeferred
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
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

fun SonioxEngine(
    http: CloudHTTP = UrlConnectionCloudHTTP(),
    connector: CloudSocketConnecting,
    pingSeconds: Double = 5.0,
    pongSeconds: Double = 8.0,
    approvalSeconds: Double = CloudSpeechEngine.DEFAULT_APPROVAL_SECONDS,
    timeSource: TimeSource = TimeSource.Monotonic,
    handshakeSeconds: Double = CloudStreamEngine.DEFAULT_HANDSHAKE_SECONDS,
    stallSeconds: Double = CloudStreamEngine.DEFAULT_STALL_SECONDS,
    apiKey: () -> String?,
): CloudStreamEngine = CloudStreamEngine(SonioxSpeech, http, connector, pingSeconds, pongSeconds, approvalSeconds, timeSource, handshakeSeconds, stallSeconds, apiKey)

fun SpeechmaticsEngine(
    http: CloudHTTP = UrlConnectionCloudHTTP(),
    connector: CloudSocketConnecting,
    pingSeconds: Double = 5.0,
    pongSeconds: Double = 8.0,
    approvalSeconds: Double = CloudSpeechEngine.DEFAULT_APPROVAL_SECONDS,
    timeSource: TimeSource = TimeSource.Monotonic,
    handshakeSeconds: Double = CloudStreamEngine.DEFAULT_HANDSHAKE_SECONDS,
    stallSeconds: Double = CloudStreamEngine.DEFAULT_STALL_SECONDS,
    apiKey: () -> String?,
): CloudStreamEngine = CloudStreamEngine(SpeechmaticsSpeech, http, connector, pingSeconds, pongSeconds, approvalSeconds, timeSource, handshakeSeconds, stallSeconds, apiKey)

fun AssemblyAIEngine(
    http: CloudHTTP = UrlConnectionCloudHTTP(),
    connector: CloudSocketConnecting,
    pingSeconds: Double = 5.0,
    pongSeconds: Double = 8.0,
    approvalSeconds: Double = CloudSpeechEngine.DEFAULT_APPROVAL_SECONDS,
    timeSource: TimeSource = TimeSource.Monotonic,
    handshakeSeconds: Double = CloudStreamEngine.DEFAULT_HANDSHAKE_SECONDS,
    stallSeconds: Double = CloudStreamEngine.DEFAULT_STALL_SECONDS,
    apiKey: () -> String?,
): CloudStreamEngine = CloudStreamEngine(AssemblyAISpeech, http, connector, pingSeconds, pongSeconds, approvalSeconds, timeSource, handshakeSeconds, stallSeconds, apiKey)

/**
 * Live captions from a service that streams (see `CloudStreamService`)
 * over one connection for the whole conversation, where the other cloud
 * services get a request per sentence: words come back while they are
 * said, and the service marks where each line ends and whose voice it is.
 *
 * A key the service turns down, or no credit, ends the stream with that
 * reason, which only a person can fix. A connection that drops, or stops
 * answering pings, ends it as no internet, which `CloudCover` answers by
 * carrying on with the phone's own model. So does a connection that
 * never finishes opening, and, from a service that confirms the audio
 * it takes in, one that answers its pings but has left `stallSeconds`
 * of audio unconfirmed: a service stuck that way left the screen empty
 * for as long as people talked. Either way the line on screen is marked
 * cut, as the other engines mark theirs.
 *
 * The Swift engine is generic over the service; here the service is an
 * object passed in, and [SonioxEngine], [SpeechmaticsEngine] and
 * [AssemblyAIEngine] stand for its typealiases. A socket's receive is
 * expected to end when the calling coroutine is cancelled.
 */
class CloudStreamEngine(
    private val service: CloudStreamService,
    private val http: CloudHTTP = UrlConnectionCloudHTTP(),
    private val connector: CloudSocketConnecting,
    private val pingSeconds: Double = 5.0,
    private val pongSeconds: Double = 8.0,
    private val approvalSeconds: Double = CloudSpeechEngine.DEFAULT_APPROVAL_SECONDS,
    private val timeSource: TimeSource = TimeSource.Monotonic,
    private val handshakeSeconds: Double = DEFAULT_HANDSHAKE_SECONDS,
    private val stallSeconds: Double = DEFAULT_STALL_SECONDS,
    private val apiKey: () -> String?,
) : TranscriptionEngine {
    override val kind: TranscriptionEngineKind = TranscriptionEngineKind.Cloud
    val provider: CloudProvider = service.provider
    val model: String = service.model

    companion object {
        const val DEFAULT_HANDSHAKE_SECONDS = 10.0

        /**
         * Well inside the `CaptionPipeline.REPLAY_MAX_SECONDS` the phone's
         * model is given again, so the speech the service never confirmed
         * is all replayed, with room left for the handover itself.
         */
        const val DEFAULT_STALL_SECONDS = 12.0
        private const val QUIET_SECONDS = 2.0
        private const val HANDOVER_SECONDS = 5.0
        private val QUIET_POLL = 100.milliseconds
    }

    private val lock = Any()
    private var vocabulary: List<String> = emptyList()

    /**
     * The key the last check approved, trusted for `approvalSeconds`
     * after the check or the last reply, as `CloudSpeechEngine` trusts
     * its own: the checks for whether the cloud is back use this engine.
     */
    private var approvedKey: String? = null
    private var approvedAt: TimeMark? = null
    private var approvalGeneration = 0
    private var endSent = false
    private var pingSentAt: TimeMark? = null
    private var pongLost = false
    private var stalled = false
    private var lastFrameAt: TimeMark? = null

    /** Which connection is the current one, so a sender or a receive left over from the last one can't count in this one's audio. */
    private var stream = 0
    private val unconfirmed = ArrayDeque<Long>()
    private var confirmedPieces = 0

    /**
     * The service takes the names list with the settings that open the
     * connection, so a change made while captions run is used from the
     * next start.
     */
    override suspend fun setVocabulary(terms: List<String>) {
        synchronized(lock) { vocabulary = terms }
    }

    @Volatile private var connectionReport: (() -> Unit)? = null

    override val reportsConnection: Boolean get() = true

    override suspend fun setConnectionReport(report: (() -> Unit)?) {
        connectionReport = report
    }

    override suspend fun prepare(languageCode: String, progress: (EnginePreparationProgress) -> Unit): EngineAvailability {
        progress(EnginePreparationProgress(EnginePreparationProgress.Stage.CheckingSupport))
        if (!provider.covers(languageCode)) {
            return EngineAvailability.Unavailable(
                EngineUnavailability(EngineUnavailability.Kind.CloudLanguageNotCovered, "the cloud service does not know this language"),
            )
        }
        val key = currentKey() ?: return EngineAvailability.Unavailable(CloudSpeechError.KeyMissing.unavailability)
        val generation = synchronized(lock) {
            val at = approvedAt
            if (approvedKey == key && at != null && at.elapsedNow() < approvalSeconds.seconds) {
                return EngineAvailability.Available
            }
            approvalGeneration
        }
        val response = try {
            http.send(service.keyCheckRequest(key))
        } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) {
            return EngineAvailability.Unavailable(CloudSpeechError.classifying(error).unavailability)
        }
        if (response.status !in 200 until 300) {
            return EngineAvailability.Unavailable(service.failure(response).unavailability)
        }
        currentCoroutineContext().ensureActive()
        synchronized(lock) {
            if (generation != approvalGeneration) {
                return EngineAvailability.Unavailable(CloudSpeechError.Offline.unavailability)
            }
            approvedKey = key
            approvedAt = timeSource.markNow()
        }
        return EngineAvailability.Available
    }

    override fun stream(languageCode: String, audio: Flow<FloatArray>): Flow<TranscriptToken> =
        tokenFlow { tokens -> run(plainCode(languageCode), audio, tokens) }

    private fun currentKey(): String? {
        val key = apiKey()?.let { trimmingWhitespaceAndNewlines(it) }
        return if (key.isNullOrEmpty()) null else key
    }

    private fun currentVocabulary(): List<String> = synchronized(lock) { vocabulary }

    private suspend fun run(languageCode: String, audio: Flow<FloatArray>, tokens: SendChannel<TranscriptToken>) {
        val key = currentKey() ?: throw CloudSpeechError.KeyMissing
        val socket = try {
            connector.open(service.address(languageCode, currentVocabulary()), service.headers(key))
        } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) {
            throw if (CloudSpeechError.classifying(error) == CloudSpeechError.SecureLinkFailed) CloudSpeechError.SecureLinkFailed else CloudSpeechError.Offline
        }
        val current = synchronized(lock) {
            endSent = false
            pongLost = false
            pingSentAt = null
            stalled = false
            lastFrameAt = timeSource.markNow()
            unconfirmed.clear()
            confirmedPieces = 0
            stream += 1
            stream
        }
        val settings = service.config(languageCode, currentVocabulary())
        // One time for the whole opening: the settings going out and the
        // service's reply that it has started share it.
        val openingEnds = timeSource.markNow() + handshakeSeconds.seconds
        if (settings.isNotEmpty()) {
            val sent = try {
                withTimeoutOrNull(timeLeft(openingEnds)) {
                    socket.send(settings)
                    true
                }
            } catch (error: CancellationException) {
                withContext(NonCancellable) { socket.close() }
                throw error
            } catch (error: Exception) {
                withContext(NonCancellable) { socket.close() }
                throw failure(error)
            }
            if (sent == null) {
                withContext(NonCancellable) { socket.close() }
                throw CloudSpeechError.Offline
            }
        }
        val started = CompletableDeferred<Unit>()
        val connected = connectionReport
        if (!service.waitsForStart) started.complete(Unit)
        // Not children of this call, as the Swift engine's tasks are not: a
        // send that does not end when cancelled must not hold the stream up.
        val workers = CoroutineScope(currentCoroutineContext().minusKey(Job))
        val sender = workers.launch {
            started.await()
            var chunks = 0
            // The microphone hands over about 43 ms at a time; AssemblyAI
            // closes a session over a piece shorter than 50 ms or longer
            // than a second (3007), so the audio goes in pieces between.
            val pieces = CloudAudioFrames()
            var captured = 0L
            audio.collect { chunk ->
                ensureActive()
                captured += chunk.size
                val ready = pieces.add(chunk)
                if (ready.isEmpty() && !maySend(socket, null, captured, current)) {
                    withContext(NonCancellable) { socket.close() }
                    throw CancellationException("stalled")
                }
                for (piece in ready) {
                    if (!maySend(socket, piece.size, captured, current)) {
                        withContext(NonCancellable) { socket.close() }
                        throw CancellationException("stalled")
                    }
                    sendIgnoringFailure { socket.send(HomeServer.pcm16(piece)) }
                    chunks += 1
                    ensureActive()
                }
            }
            // A stream that was stopped never ended its audio, and its
            // engine may already be running the next one.
            if (!isActive) return@launch
            val last = pieces.finish()
            if (last != null) {
                if (!maySend(socket, last.size, captured, current)) {
                    withContext(NonCancellable) { socket.close() }
                    throw CancellationException("stalled")
                }
                sendIgnoringFailure { socket.send(HomeServer.pcm16(last)) }
                chunks += 1
            }
            // Marked before it is sent: the service may close the
            // connection as soon as it has answered the last words.
            markEndSent()
            sendIgnoringFailure { socket.send(service.endMessage(chunks)) }
            var waited = 0L
            while (isActive && synchronized(lock) { current == stream && unconfirmed.isNotEmpty() }) {
                if (!maySend(socket, null, captured + waited, current)) {
                    withContext(NonCancellable) { socket.close() }
                    return@launch
                }
                delay(QUIET_POLL)
                waited += (QUIET_POLL.inWholeMilliseconds * CloudSpeechEngine.SAMPLE_RATE / 1000).toLong()
            }
        }
        val heartbeat = workers.launch {
            var nextCheck = pingSeconds.seconds
            while (isActive) {
                delay(nextCheck)
                nextCheck = pingSeconds.seconds
                when (val step = heartbeatStep()) {
                    is HeartbeatStep.Wait -> nextCheck = minOf(nextCheck, step.overdueIn)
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
        // A socket's receive doesn't notice cancellation: stopping captions
        // closes the connection, which ends it.
        val stopping = AtomicBoolean(false)
        // A service that took the settings and never says it has started
        // is a connection that is not really open: closing it ends the
        // receive, which reports no internet.
        val startWatch = workers.launch {
            if (service.waitsForStart) {
                delay(timeLeft(openingEnds))
                if (!started.isCompleted) withContext(NonCancellable) { socket.close() }
            }
        }
        val handshake = workers.launch {
            if (!service.waitsForStart && connected != null) {
                try {
                    socket.ping()
                } catch (error: CancellationException) {
                    throw error
                } catch (error: Exception) {
                    return@launch
                }
                connected()
            }
        }
        val receiver = workers.async { receive(socket, key, languageCode, current, started, connected, tokens, stopping) }
        try {
            receiver.await()
        } catch (error: CancellationException) {
            stopping.set(true)
            withContext(NonCancellable) { socket.close() }
            throw error
        } finally {
            sender.cancel()
            heartbeat.cancel()
            startWatch.cancel()
            handshake.cancel()
        }
    }

    private fun timeLeft(end: TimeMark): Duration = (-end.elapsedNow()).coerceAtLeast(Duration.ZERO)

    private suspend fun receive(
        socket: HomeServerSocket,
        key: String,
        languageCode: String,
        current: Int,
        started: CompletableDeferred<Unit>,
        connected: (() -> Unit)?,
        tokens: SendChannel<TranscriptToken>,
        stopping: AtomicBoolean,
    ) {
        val lines = CloudStreamLines(spaced = CloudStreamLines.spaced(languageCode))
        while (true) {
            val frame = try {
                socket.receive()
            } catch (error: Exception) {
                withContext(NonCancellable) { socket.close() }
                // Stopping captions leaves the lines as they are.
                if (stopping.get()) throw CancellationException("cancelled")
                if (synchronized(lock) { stalled }) {
                    lines.cutOff(nowSeconds())?.let { tokens.trySend(it) }
                    forgetApproval()
                    throw CloudSpeechError.TimedOut
                }
                val ended = synchronized(lock) { endSent && !pongLost }
                // Closed by the service, or no line open. A connection that
                // breaks before the last answer lost it.
                if (ended && ((error as? SocketClosed)?.code == 1_000 || !lines.isOpen)) {
                    lines.finish(nowSeconds()).forEach { tokens.trySend(it) }
                    return
                }
                lines.cutOff(nowSeconds())?.let { tokens.trySend(it) }
                // Asked again for real next time: the pipeline checks
                // whether the cloud is back.
                forgetApproval()
                throw failure(error)
            }
            synchronized(lock) { if (current == stream) lastFrameAt = timeSource.markNow() }
            val taken = if (service.confirmsAudio) service.audioTaken(frame) else null
            if (taken != null) {
                confirm(taken, current)
                continue
            }
            val reply = service.reply(frame, languageCode) ?: continue
            synchronized(lock) { if (approvedKey == key) approvedAt = timeSource.markNow() }
            val now = nowSeconds()
            when (reply) {
                CloudStreamReply.Started -> {
                    started.complete(Unit)
                    if (service.waitsForStart) connected?.invoke()
                }
                is CloudStreamReply.Failure -> {
                    lines.cutOff(now)?.let { tokens.trySend(it) }
                    if (reply.error.needsPerson || reply.error == CloudSpeechError.SecureLinkFailed) forgetApproval()
                    withContext(NonCancellable) { socket.close() }
                    throw reply.error
                }
                is CloudStreamReply.Tokens -> {
                    lines.take(reply.tokens, now).forEach { tokens.trySend(it) }
                    if (reply.finished) {
                        lines.finish(now).forEach { tokens.trySend(it) }
                        withContext(NonCancellable) { socket.close() }
                        return
                    }
                }
            }
        }
    }

    /**
     * What a connection that failed means: the service's own reason when
     * it refused to open it or closed it with a code, else no internet.
     */
    private fun failure(error: Throwable): CloudSpeechError {
        if (error is SocketRefused) {
            return service.failure(CloudHTTPResponse(error.status, ByteArray(0)))
        }
        if (error is SocketClosed) {
            val failure = service.failure(error.code, error.reason)
            if (failure != null) return failure
        }
        if (CloudSpeechError.classifying(error) == CloudSpeechError.SecureLinkFailed) return CloudSpeechError.SecureLinkFailed
        return CloudSpeechError.Offline
    }

    override suspend fun forgetAvailability() = forgetApproval()

    private fun forgetApproval() {
        synchronized(lock) {
            approvalGeneration += 1
            approvedKey = null
            approvedAt = null
        }
    }

    private fun markEndSent() {
        synchronized(lock) { endSent = true }
    }

    /**
     * False closes the connection: it is no longer the current one, or
     * the oldest audio the service has not confirmed was captured
     * `stallSeconds` ago and it has also sent no frame of any kind for
     * `QUIET_SECONDS`. Age is counted in capture time, as the phone's
     * model replay is, not in the audio forwarded, which the silence
     * gate thins out; the check runs for every piece of audio captured,
     * forwarded or not. A frame that arrived and is still waiting to be
     * read is not silence. A live connection keeps sending something
     * while it works through audio, words in it or not, so one that is
     * merely slow is waited for, but never past what the phone's model
     * replays less the handover, however many frames it sends. A service that confirms nothing says
     * nothing through music or a quiet room alike, so its silence is
     * never taken for a stall.
     */
    private suspend fun maySend(socket: HomeServerSocket, piece: Int?, capturedBefore: Long, current: Int): Boolean {
        var waited = 0L
        while (true) {
            val captured = capturedBefore + waited
            val verdict = synchronized(lock) {
                when {
                    current != stream -> Verdict.Stop
                    !service.confirmsAudio -> Verdict.Send
                    unconfirmed.isEmpty() || captured - unconfirmed.first() < stallSeconds * CloudSpeechEngine.SAMPLE_RATE -> {
                        if (piece != null) unconfirmed.addLast(captured)
                        Verdict.Send
                    }
                    !socket.framesWaiting && (
                        captured - unconfirmed.first() >= (CaptionPipeline.REPLAY_MAX_SECONDS - HANDOVER_SECONDS) * CloudSpeechEngine.SAMPLE_RATE ||
                            (lastFrameAt?.elapsedNow() ?: Duration.ZERO) >= QUIET_SECONDS.seconds
                        ) -> {
                        stalled = true
                        Verdict.Stop
                    }
                    else -> Verdict.Wait
                }
            }
            when (verdict) {
                Verdict.Send -> return true
                Verdict.Stop -> return false
                Verdict.Wait -> {
                    delay(QUIET_POLL)
                    waited += (QUIET_POLL.inWholeMilliseconds * CloudSpeechEngine.SAMPLE_RATE / 1000).toLong()
                }
            }
        }
    }

    private enum class Verdict { Send, Stop, Wait }

    private fun confirm(taken: Int, current: Int) = synchronized(lock) {
        if (current != stream) return@synchronized
        while (confirmedPieces < taken && unconfirmed.isNotEmpty()) {
            confirmedPieces += 1
            unconfirmed.removeFirst()
        }
    }

    /**
     * A connection that died without closing (Wi-Fi gone under a router
     * that never says so) sends no error, and in a quiet room there are
     * no words to miss. A ping left unanswered for `pongSeconds` means
     * the path is gone; a ping is only sent once the last one was
     * answered.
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
        synchronized(lock) { pingSentAt = null }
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

private fun trimmingWhitespaceAndNewlines(text: String): String {
    val scalars = text.codePoints().toArray()
    var from = 0
    var to = scalars.size
    fun isSpace(scalar: Int) = when (Character.getType(scalar).toByte()) {
        Character.SPACE_SEPARATOR, Character.LINE_SEPARATOR, Character.PARAGRAPH_SEPARATOR -> true
        else -> scalar in 0x09..0x0D || scalar == 0x85
    }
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
