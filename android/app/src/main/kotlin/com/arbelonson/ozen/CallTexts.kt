package com.arbelonson.ozen

import com.arbelonson.ozen.core.CallLineProblem
import com.arbelonson.ozen.core.CallLineState
import com.arbelonson.ozen.core.CallSource
import com.arbelonson.ozen.core.CallText
import com.arbelonson.ozen.core.EngineUnavailability
import com.arbelonson.ozen.core.HomeServer
import com.arbelonson.ozen.core.IncomingCall
import com.arbelonson.ozen.core.PipelineFailure
import com.arbelonson.ozen.core.tr

internal object CallTexts {
    const val LONGEST_MESSAGE = 500
    const val LONGEST_NAME = 40

    val aloud: String get() = tr("הקול של מי שמתקשר ברמקול", "Caller’s voice on the loudspeaker")
    val on: String get() = tr("פעיל", "On")
    val off: String get() = tr("כבוי", "Off")
    val lockedPhone: String get() = tr("כשהטלפון נעול, שיחה מופיעה כהתראה ולא על כל המסך. עונים משם, ונפתחת רק השיחה.", "On a locked phone, a call shows as a notification and not over the whole screen. Answering there opens only the call.")

    val typedInEarlierCall: String get() = tr("הטקסט הזה נכתב בשיחה שהסתיימה. כדי לשלוח אותו בשיחה הזאת, שנו בו משהו.", "This was typed in a call that has ended. To send it in this call, change something in it.")
    val allowMicrophone: String get() = tr("מתן גישה למיקרופון", "Allow the microphone")
    val whyMicrophone: String get() = tr("כדי שישמעו אתכם בשיחות, אוזן צריכה גישה למיקרופון. גם בלעדיה מה שאומרים לכם יופיע בכתוביות, אבל בצד השני לא ישמעו כלום.", "For callers to hear you, Ozen needs the microphone. Without it their words still appear as captions, but they won’t hear anything.")
    val callersHearNothing: String get() = tr("לאוזן אין הרשאה למיקרופון, ולכן בצד השני של השיחה לא ישמעו כלום. הכתוביות יפעלו כרגיל.", "Ozen isn’t allowed to use the microphone, so callers won’t hear anything. Captions work as usual.")

    fun calmLine(unheard: Boolean, nobodySpeaks: Boolean, endsSoon: Boolean): String? = when {
        unheard -> CallText.callerUnheard
        endsSoon -> CallText.endsSoon
        nobodySpeaks -> CallText.nobodySpeaks
        else -> null
    }

    fun lowNote(unheard: Boolean, muted: Boolean, roomIsSilent: Boolean, nobodySpeaks: Boolean, endsSoon: Boolean): String? = when {
        unheard && !muted -> CallText.callerUnheard
        roomIsSilent -> CallText.roomUnheard
        else -> calmLine(unheard = false, nobodySpeaks, endsSoon)
    }

    fun microphoneNote(unheard: Boolean, muted: Boolean, roomIsSilent: Boolean, allowed: Boolean = true): String? = when {
        !allowed -> listOf(CallText.callerUnheard, CallText.noWordsMicrophone, CallText.roomUnheardAlerts)
        else -> listOfNotNull(CallText.callerUnheard.takeIf { unheard && !muted }, CallText.roomUnheard.takeIf { roomIsSilent }, CallText.roomUnheardAlerts.takeIf { roomIsSilent })
    }.joinToString(" ").ifEmpty { null }

    fun who(call: IncomingCall): String {
        if (call.source == CallSource.Line) return number(call.from)?.let(::leftToRight) ?: CallText.unknownNumber
        val name = cleaned(call.name)
        return if (name.isEmpty()) CallText.noName else CallText.typedName(isolated(name))
    }

    fun title(call: IncomingCall): String {
        if (call.source == CallSource.Line) return number(call.from)?.let { CallText.historyTitle(leftToRight(it)) } ?: CallText.callFromUnknown
        val name = cleaned(call.name)
        return if (name.isEmpty()) CallText.callByLink else CallText.callWithTyped(isolated(name))
    }

    fun history(call: IncomingCall): String {
        if (call.source == CallSource.Line) return number(call.from)?.let(CallText::historyTitle) ?: CallText.callFromUnknown
        val name = cleaned(call.name)
        return if (name.isEmpty()) CallText.callByLink else CallText.historyTitle(name)
    }

    fun speaker(call: IncomingCall): String {
        val name = cleaned(call.name)
        return if (name.isEmpty()) CallText.unnamedSpeaker else CallText.speakerInCall(name)
    }

    fun number(from: String?): String? {
        val digits = from.orEmpty().filter { it in '0'..'9' }
        if (digits.length < 3 || digits.all { it == '0' }) return null
        val international = '+' in from.orEmpty() || digits.startsWith("00")
        var local = digits.removePrefix("00")
        if (local.startsWith("972") && local.length >= 11) {
            local = "0" + local.drop(3)
        } else if (international) {
            return "+$local"
        }
        if (!local.startsWith("0") || local.length !in 9..10) return local
        val rest = local.takeLast(7)
        return "${local.dropLast(7)}-${rest.take(3)}-${rest.takeLast(4)}"
    }

    fun cleaned(name: String): String {
        val kept = StringBuilder()
        name.codePoints().filter { it == 0x200D || it == 0x200C || Character.getType(it).toByte() !in HIDDEN }.forEach(kept::appendCodePoint)
        val words = kept.split(Regex("[\\s\\p{Z}]+")).filter { it.isNotEmpty() }.joinToString(" ")
        return if (words.codePointCount(0, words.length) <= LONGEST_NAME) words else words.substring(0, words.offsetByCodePoints(0, LONGEST_NAME))
    }

    fun long(state: CallLineState, needsAwayAddress: Boolean): String = when (state) {
        CallLineState.Ready -> if (needsAwayAddress) CallText.needsAwayAddress else CallText.ready
        CallLineState.Connecting, CallLineState.Off -> CallText.connectingComputer
        CallLineState.Unreachable -> CallText.waitingForComputer
        is CallLineState.NeedsAttention -> when (state.problem) {
            CallLineProblem.NotSetUp -> CallText.noComputer
            CallLineProblem.Refused -> HomeServer.pairingChangedText()
            CallLineProblem.NeedsUpdate -> CallText.computerNeedsUpdate
        }
    }

    fun noWords(failure: PipelineFailure): String = when {
        failure.kind == PipelineFailure.Kind.MicrophonePermissionDenied -> CallText.noWordsMicrophone
        failure.engineUnavailability?.kind == EngineUnavailability.Kind.NoInternet -> CallText.noWordsInternet
        failure.engineUnavailability?.kind == EngineUnavailability.Kind.HomeServerUnreachable -> CallText.noWordsComputer
        failure.engineUnavailability?.kind == EngineUnavailability.Kind.HomeServerRejected -> CallText.noWordsComputer
        else -> CallText.noWordsOther
    }

    fun over(how: CallOver): String = if (how == CallOver.Missed) CallText.missed else CallText.ended

    fun overDetail(over: CallScreen.Over, at: String): String = when (over.how) {
        CallOver.Missed -> who(over.call) + "\n" + at
        CallOver.Declined -> CallText.youDeclined
        CallOver.CallerLeft -> CallText.callerLeft
        CallOver.HungUp -> CallText.youHungUp
        CallOver.LineLost -> CallText.lineLost
        CallOver.AnsweredElsewhere -> CallText.answeredElsewhere
        CallOver.PhoneCall -> CallText.phoneCallCameIn
        CallOver.CaptionsStopped -> CallText.captionsStopped
    }

    fun time(seconds: Double): String {
        val whole = seconds.toLong().coerceAtLeast(0)
        val minutes = "%d:%02d".format(java.util.Locale.ROOT, whole / 60 % 60, whole % 60)
        return if (whole < 3_600) minutes else "%d:%02d:%02d".format(java.util.Locale.ROOT, whole / 3_600, whole / 60 % 60, whole % 60)
    }

    private fun leftToRight(number: String): String = "\u2066$number\u2069"

    private fun isolated(name: String): String = "\u2068$name\u2069"

    private val HIDDEN = setOf(
        Character.CONTROL, Character.FORMAT, Character.SURROGATE, Character.PRIVATE_USE,
        Character.UNASSIGNED, Character.LINE_SEPARATOR, Character.PARAGRAPH_SEPARATOR,
    )
}
