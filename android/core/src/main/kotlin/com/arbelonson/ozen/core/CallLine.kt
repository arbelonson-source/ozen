package com.arbelonson.ozen.core

import java.util.UUID
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow

/** Where a call comes from. To the captions both are the same. */
enum class CallSource(val rawValue: String) {
    /** Someone opened the person's link in a browser. */
    Link("link"),

    /** An ordinary phone call, which the home computer took from the family's second number. */
    Line("line"),
}

/**
 * A call as the home computer announces it. The name is what the caller
 * typed and the number is what the phone company passed on: only what
 * someone claims, never matched to a saved voice. [name] is empty when
 * there is none, as for an ordinary phone call; [from] is the caller's
 * phone number, null when they have none or hide it.
 */
data class IncomingCall(
    val id: String,
    val name: String = "",
    val source: CallSource = CallSource.Link,
    val from: String? = null,
)

enum class CallEndReason(val rawValue: String) {
    CallerLeft("caller_left"),
    HungUp("hung_up"),
    NoAnswer("no_answer"),
    Declined("declined"),

    /** The connection was lost, on this side or the caller's. */
    LineLost("line_lost"),

    /** Another phone of the family answered first. */
    AnsweredElsewhere("answered_elsewhere"),
}

/**
 * What keeps the line from working until a person does something. It
 * doesn't try again by itself until [CallLine.open] is called.
 */
enum class CallLineProblem {
    /** The home computer's address or pairing code is missing. */
    NotSetUp,

    /** The home computer turned this phone away: scan its code again. */
    Refused,

    /** Ozen on the home computer is from before calls. */
    NeedsUpdate,
}

/** Whether callers can reach this phone. */
sealed interface CallLineState {
    /** Calls are off: no connection, nothing asked of anyone. */
    data object Off : CallLineState

    /** The first try since the line was opened. */
    data object Connecting : CallLineState

    data object Ready : CallLineState

    /** The home computer doesn't answer. The line keeps trying by itself. */
    data object Unreachable : CallLineState

    data class NeedsAttention(val problem: CallLineProblem) : CallLineState
}

/**
 * What the home computer last said about calls from an ordinary phone.
 *
 * [line]: it is signed in to the phone company, so a forwarded call gets to
 * it. [push]: it can wake a phone for a call while Ozen is closed there.
 */
data class CallReach(val line: Boolean, val push: Boolean)

sealed interface CallPhase {
    data object Idle : CallPhase

    data class Ringing(override val call: IncomingCall) : CallPhase

    /**
     * Answered here, and waiting for the computer to say so. Another
     * phone may still win: the microphone is not open yet. Also when it
     * was answered before the line was up (see [CallLine.open]).
     */
    data class Connecting(override val call: IncomingCall) : CallPhase

    /** [since] is in seconds since 1970. */
    data class Connected(override val call: IncomingCall, val since: Double) : CallPhase

    /** Stays until the next call or [CallLine.clearEnded]. */
    data class Ended(override val call: IncomingCall, val reason: CallEndReason) : CallPhase

    val call: IncomingCall? get() = null
    val isConnected: Boolean get() = this is Connected

    /** Ringing, being answered or connected. */
    val isBusy: Boolean get() = this is Ringing || this is Connecting || this is Connected
}

/**
 * The phone's end of a call: rings, is answered and carries one call at a
 * time, from a link or an ordinary phone, through the home computer.
 * [HomeCallLine] is the real one, [FakeCallLine] is for previews and
 * tests. Screens collect the flows and call the methods, on the main
 * thread. A method that doesn't fit the moment (answering when nothing
 * rings) does nothing.
 *
 * There is no automatic answer, on purpose: only [answer] answers.
 */
interface CallLine {
    val state: StateFlow<CallLineState>

    /** The link to hand out, while the line has one. */
    val link: StateFlow<String?>

    /**
     * The line is ready, but this phone knows the home computer only by an
     * address that works at home, so there is no link to hand out. Ordinary
     * calls, and calls through the link of another phone of the family,
     * still ring here.
     */
    val needsAwayAddress: StateFlow<Boolean>

    /**
     * Null when it isn't known: no connection right now, or a computer from
     * before it said so.
     */
    val reach: StateFlow<CallReach?>
    val phase: StateFlow<CallPhase>

    /** The microphone is kept from the caller. Off again for each new call. */
    val isMuted: StateFlow<Boolean>

    /**
     * In a call, and no sound has arrived from the caller for five
     * seconds. The person can't hear that, so the screen has to say it.
     */
    val isQuiet: StateFlow<Boolean>

    /** The longest call the computer allows is over in a minute. */
    val endsSoon: StateFlow<Boolean>

    /**
     * Connects, and stays connected until [close]. When it is already
     * waiting to try again it tries at once, so it is safe to call each
     * time the app comes to the front or the network returns. Waits for
     * nothing else: no captions, no model, no screen.
     */
    fun open()

    /**
     * For a call a push announced, possibly to an app that was closed. The
     * call rings ([phase]) from this moment, before there is a connection,
     * and [answer] may come at once: it is kept and sent when the line is
     * up. If that takes more than 10 seconds the call ends with LineLost;
     * if the caller gave up meanwhile, with CallerLeft.
     *
     * Afterwards the call in [phase] is this one, whatever became of it,
     * unless another call is going on and this one can't ring.
     */
    fun open(call: IncomingCall)

    /** Ends any call and disconnects. */
    fun close()

    fun answer()

    fun decline()

    fun hangUp()

    fun setMuted(muted: Boolean)

    /**
     * Gives the caller what the person typed. A call by link shows it on
     * the page and reads it aloud there. [call] is the id of the call it was
     * typed in: another one may have been answered since, and its caller
     * must not get it. Nothing goes out then, nor outside a call.
     */
    fun say(text: String, call: String)

    /**
     * What the captions understood of the caller of [call], for a call by
     * link, whose page shows it. [CallCaptions] sends it by itself when the
     * setting is on; screens don't call it.
     */
    fun heard(text: String, call: String)

    /** The old link stops working at once; the new one arrives in [link]. */
    fun makeNewLink()

    /** Puts an ended call away: [phase] goes back to Idle. */
    fun clearEnded()

    /**
     * Where the computer sends the push that wakes this phone for a call;
     * [sandbox] for a token from a development build. Kept and sent at
     * every connection, so call it at each launch and whenever the system
     * gives a new token. Null has the computer forget this phone.
     */
    fun registerDevice(pushToken: String?, sandbox: Boolean)

    /** The two directions of sound, only while a call is connected. */
    val sound: CallSound?

    /** For [CallCaptions] alone: told of every change, in order. */
    var onPhaseChange: ((CallPhase) -> Unit)?

    /**
     * For [CallCaptions] alone: asked before each ring. A call by link
     * doesn't ring during a sounds-only night, and nothing rings during a
     * real phone call. False turns the call away on this phone only; one
     * that a push announced is then `Ended(Declined)` at once.
     */
    var mayRing: (IncomingCall) -> Boolean

    /** Whether what the microphone hears goes to the caller right now. */
    val sendsMicrophone: Boolean get() = phase.value.isConnected && !isMuted.value
}

/** [call] is the one going on, and connected. */
internal fun CallLine.isConnectedTo(call: String): Boolean = phase.value.isConnected && phase.value.call?.id == call

/**
 * A line with nothing behind it, for previews and tests. [ring],
 * [connect], [end], [goQuiet] and [endSoon] play the other side's part.
 */
class FakeCallLine(
    state: CallLineState = CallLineState.Ready,
    phase: CallPhase = CallPhase.Idle,
    link: String? = EXAMPLE_LINK,
) : CallLine {
    override val state = MutableStateFlow(state)
    override val link = MutableStateFlow(link)
    override val needsAwayAddress = MutableStateFlow(false)
    override val reach = MutableStateFlow<CallReach?>(null)
    override val phase = MutableStateFlow(phase)
    override val isMuted = MutableStateFlow(false)
    override val isQuiet = MutableStateFlow(false)
    override val endsSoon = MutableStateFlow(false)
    override var sound: CallSound? = null
        private set
    override var onPhaseChange: ((CallPhase) -> Unit)? = null
    override var mayRing: (IncomingCall) -> Boolean = { true }
    var device: Pair<String?, Boolean>? = null
        private set

    /** Off, a test decides when an answered call connects. */
    var connectsAtOnce = true
    val said = mutableListOf<String>()
    val heardTexts = mutableListOf<String>()

    /** What was meant for a call that isn't the one going on any more. */
    val cameTooLate = mutableListOf<String>()
    var linksMade = 0
        private set
    private val sent = mutableListOf<Float>()

    /** What the caller would hear. */
    val toCaller: List<Float> get() = synchronized(sent) { sent.toList() }

    init {
        if (phase.isConnected) startSound()
    }

    override fun open() {
        if (state.value == CallLineState.Off) state.value = CallLineState.Ready
    }

    override fun open(call: IncomingCall) {
        open()
        if (phase.value.isBusy || phase.value.call?.id == call.id) return
        move(if (mayRing(call)) CallPhase.Ringing(call) else CallPhase.Ended(call, CallEndReason.Declined))
    }

    override fun registerDevice(pushToken: String?, sandbox: Boolean) {
        device = pushToken to sandbox
    }

    override fun close() {
        end(CallEndReason.HungUp)
        state.value = CallLineState.Off
    }

    override fun answer() {
        val call = (phase.value as? CallPhase.Ringing)?.call ?: return
        move(CallPhase.Connecting(call))
        if (connectsAtOnce) connect()
    }

    override fun decline() {
        if (phase.value is CallPhase.Ringing) end(CallEndReason.Declined)
    }

    override fun hangUp() {
        if (phase.value is CallPhase.Connecting || phase.value is CallPhase.Connected) end(CallEndReason.HungUp)
    }

    override fun setMuted(muted: Boolean) {
        isMuted.value = muted
        sound?.sendsRoom = sendsMicrophone
    }

    override fun say(text: String, call: String) {
        (if (isConnectedTo(call)) said else cameTooLate).add(text)
    }

    override fun heard(text: String, call: String) {
        (if (isConnectedTo(call)) heardTexts else cameTooLate).add(text)
    }

    override fun makeNewLink() {
        linksMade += 1
        link.value = "$EXAMPLE_LINK-$linksMade"
    }

    override fun clearEnded() {
        if (phase.value is CallPhase.Ended) move(CallPhase.Idle)
    }

    fun ring(name: String = "", from: String? = null, source: CallSource = CallSource.Link, id: String = UUID.randomUUID().toString()) {
        val call = IncomingCall(id, name, source, from)
        if (!phase.value.isBusy && mayRing(call)) move(CallPhase.Ringing(call))
    }

    fun connect(at: Double = System.currentTimeMillis() / 1000.0) {
        val call = (phase.value as? CallPhase.Connecting)?.call ?: return
        startSound()
        move(CallPhase.Connected(call, at))
        sound?.sendsRoom = sendsMicrophone
    }

    fun end(reason: CallEndReason) {
        val now = phase.value
        val call = now.call ?: return
        if (now is CallPhase.Ended) return
        sound?.finish()
        sound = null
        isQuiet.value = false
        endsSoon.value = false
        isMuted.value = false
        move(CallPhase.Ended(call, reason))
    }

    fun goQuiet(quiet: Boolean = true) {
        isQuiet.value = quiet && phase.value.isConnected
    }

    fun endSoon() {
        endsSoon.value = phase.value.isConnected
    }

    fun change(to: CallLineState, link: String? = EXAMPLE_LINK, needsAwayAddress: Boolean = false) {
        state.value = to
        this.link.value = link.takeUnless { needsAwayAddress }
        this.needsAwayAddress.value = needsAwayAddress
    }

    private fun startSound() {
        sound = CallSound { samples -> synchronized(sent) { samples.forEach { sent.add(it) } } }
        sound?.sendsRoom = sendsMicrophone
    }

    private fun move(to: CallPhase) {
        if (phase.value == to) return
        phase.value = to
        onPhaseChange?.invoke(to)
    }

    companion object {
        const val EXAMPLE_LINK = "https://home.example/call/example"
    }
}
