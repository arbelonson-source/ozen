package com.arbelonson.ozen.core

/**
 * What a call does with each thing that can happen, in any order, with no
 * clock, socket or sound of its own ([HomeCallLine] has those). Both
 * phones run the same cases: Tests/Fixtures/logic/call-line.json.
 *
 * Every message names its call, so one about a call that is over changes
 * nothing. The ways into Connected are few on purpose: only the person's
 * [answer] leads to Connecting, and only the computer's word for that same
 * call leads on, because another phone may have answered first.
 *
 * A call a push announced is [expected] until the computer itself says it
 * rings. Until then an answer is kept, not sent, and a connection that
 * fails doesn't end the call. So is an answered call whose connection
 * dropped before the computer confirmed it: the person has said yes, and
 * need not say it again.
 */
internal class CallLineMachine {
    var phase: CallPhase = CallPhase.Idle
        private set(value) {
            if (field == value) return
            if (!value.isBusy || value.call?.id != field.call?.id) secondsWithoutLife = null
            field = value
            seconds = 0
            silentSeconds = 0
            endsSoon = false
            changes.add(value)
        }
    var endsSoon = false
        private set
    var expected = false
        private set
    private var seconds = 0
    private var silentSeconds = 0

    // Every phase since the last takeChanges(). One message can end a call
    // and start the next, and whoever shows calls has to hear of both.
    private val changes = mutableListOf<CallPhase>()

    // Since the line came up for an expected call; null while it is down.
    private var secondsWithoutWord: Int? = null

    // Since the computer's last sign of life in this call: its word, or the
    // caller's sound. Null until it has said so once, because an older
    // computer never does.
    private var secondsWithoutLife: Int? = null
    private var lineDied = false

    // Calls that are over here, the latest few. A phone that connects again
    // while the others still ring is told of the call again, and must not
    // ring for what was already declined on it.
    private val over = ArrayDeque<Pair<String, CallEndReason>>()

    val isQuiet: Boolean get() = phase.isConnected && silentSeconds >= QUIET_AFTER

    fun announced(call: IncomingCall, mayRing: Boolean) {
        if (phase.isBusy || phase.call?.id == call.id) return
        val before = over.lastOrNull { it.first == call.id }
        if (before != null) {
            phase = CallPhase.Ended(call, before.second)
        } else if (!mayRing) {
            // The computer hears of it when it says that this call rings.
            end(call, CallEndReason.Declined)
        } else {
            phase = CallPhase.Ringing(call)
            expected = true
            secondsWithoutWord = null
        }
    }

    /**
     * The computer is there. For an expected call it now says that it
     * rings, or the caller is gone.
     */
    fun lineUp() {
        if (expected) secondsWithoutWord = 0
    }

    /** The frames to send back. */
    fun received(message: CallMessage, mayRing: Boolean, at: Double): List<String> {
        val now = phase
        when (message) {
            is CallMessage.Ready, is CallMessage.Refused, is CallMessage.Link, is CallMessage.Reach -> Unit
            CallMessage.Alive -> if (now.isBusy) secondsWithoutLife = 0
            is CallMessage.Ringing -> return rings(message.call, mayRing)
            is CallMessage.Connected ->
                if (now is CallPhase.Connecting && now.call.id == message.id && !expected) phase = CallPhase.Connected(now.call, at)
            is CallMessage.Ending -> if (now is CallPhase.Connected && now.call.id == message.id) endsSoon = true
            is CallMessage.Ended -> now.call?.takeIf { now.isBusy && it.id == message.id }?.let { end(it, message.reason) }
        }
        return emptyList()
    }

    private fun rings(call: IncomingCall, mayRing: Boolean): List<String> {
        val now = phase
        val last = now.call.takeIf { now.isBusy }
        if (last?.id == call.id) {
            if (!expected) return emptyList()
            expected = false
            return if (now is CallPhase.Connecting) listOf(CallMessage.answer(call.id)) else emptyList()
        }
        val answered = now is CallPhase.Connecting && !expected
        // For this phone only: the others go on ringing.
        if (!mayRing || answered || now.isConnected || over.any { it.first == call.id }) return listOf(CallMessage.decline(call.id))
        // The computer rings for one call at a time, so the last is gone.
        if (last != null) end(last, CallEndReason.CallerLeft)
        phase = CallPhase.Ringing(call)
        return emptyList()
    }

    fun answer(): List<String> {
        val call = (phase as? CallPhase.Ringing)?.call ?: return emptyList()
        phase = CallPhase.Connecting(call)
        return if (expected) emptyList() else listOf(CallMessage.answer(call.id))
    }

    fun decline(): List<String> {
        val call = (phase as? CallPhase.Ringing)?.call ?: return emptyList()
        end(call, CallEndReason.Declined)
        return listOf(CallMessage.decline(call.id))
    }

    fun hangUp(): List<String> {
        val call = phase.takeIf { it is CallPhase.Connecting || it is CallPhase.Connected }?.call ?: return emptyList()
        end(call, CallEndReason.HungUp)
        return listOf(CallMessage.hangUp(call.id))
    }

    /**
     * The connection to the computer is gone, or never came. [forGood]
     * when nothing will try again.
     */
    fun lineLost(forGood: Boolean = false) {
        secondsWithoutLife = null
        val now = phase
        val call = now.call?.takeIf { now.isBusy } ?: return
        if (now.isConnected) return end(call, CallEndReason.LineLost)
        if (now is CallPhase.Connecting && !forGood) expected = true
        if (expected && !forGood) secondsWithoutWord = null else unconfirmed(call)
    }

    // Never connected, and nobody here turned it away: it isn't over, and
    // rings again if the computer says so once the line is back.
    private fun unconfirmed(call: IncomingCall) {
        expected = false
        phase = CallPhase.Ended(call, CallEndReason.LineLost)
    }

    fun clearEnded() {
        if (phase is CallPhase.Ended) phase = CallPhase.Idle
    }

    fun soundArrived() {
        silentSeconds = 0
        if (secondsWithoutLife != null) secondsWithoutLife = 0
    }

    fun secondPassed(): List<String> {
        val now = phase
        val call = now.call?.takeIf { now.isBusy } ?: return emptyList()
        seconds += 1
        silentSeconds += 1
        secondsWithoutLife = secondsWithoutLife?.plus(1)
        if ((secondsWithoutLife ?: 0) >= LONGEST_WITHOUT_LIFE) {
            lineDied = true
            lineLost()
            return emptyList()
        }
        val waited = secondsWithoutWord
        if (expected && waited != null) {
            secondsWithoutWord = waited + 1
            if (waited + 1 >= LONGEST_SILENCE_ABOUT_CALL) {
                end(call, CallEndReason.CallerLeft)
                return emptyList()
            }
        }
        if (now is CallPhase.Ringing && seconds >= LONGEST_RING) {
            end(call, CallEndReason.NoAnswer)
        } else if (now is CallPhase.Connecting && seconds >= LONGEST_ANSWER) {
            unconfirmed(call)
            return listOf(CallMessage.hangUp(call.id))
        }
        return emptyList()
    }

    /** The computer went silent, once: its connection is of no use any more. */
    fun takeLineDied(): Boolean = lineDied.also { lineDied = false }

    fun takeChanges(): List<CallPhase> = changes.toList().also { changes.clear() }

    private fun end(call: IncomingCall, reason: CallEndReason) {
        expected = false
        over.addLast(call.id to reason)
        if (over.size > 8) over.removeFirst()
        phase = CallPhase.Ended(call, reason)
    }

    companion object {
        // The computer stops a ring by itself after 45 s and answers an
        // answer at once; these are for a computer that no longer says so.
        const val LONGEST_RING = 60
        const val LONGEST_ANSWER = 10

        /** The computer speaks of a ringing call right after `ready`. */
        const val LONGEST_SILENCE_ABOUT_CALL = 3
        const val QUIET_AFTER = 5

        /** The computer says every 5 s that it is there. */
        const val LONGEST_WITHOUT_LIFE = 15
    }
}
