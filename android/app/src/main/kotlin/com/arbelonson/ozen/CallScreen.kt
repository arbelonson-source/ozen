package com.arbelonson.ozen

import com.arbelonson.ozen.core.CallEndReason
import com.arbelonson.ozen.core.CallPhase
import com.arbelonson.ozen.core.IncomingCall

internal sealed interface CallScreen {
    data object None : CallScreen

    data class Ringing(val call: IncomingCall) : CallScreen

    data class Connecting(val call: IncomingCall) : CallScreen

    data class Talking(val call: IncomingCall, val since: Double) : CallScreen

    data class Over(val call: IncomingCall, val how: CallOver, val at: Double) : CallScreen

    val inCall: Boolean get() = this is Connecting || this is Talking

    val callId: String?
        get() = when (this) {
            None, is Over -> null
            is Ringing -> call.id
            is Connecting -> call.id
            is Talking -> call.id
        }

    fun next(phase: CallPhase, now: Double, why: CallOver? = null): CallScreen = when (phase) {
        CallPhase.Idle -> None
        is CallPhase.Ringing -> Ringing(phase.call)
        is CallPhase.Connecting -> Connecting(phase.call)
        is CallPhase.Connected -> Talking(phase.call, phase.since)
        is CallPhase.Ended -> if (this is Over && call == phase.call) this else Over(phase.call, how(phase.call, phase.reason, why), now)
    }

    private fun how(call: IncomingCall, reason: CallEndReason, why: CallOver?): CallOver = when (reason) {
        CallEndReason.Declined -> if (why == CallOver.PhoneCall) why else CallOver.Declined
        CallEndReason.AnsweredElsewhere -> CallOver.AnsweredElsewhere
        CallEndReason.HungUp -> if (answered(call)) why ?: CallOver.HungUp else CallOver.Missed
        CallEndReason.NoAnswer -> CallOver.Missed
        CallEndReason.CallerLeft -> if (answered(call)) CallOver.CallerLeft else CallOver.Missed
        CallEndReason.LineLost -> if (answered(call)) CallOver.LineLost else CallOver.Missed
    }

    private fun answered(call: IncomingCall) = (this is Connecting && this.call.id == call.id) || (this is Talking && this.call.id == call.id)
}

internal enum class CallOver {
    Missed,
    Declined,
    CallerLeft,
    HungUp,
    LineLost,
    AnsweredElsewhere,
    PhoneCall,
    CaptionsStopped,
    ;

    fun seconds(simple: Boolean): Double? = when {
        simple -> 5.0
        this == HungUp || this == AnsweredElsewhere -> 6.0
        this == Declined -> 30.0
        else -> null
    }

    val buzzes: Boolean get() = this == CallerLeft || this == LineLost || this == PhoneCall || this == CaptionsStopped
}
