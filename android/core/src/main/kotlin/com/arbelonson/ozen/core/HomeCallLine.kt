package com.arbelonson.ozen.core

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlin.time.Duration.Companion.seconds

/** Where the line connects, read again at each try. [shownName] is shown to callers; empty shows none. */
data class CallComputer(
    val address: String,
    val certificatePin: String? = null,
    val pairingCode: String,
    val shownName: String = "",
)

/**
 * One connection to the home computer for calls, separate from the
 * captions' own, held for as long as calls are on ([CallLineMachine] has
 * the rules of a call, this has the connection, the clock and the sound).
 * It needs nothing else of the app.
 *
 * A lost connection is tried again by itself after [waits], longer each
 * time, so a computer that is off all night costs a phone little.
 *
 * [computer] gives the saved address, certificate pin and pairing code, or
 * null when none is set up. [client] names the app build for the
 * computer's log, as for captions. Everything runs in [scope], on the main
 * thread; [now] is in seconds since 1970.
 */
class HomeCallLine(
    private val scope: CoroutineScope,
    private val connector: HomeServerConnecting,
    private val client: String = "",
    private val now: () -> Double = { System.currentTimeMillis() / 1000.0 },
    private val computer: suspend () -> CallComputer?,
) : CallLine {
    override val state = MutableStateFlow<CallLineState>(CallLineState.Off)
    override val link = MutableStateFlow<String?>(null)
    override val needsAwayAddress = MutableStateFlow(false)
    override val reach = MutableStateFlow<CallReach?>(null)
    override val phase = MutableStateFlow<CallPhase>(CallPhase.Idle)
    override val isMuted = MutableStateFlow(false)
    override val isQuiet = MutableStateFlow(false)
    override val endsSoon = MutableStateFlow(false)
    override var sound: CallSound? = null
        private set
    override var onPhaseChange: ((CallPhase) -> Unit)? = null
    override var mayRing: (IncomingCall) -> Boolean = { true }

    private val machine = CallLineMachine()
    private val news = ArrayDeque<CallPhase>()
    private var tellingNews = false
    private var running: Job? = null
    private var nap: Job? = null
    private var clock: Job? = null
    private var connection: Connection? = null
    private var connectedTo: CallComputer? = null

    // The settings name another computer or code than this connection's,
    // which stays for the call going on. What it still says about its link
    // and its calls isn't about the one in the settings.
    private var isOutdated = false
    private var reconnectAfterCall = false
    private var failures = 0
    private var device: Pair<String?, Boolean>? = null
    private var heardThisSecond = false

    // Which opening of the line everything above belongs to: what an earlier
    // one still has under way changes nothing any more.
    private var run = Any()

    private class Connection(val socket: HomeServerSocket) {
        val outbox = CallOutbox()
    }

    // region The line

    override fun open() {
        when (state.value) {
            CallLineState.Off -> {
                state.value = CallLineState.Connecting
                start()
            }
            // Shown until a try works: the words about what is wrong would
            // otherwise blink at every change of the settings.
            is CallLineState.NeedsAttention -> start()
            CallLineState.Unreachable -> {
                failures = 0
                nap?.cancel()
            }
            CallLineState.Connecting, CallLineState.Ready -> {
                val mine = run
                connection?.let { prove(it, mine) }
                scope.launch {
                    val wanted = computer()
                    val current = connectedTo
                    if (run !== mine || current == null) return@launch
                    isOutdated = wanted?.address != current.address || wanted.pairingCode != current.pairingCode
                    if (wanted == current) return@launch
                    // What another computer said about its link and its calls
                    // is gone now, not once this one answers: a computer from
                    // before `call_status` never says anything about them.
                    if (isOutdated) dropLink()
                    if (phase.value.isBusy) reconnectAfterCall = true else start()
                }
            }
        }
    }

    override fun open(call: IncomingCall) {
        val rings = mayRing(call)
        change { announced(call, rings) }
        open()
    }

    override fun registerDevice(pushToken: String?, sandbox: Boolean) {
        device = pushToken to sandbox
        tellDevice()
    }

    private fun tellDevice() {
        device?.let { (token, sandbox) -> connection?.outbox?.put(CallMessage.device(token, sandbox)) }
    }

    // The app is back, or a push came for a call the computer hasn't
    // mentioned here: the system may have cut the connection while the app
    // slept, and nothing says so. Not simply connected again, because if
    // this one is alive the computer would take its end for the end of the
    // ring.
    private fun prove(connection: Connection, mine: Any) {
        scope.launch {
            var answered = false
            val ping = launch {
                if (!pinged(connection.socket) || run !== mine) return@launch
                answered = true
                change { lineUp() }
            }
            delay(PROOF_SECONDS.seconds)
            ping.cancel()
            if (!answered) connection.socket.close()
        }
    }

    override fun close() {
        if (state.value == CallLineState.Off) return
        changeAnswering { decline() + hangUp() }
        letGo()
        clock?.cancel()
        clock = null
        state.value = CallLineState.Off
        dropLink()
    }

    override fun makeNewLink() {
        connection?.outbox?.put(CallMessage.NEW_LINK)
    }

    private fun start() {
        letGo()
        failures = 0
        val mine = run
        running = scope.launch {
            while (isActive && run === mine) {
                val problem = connect(mine)
                if (run !== mine) return@launch
                change { lineLost(forGood = problem != null) }
                dropLink()
                if (problem != null) {
                    state.value = CallLineState.NeedsAttention(problem)
                    return@launch
                }
                state.value = CallLineState.Unreachable
                // Someone is waiting for this phone: no long waits then.
                val wait = waits[if (machine.expected) 0 else minOf(failures, waits.size - 1)]
                failures += 1
                val sleeping = launch { delay(wait.seconds) }
                nap = sleeping
                sleeping.join()
                nap = null
            }
        }
    }

    // Ends the connection there is, after what still waits to be said: a
    // computer that never hears `hang_up` tells the caller the line broke.
    private fun letGo() {
        run = Any()
        reconnectAfterCall = false
        connectedTo = null
        nap?.cancel()
        val ended = running
        running = null
        val last = connection
        if (last == null) {
            ended?.cancel()
            return
        }
        connection = null
        last.outbox.finish()
        scope.launch {
            delay(GOODBYE_SECONDS.seconds)
            last.socket.close()
            ended?.cancel()
        }
    }

    private fun dropLink() {
        link.value = null
        needsAwayAddress.value = false
        reach.value = null
    }

    private fun use(path: String, of: CallComputer) {
        link.value = CallLink.url(of.address, of.certificatePin, path)
        needsAwayAddress.value = link.value == null
    }

    // endregion

    // region One connection

    /** Connects and stays until the connection is gone. What it returns keeps the line from being tried again. */
    private suspend fun connect(mine: Any): CallLineProblem? {
        val computer = computer()
        if (run !== mine) return null
        val url = computer?.takeIf { it.pairingCode.isNotEmpty() }?.let { HomeServer.url(it.address) } ?: return CallLineProblem.NotSetUp
        connectedTo = computer
        isOutdated = false
        var socket: HomeServerSocket? = null
        return try {
            socket = if (computer.certificatePin != null) connector.openPinned(url, computer.certificatePin) else connector.open(url)
            carry(Connection(socket), computer, mine)
        } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) {
            CallLineProblem.Refused.takeIf { generateSequence<Throwable>(error) { it.cause }.any { it.message == PinnedTrustManager.MISMATCH } }
        } finally {
            withContext(NonCancellable) { socket?.close() }
        }
    }

    private suspend fun carry(connection: Connection, computer: CallComputer, mine: Any): CallLineProblem? = coroutineScope {
        val socket = connection.socket
        val tooLate = launch {
            delay(HELLO_SECONDS.seconds)
            socket.close()
        }
        val answer = try {
            socket.opened()
            socket.send(CallMessage.hello(computer.pairingCode, client, computer.shownName))
            CallMessage.parse(socket.receive())
        } finally {
            tooLate.cancel()
        }
        if (run !== mine) return@coroutineScope null
        when (answer) {
            is CallMessage.Ready -> use(answer.path ?: return@coroutineScope CallLineProblem.NeedsUpdate, computer)
            is CallMessage.Refused -> return@coroutineScope CallLineProblem.Refused.takeIf { answer.code == "unauthorized" }
            else -> return@coroutineScope null
        }
        this@HomeCallLine.connection = connection
        state.value = CallLineState.Ready
        tellDevice()
        change { lineUp() }
        val helpers = listOf(launch { connection.outbox.send(socket) }, launch { watch(socket, mine) })
        try {
            read(socket, computer, mine)
        } finally {
            helpers.forEach { it.cancel() }
            if (run === mine) this@HomeCallLine.connection = null
        }
        null
    }

    private suspend fun read(socket: HomeServerSocket, computer: CallComputer, mine: Any) {
        while (true) {
            val frame = try {
                socket.receiveFrame()
            } catch (error: CancellationException) {
                throw error
            } catch (_: Exception) {
                return
            }
            if (run !== mine) continue
            when (frame) {
                is SocketFrame.Data -> CallPCM.samples(frame.data)?.let { samples ->
                    val call = sound ?: return@let
                    heardThisSecond = true
                    call.hear(samples)
                }
                is SocketFrame.Text -> {
                    val message = CallMessage.parse(frame.text) ?: continue
                    if (message is CallMessage.Link && !isOutdated) use(message.path, computer)
                    if (message is CallMessage.Reach && !isOutdated) reach.value = message.reach
                    val rings = message !is CallMessage.Ringing || mayRing(message.call)
                    changeAnswering { received(message, rings, now()) }
                }
            }
        }
    }

    // A connection that died without a word (Wi-Fi gone, the computer
    // asleep) sends no error. An unanswered ping is how it shows, and closing
    // the socket is how the reader above hears of it.
    private suspend fun watch(socket: HomeServerSocket, mine: Any) = coroutineScope {
        while (run === mine) {
            delay((if (phase.value.isBusy) PING_SECONDS_IN_CALL else PING_SECONDS).seconds)
            var answered = false
            val ping = launch { answered = pinged(socket) }
            delay(PONG_SECONDS.seconds)
            ping.cancel()
            if (!answered) {
                socket.close()
                return@coroutineScope
            }
            failures = 0
        }
    }

    private suspend fun pinged(socket: HomeServerSocket): Boolean = try {
        socket.ping()
        true
    } catch (error: CancellationException) {
        throw error
    } catch (_: Exception) {
        false
    }

    // endregion

    // region The call

    override fun answer() = changeAnswering { answer() }

    override fun decline() = changeAnswering { decline() }

    override fun hangUp() = changeAnswering { hangUp() }

    override fun clearEnded() = change { clearEnded() }

    override fun setMuted(muted: Boolean) {
        isMuted.value = muted
        openMicrophone()
    }

    override fun say(text: String, call: String) {
        if (isConnectedTo(call)) CallMessage.say(call, text).forEach { connection?.outbox?.put(it) }
    }

    override fun heard(text: String, call: String) {
        if (isConnectedTo(call)) connection?.outbox?.put(CallMessage.heard(call, text))
    }

    private fun change(step: CallLineMachine.() -> Unit) = changeAnswering {
        step()
        emptyList()
    }

    private fun changeAnswering(step: CallLineMachine.() -> List<String>) {
        val answers = machine.step()
        // The microphone closes before anything else hears of the change.
        if (!machine.phase.isConnected) endSound()
        answers.forEach { connection?.outbox?.put(it) }
        isQuiet.value = machine.isQuiet
        endsSoon.value = machine.endsSoon
        news.addAll(machine.takeChanges())
        // A listener that answers one change with another, such as putting an
        // ended call away, must not hear of the two in the wrong order.
        if (tellingNews) return
        tellingNews = true
        while (news.isNotEmpty()) {
            val next = news.removeFirst()
            phase.value = next
            // Not as the sound starts: a mute from before the connection has to stay.
            if (!next.isBusy) isMuted.value = false
            if (next.isConnected && machine.phase == next) startSound()
            onPhaseChange?.invoke(next)
        }
        tellingNews = false
        if (machine.phase.isBusy) {
            runClock()
        } else {
            clock?.cancel()
            clock = null
            if (reconnectAfterCall) start()
        }
    }

    private fun runClock() {
        if (clock != null) return
        clock = scope.launch {
            while (isActive) {
                delay(1.seconds)
                changeAnswering {
                    if (heardThisSecond) soundArrived()
                    heardThisSecond = false
                    secondPassed()
                }
                // Closing is how the reader hears of it, and connects again.
                val dead = connection?.socket.takeIf { machine.takeLineDied() }
                if (dead != null) scope.launch { dead.close() }
            }
        }
    }

    private fun startSound() {
        val outbox = connection?.outbox ?: return
        sound = CallSound(goesOut = { outbox.soundGoesOut }, toCaller = outbox::put)
        heardThisSecond = false
        openMicrophone()
    }

    private fun endSound() {
        val ended = sound ?: return
        ended.sendsRoom = false
        ended.finish()
        connection?.outbox?.dropSound()
        sound = null
    }

    private fun openMicrophone() {
        sound?.sendsRoom = sendsMicrophone
        if (!sendsMicrophone) connection?.outbox?.dropSound()
    }

    // endregion

    companion object {
        internal val waits = listOf(1, 2, 5, 10, 20, 40, 60)
        internal const val HELLO_SECONDS = 10
        internal const val PING_SECONDS = 20
        internal const val PING_SECONDS_IN_CALL = 5
        internal const val PONG_SECONDS = 8

        /** For a line that seems to be up when the app comes back. */
        internal const val PROOF_SECONDS = 2
        internal const val GOODBYE_SECONDS = 1
    }
}

/**
 * What waits to go to the computer. Text always goes, and first. Of the
 * microphone's sound at most [MOST_SOUND] waits and the oldest is dropped:
 * on a slow connection the caller hears a gap, not a growing delay.
 */
internal class CallOutbox {
    private val lock = Any()
    private val changed = Channel<Unit>(Channel.CONFLATED)
    private val texts = ArrayDeque<String>()
    private val sounds = ArrayDeque<ByteArray>()
    private var short = FloatArray(0)

    // Another one each time the microphone closes.
    private var opening = 0
    private var openingInHand = 0
    private var openingTaken: Int? = null

    /**
     * The connection has taken a frame of what the microphone heard since it
     * was last opened, and isn't stuck. What only waits here, or isn't
     * enough for a frame yet, reaches nobody.
     */
    val soundGoesOut: Boolean get() = synchronized(lock) { openingTaken == opening }

    fun put(text: String) {
        synchronized(lock) { texts.addLast(text) }
        changed.trySend(Unit)
    }

    fun put(sound: FloatArray) {
        synchronized(lock) {
            val (frames, left) = CallPCM.frames(short + sound)
            short = left
            sounds.addAll(frames)
            var waiting = sounds.sumOf { it.size / 2 }
            while (waiting > MOST_SOUND) {
                waiting -= sounds.removeFirst().size / 2
                openingTaken = null
            }
        }
        changed.trySend(Unit)
    }

    fun dropSound() = synchronized(lock) {
        sounds.clear()
        short = FloatArray(0)
        opening += 1
    }

    /** Nothing more comes: what text there is still goes, and then the connection closes. */
    fun finish() {
        dropSound()
        changed.close()
    }

    fun next(): SocketFrame? = synchronized(lock) {
        openingInHand = opening
        texts.removeFirstOrNull()?.let { SocketFrame.Text(it) } ?: sounds.removeFirstOrNull()?.let { SocketFrame.Data(it) }
    }

    suspend fun send(through: HomeServerSocket) {
        try {
            for (change in changed) sendAll(through)
            sendAll(through)
        } catch (error: CancellationException) {
            throw error
        } catch (_: Exception) {
        }
        through.close()
    }

    private suspend fun sendAll(through: HomeServerSocket) {
        while (true) {
            when (val next = next() ?: return) {
                is SocketFrame.Text -> through.send(next.text)
                is SocketFrame.Data -> {
                    through.send(next.data)
                    synchronized(lock) { openingTaken = openingInHand }
                }
            }
        }
    }

    companion object {
        /** One second. */
        const val MOST_SOUND = 16_000
    }
}
