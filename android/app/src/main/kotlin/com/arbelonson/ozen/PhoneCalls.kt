package com.arbelonson.ozen

import com.arbelonson.ozen.core.AlertVibration
import com.arbelonson.ozen.core.CallLine
import com.arbelonson.ozen.core.CallPhase
import com.arbelonson.ozen.core.CallSource
import com.arbelonson.ozen.core.CallText
import com.arbelonson.ozen.core.IncomingCall
import com.arbelonson.ozen.core.SoundEvent
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.launch

/**
 * A call as this phone goes through it: the ring that a person who hears
 * nothing has to notice, the answer, the service that keeps it alive with
 * the screen off, and what is said about its end. The line itself, and
 * turning the captions to the caller and back, are the core's
 * (`CallLine`, `CallCaptions`). Everything here runs on the main thread.
 */
internal class PhoneCalls(
    private val line: CallLine,
    private val scope: CoroutineScope,
    private val host: Host,
    private val now: () -> Double = ::secondsNow,
) {
    interface Host {
        /** A screen of Ozen is in front of the person. */
        val inFront: Boolean

        /** Away from the app, only emergencies may ring now. */
        val quietHours: Boolean

        /** A real phone call has the phone, or a call of another app. */
        val phoneCallHere: Boolean

        /** False when a safety alert's buzz is going on, which a call never cuts short. */
        fun buzz(vibration: AlertVibration, rank: SoundEvent.Importance): Boolean

        fun announce(text: String)

        fun postRing(call: IncomingCall)

        fun postMissed(call: IncomingCall, at: Double)

        fun withdraw()

        fun blinkLight()

        fun stopLight()

        /** The service that keeps the microphone and the call going out of sight; false when the phone refuses it. */
        fun keepAlive(): Boolean

        /** The caller's voice starts or stops playing. */
        fun playVoice(on: Boolean): Boolean

        fun playAloud(on: Boolean)

        /** Opens or closes the line, as [wanted] now says. */
        fun lineWanted()

        /** The captions have heard nobody for this long, counted from [since] at the earliest. */
        fun nobodySpoke(seconds: Double, since: Double): Boolean

        /** This phone's microphone reaches the caller right now. */
        fun callerHears(): Boolean

        /** The family chose the simple call screen for this person. */
        val simple: Boolean
    }

    private val shown = MutableStateFlow<CallScreen>(CallScreen.None)
    val screen: StateFlow<CallScreen> get() = shown

    private val flashes = MutableStateFlow(0)

    /** One more each time the screen should flash for the ring. */
    val pulses: StateFlow<Int> get() = flashes

    private val loud = MutableStateFlow(false)
    val aloud: StateFlow<Boolean> get() = loud

    val muted: StateFlow<Boolean> get() = line.isMuted

    private val silent = MutableStateFlow(false)

    /**
     * Connected, and no speech for five seconds: a caller who says nothing,
     * or a line without sound. The line alone knows only the second.
     */
    val nobodySpeaks: StateFlow<Boolean> get() = silent
    val endsSoon: StateFlow<Boolean> get() = line.endsSoon

    private val unheard = MutableStateFlow(false)

    /** Connected, and nothing from the microphone has reached the caller for seconds, muted or not. */
    val callerUnheard: StateFlow<Boolean> get() = unheard

    private val keeps = MutableStateFlow(false)

    /**
     * The listening service stays up whatever captions do: they pause for a
     * moment as they turn to the caller and back, and a call goes on without
     * them when they can't start. A little longer than the call, for the way
     * back.
     */
    val keepsService: StateFlow<Boolean> get() = keeps

    /** Whether the line should be open: calls are on, and Ozen could ring if one came. */
    var wanted = false
        private set

    /** The calls that captions wrote down before this one, as their lines count them; the simple call screen shows only what came after. */
    var callsBefore = 0
        private set

    /**
     * The call whose words captions write down, or wrote last. One that was
     * declined or missed has none, and one that follows at once has none yet:
     * captions are still at the last words of the call before.
     */
    var captioned: String? = null
        private set
    private val began = HashMap<String, Double>()
    private val ended = HashMap<String, Double>()

    private var endedHere = false

    /** The service is up for this call. Refused, the call goes on for as long as Ozen is open, and it is asked for again at the next look. */
    private var kept = false
    private var saidRinging: String? = null
    private var lit: String? = null
    private var ringing: Job? = null
    private var closing: Job? = null
    private var listeningForSilence: Job? = null
    private var lettingGo: Job? = null
    private var announcing: Job? = null

    /** What was decided about this call's paragraphs, which outlives the screen: a turn of the phone builds that again. */
    var paragraphs = CallParagraphs()
        private set

    init {
        // Captions hear of another call only while they hold the microphone,
        // so one that was on before Ozen opened would be rung over.
        val captionsLetItRing = line.mayRing
        line.mayRing = { !host.phoneCallHere && captionsLetItRing(it) }
        scope.launch { line.phase.collect(::moved) }
    }

    private val connected: Boolean get() = line.phase.value.isConnected

    /**
     * Typed words go to the caller's page instead of the phone's speaker.
     * An ordinary phone call has no page: there the phone says them out loud
     * as always, and the caller hears that through the microphone.
     */
    val typedGoesToCaller: Boolean get() = (line.phase.value as? CallPhase.Connected)?.call?.source == CallSource.Link

    val simple: Boolean get() = host.simple

    val busy: Boolean get() = shown.value.callId != null

    fun answer(id: String): Boolean {
        if ((line.phase.value as? CallPhase.Ringing)?.call?.id != id) return false
        line.answer()
        return true
    }

    fun decline(id: String) {
        if ((line.phase.value as? CallPhase.Ringing)?.call?.id != id) return
        endedHere = true
        line.decline()
    }

    fun hangUp(id: String) {
        val now = line.phase.value
        if ((now is CallPhase.Connecting || now is CallPhase.Connected) && now.call?.id == id) {
            endedHere = true
            line.hangUp()
        }
    }

    fun setMuted(muted: Boolean) = line.setMuted(muted)

    fun setAloud(on: Boolean) {
        if (!connected) return
        loud.value = on
        host.playAloud(on)
    }

    /** Something else than a choice took the voice off the loudspeaker. */
    fun noLongerAloud() {
        loud.value = false
    }

    fun say(text: String, callId: String?): Boolean {
        val trimmed = text.trim()
        if (line.phase.value.call?.id != callId) return false
        if (!typedGoesToCaller || trimmed.isEmpty() || trimmed.length > CallTexts.LONGEST_MESSAGE) return false
        line.say(trimmed, callId ?: return false)
        return true
    }

    fun putAway() {
        if (line.phase.value !is CallPhase.Ended) return
        host.withdraw()
        line.clearEnded()
    }

    /** Another screen came to the front, or the last one left it: a ring moves between the card and the notification. */
    fun frontChanged() {
        val now = shown.value
        if (now is CallScreen.Ringing) ring(now.call)
        if (host.inFront && now is CallScreen.Over) host.withdraw()
        if (host.inFront && now is CallScreen.Talking && !kept) kept = host.keepAlive()
    }

    /**
     * Ozen can only ring while it is in front or listening. Out of sight
     * and not listening, the phone soon stops it, and a line left open
     * would let callers ring a phone that shows nothing. A short look at
     * another app doesn't close it, nor does it close under a call.
     */
    fun update(takesCalls: Boolean, canRing: Boolean) {
        closing?.cancel()
        closing = null
        when {
            !takesCalls -> {
                endedHere = true
                want(false)
            }
            canRing || busy -> want(true)
            else -> closing = scope.launch {
                delay(AWAY_MILLIS)
                while (busy) delay(1_000)
                want(false)
            }
        }
    }

    private fun want(on: Boolean) {
        wanted = on
        host.lineWanted()
    }

    private fun moved(phase: CallPhase) {
        val before = shown.value
        val next = before.next(phase, now(), if (endedHere) null else if (host.phoneCallHere) CallOver.PhoneCall else CallOver.CaptionsStopped)
        if (next == before) return
        shown.value = next
        keepService(next.inCall)
        if (next !is CallScreen.Ringing) stopRinging()
        if (next !is CallScreen.Talking) stopTalking()
        when (next) {
            is CallScreen.Ringing -> {
                endedHere = false
                ring(next.call)
            }
            is CallScreen.Talking -> talk(next)
            is CallScreen.Over -> {
                ended[next.call.id] = next.at
                if (next.how.buzzes) host.buzz(AlertVibration.pattern(SoundEvent.Importance.Medium), SoundEvent.Importance.Medium)
                if (next.how == CallOver.Missed && (!host.inFront || host.simple)) host.postMissed(next.call, next.at)
            }
            is CallScreen.Connecting, CallScreen.None -> Unit
        }
    }

    private fun keepService(inCall: Boolean) {
        if (inCall) {
            lettingGo?.cancel()
            lettingGo = null
            keeps.value = true
        } else if (keeps.value && lettingGo == null) {
            lettingGo = scope.launch {
                delay(WAY_BACK_MILLIS)
                lettingGo = null
                keeps.value = false
            }
        }
    }

    private fun ring(call: IncomingCall) {
        ringing?.cancel()
        ringing = null
        if (!host.inFront) {
            if (host.quietHours) return
            host.postRing(call)
            if (lit != call.id) host.blinkLight()
            lit = call.id
            ringing = scope.launch { while (!gaveWay()) delay(RING_MILLIS) }
            return
        }
        host.withdraw()
        host.stopLight()
        if (saidRinging != call.id) host.announce(CallText.ringing + ". " + CallTexts.who(call))
        saidRinging = call.id
        ringing = scope.launch {
            while (!gaveWay()) {
                if (host.buzz(AlertVibration.pattern(SoundEvent.Importance.Critical), SoundEvent.Importance.High)) flashes.value += 1
                delay(RING_MILLIS)
            }
        }
    }

    /** Another call was answered while this one rang: the person can't take both. */
    private fun gaveWay(): Boolean = host.phoneCallHere.also { if (it) line.decline() }

    private fun stopRinging() {
        if (ringing == null && saidRinging == null && lit == null) return
        ringing?.cancel()
        ringing = null
        saidRinging = null
        lit = null
        host.withdraw()
        host.stopLight()
    }

    private fun talk(call: CallScreen.Talking) {
        began[call.call.id] = call.since
        kept = host.keepAlive()
        loud.value = host.playVoice(true)
        announcing?.cancel()
        announcing = scope.launch { sayConnected() }
        listeningForSilence?.cancel()
        listeningForSilence = scope.launch {
            var since: Double? = null
            while (true) {
                since = if (host.callerHears()) null else since ?: now()
                unheard.value = since != null && now() - since >= UNHEARD_AFTER_SECONDS
                silent.value = line.isQuiet.value || host.nobodySpoke(SILENT_AFTER_SECONDS, call.since)
                delay(SILENCE_CHECK_MILLIS)
            }
        }
    }

    /** That the caller hears the person is said only once it is so. The microphone takes a moment, or has no permission. */
    private suspend fun sayConnected() {
        host.announce(CallText.connected)
        while (!host.callerHears()) delay(MICROPHONE_CHECK_MILLIS)
        host.announce(CallText.callerHears)
    }

    /** Captions begin on this call, after the last word of the one before. */
    fun captionsBegin(call: IncomingCall, callsBefore: Int) {
        this.callsBefore = callsBefore
        captioned = call.id
        paragraphs = CallParagraphs()
    }

    fun began(callId: String): Double? = began[callId]

    fun ended(callId: String): Double? = ended[callId]

    private fun stopTalking() {
        announcing?.cancel()
        announcing = null
        listeningForSilence?.cancel()
        listeningForSilence = null
        silent.value = false
        unheard.value = false
        loud.value = false
        host.playVoice(false)
    }

    companion object {
        /** From one buzz and flash of the ring to the next: the urgent pattern, and a rest. */
        const val RING_MILLIS = 6_000L
        const val AWAY_MILLIS = 15_000L
        const val WAY_BACK_MILLIS = 10_000L
        const val SILENT_AFTER_SECONDS = 5.0
        const val UNHEARD_AFTER_SECONDS = 2.0
        const val MICROPHONE_CHECK_MILLIS = 250L
        const val SILENCE_CHECK_MILLIS = 500L
    }
}
