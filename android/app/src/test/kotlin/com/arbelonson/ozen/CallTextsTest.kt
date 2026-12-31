package com.arbelonson.ozen

import com.arbelonson.ozen.core.CallLineProblem
import com.arbelonson.ozen.core.CallLineState
import com.arbelonson.ozen.core.CallSource
import com.arbelonson.ozen.core.EngineUnavailability
import com.arbelonson.ozen.core.IncomingCall
import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.PipelineFailure
import com.arbelonson.ozen.core.UILanguage
import kotlin.test.AfterTest
import kotlin.test.BeforeTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class CallTextsTest {
    private val before = Localization.language

    @BeforeTest
    fun english() { Localization.language = UILanguage.English }

    @AfterTest
    fun restore() { Localization.language = before }

    private fun plain(text: String) = text.filterNot { it in "\u2066\u2067\u2068\u2069" }

    @Test
    fun `a name is always said to be what the caller typed`() {
        assertEquals("Name they typed: Dana", plain(CallTexts.who(IncomingCall("1", "Dana"))))
        assertEquals("No name was typed", CallTexts.who(IncomingCall("1", "  ")))
        assertEquals("Call with “Dana”", plain(CallTexts.title(IncomingCall("1", "Dana"))))
        assertEquals("Call by link", CallTexts.title(IncomingCall("1", "")))
    }

    @Test
    fun `a phone call shows its number or says it is unknown`() {
        assertEquals("050-123-4567", plain(CallTexts.who(IncomingCall("1", source = CallSource.Line, from = "050-1234567"))))
        assertEquals("Unknown number", CallTexts.who(IncomingCall("1", source = CallSource.Line)))
        assertEquals("Call from an unknown number", CallTexts.title(IncomingCall("1", source = CallSource.Line)))
    }

    @Test
    fun `history keeps a plain title with no direction marks`() {
        for (call in listOf(IncomingCall("1", " Dana "), IncomingCall("1", ""), IncomingCall("1", source = CallSource.Line, from = "050-1234567"), IncomingCall("1", source = CallSource.Line))) {
            assertEquals(plain(CallTexts.history(call)), CallTexts.history(call))
        }
        assertEquals("Call with Dana", CallTexts.history(IncomingCall("1", " Dana ")))
    }

    @Test
    fun `the time counts minutes and then hours`() {
        assertEquals(listOf("0:00", "0:07", "2:31", "59:59", "1:00:00", "3:59:01"), listOf(-1.0, 7.9, 151.0, 3_599.0, 3_600.0, 14_341.0).map(CallTexts::time))
    }

    @Test
    fun `every state of the line and every end has words in every language`() {
        val states = listOf(CallLineState.Off, CallLineState.Connecting, CallLineState.Ready, CallLineState.Unreachable) + CallLineProblem.entries.map { CallLineState.NeedsAttention(it) }
        for (language in UILanguage.entries) {
            Localization.language = language
            for (state in states) for (away in listOf(false, true)) {
                assertTrue(CallTexts.long(state, away).isNotBlank(), "$language $state")
            }
            for (how in CallOver.entries) {
                val over = CallScreen.Over(IncomingCall("1", "Dana"), how, 0.0)
                assertTrue(CallTexts.over(how).isNotBlank() && CallTexts.overDetail(over, "14:32").isNotBlank(), "$language $how")
            }
        }
    }

    @Test
    fun `a call without words says why in the words of the reason`() {
        fun engine(kind: EngineUnavailability.Kind) = PipelineFailure(PipelineFailure.Kind.EngineUnavailable, "", EngineUnavailability(kind, ""))
        assertEquals("Ozen isn’t allowed to use the microphone.", CallTexts.noWords(PipelineFailure(PipelineFailure.Kind.MicrophonePermissionDenied, "")))
        assertEquals("There’s no internet.", CallTexts.noWords(engine(EngineUnavailability.Kind.NoInternet)))
        assertEquals("The home computer isn’t answering.", CallTexts.noWords(engine(EngineUnavailability.Kind.HomeServerUnreachable)))
        assertEquals("Captions aren’t working.", CallTexts.noWords(PipelineFailure(PipelineFailure.Kind.AudioSessionFailed, "")))
    }

    @Test
    fun `a number is written the way it is at home, and one from abroad as it comes`() {
        val written = mapOf(
            "+972501234567" to "050-123-4567", "00972501234567" to "050-123-4567", "0501234567" to "050-123-4567", "972-3-1234567" to "03-123-4567",
            "+12025550123" to "+12025550123", "*2700" to "2700", "12" to null, "000" to null, "+000000" to null, "00000000000" to null, "anonymous" to null, "" to null, null to null,
        )
        for ((from, shown) in written) assertEquals(shown, CallTexts.number(from), "$from")
    }

    @Test
    fun `a typed name can't hide characters that turn the words around it`() {
        assertEquals("Dana", CallTexts.cleaned("\u202EDa\u0000na\u2069 \u200B"))
        assertEquals("Dana Levi", CallTexts.cleaned("  Dana \u00A0 Levi "))
        assertEquals(40, CallTexts.cleaned("x".repeat(90)).length)
        assertEquals("\uD83D\uDC69\u200D\uD83D\uDC67", CallTexts.cleaned("\uD83D\uDC69\u200D\uD83D\uDC67"))
        assertEquals("No name was typed", CallTexts.who(IncomingCall("1", "\u202E\u200B")))
    }

    @Test
    fun `a room that isn't heard is said before a caller who is silent`() {
        assertEquals("Ozen can’t hear the room right now.", CallTexts.calmLine(roomIsSilent = true, nobodySpeaks = true))
        assertEquals("Ozen can’t hear the room right now.", CallTexts.calmLine(roomIsSilent = true, nobodySpeaks = false))
        assertEquals("Nobody is speaking right now.", CallTexts.calmLine(roomIsSilent = false, nobodySpeaks = true))
        assertEquals(null, CallTexts.calmLine(roomIsSilent = false, nobodySpeaks = false))
    }

    @Test
    fun `a number of only zeros is unknown wherever a caller is named`() {
        for (zeros in listOf("0000", "+00000000", "000-000-0000")) {
            val call = IncomingCall("1", source = CallSource.Line, from = zeros)
            assertEquals(listOf("Unknown number", "Call from an unknown number", "Call from an unknown number"), listOf(CallTexts.who(call), CallTexts.title(call), CallTexts.history(call)), zeros)
        }
    }
}
