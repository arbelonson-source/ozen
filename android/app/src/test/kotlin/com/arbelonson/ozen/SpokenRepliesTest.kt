package com.arbelonson.ozen

import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.SpeakingOutput
import com.arbelonson.ozen.core.UILanguage
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest

@OptIn(ExperimentalCoroutinesApi::class)
class SpokenRepliesTest {
    private class FakeCaptions : SpokenReplies.Captions {
        override var isListening = true
        override var isPaused = false
        override var duringCall = false
        var pauses = 0
        var resumes = 0

        override fun pause() {
            pauses += 1
            isListening = false
            isPaused = true
        }

        override fun resume() {
            resumes += 1
            isListening = true
            isPaused = false
        }
    }

    private val voice = FakeVoice()
    private val captions = FakeCaptions()

    private fun TestScope.settle() {
        advanceTimeBy(400)
        runCurrent()
    }

    @Test
    fun `a reply the voice could not say is shown as not spoken until the next reply or a stop`() = runTest {
        val replies = SpokenReplies(voice, this, captions)
        assertFalse(replies.notSpoken.value)
        replies.speak("Two pills after dinner", rate = 0.45f)
        voice.engineFailed()
        assertTrue(replies.notSpoken.value)
        replies.speak("Two pills after dinner", rate = 0.45f)
        assertFalse(replies.notSpoken.value)
        voice.engineFailed()
        replies.stop()
        assertFalse(replies.notSpoken.value)
    }

    @Test
    fun `the not spoken notice goes when the person dismisses it`() = runTest {
        val replies = SpokenReplies(voice, this, captions)
        replies.speak("Two pills after dinner", rate = 0.45f)
        voice.engineFailed()
        assertTrue(replies.notSpoken.value)
        replies.dismissNotSpoken()
        assertFalse(replies.notSpoken.value)
    }

    @Test
    fun `try again says the reply that failed again, as it was asked for`() = runTest {
        val replies = SpokenReplies(voice, this, captions)
        replies.speak("Two pills after dinner", rate = 0.45f)
        voice.engineFailed()
        assertTrue(replies.speakAgain())
        assertEquals(listOf("Two pills after dinner", "Two pills after dinner"), voice.said)
        assertEquals(listOf(0.45f, 0.45f), voice.rates)
        assertFalse(replies.notSpoken.value)
    }

    @Test
    fun `try again with nothing said before says nothing`() = runTest {
        val replies = SpokenReplies(voice, this, captions)
        assertFalse(replies.speakAgain())
        assertEquals(emptyList(), voice.said)
    }

    private fun TestScope.heard(replies: SpokenReplies): List<String> {
        val order = mutableListOf<String>()
        replies.onSound = { order += if (it) "sound (${captions.pauses} pauses)" else "quiet (${captions.resumes} resumes)" }
        return order
    }

    @Test
    fun `the microphone is made ready for the phone's voice before captions pause, and changed back before they return`() = runTest {
        val replies = SpokenReplies(voice, this, captions)
        val order = heard(replies)
        replies.speak("Two pills after dinner", rate = 0.45f)
        assertEquals(listOf("sound (0 pauses)"), order)
        voice.finish()
        runCurrent()
        assertEquals(1, order.size, "its last sound is still in the air: $order")
        settle()
        assertEquals(listOf("sound (0 pauses)", "quiet (0 resumes)"), order)
        assertEquals(1, captions.resumes)
    }

    @Test
    fun `the phone's voice is told of with captions off too, and once for two phrases in a row`() = runTest {
        captions.isListening = false
        val replies = SpokenReplies(voice, this, captions)
        val order = heard(replies)
        replies.speak("Two pills after dinner", rate = 0.45f)
        voice.finish()
        replies.speak("And one in the morning", rate = 0.45f)
        settle()
        assertFalse(order.any { it.startsWith("quiet") }, "$order")
        voice.finish()
        settle()
        assertEquals("quiet (0 resumes)", order.last())
        assertEquals(1, order.count { it.startsWith("quiet") }, "$order")
    }

    @Test
    fun `captions pause while the phone talks and come back once its voice has died away`() = runTest {
        val replies = SpokenReplies(voice, this, captions)
        assertTrue(replies.speak("  Two pills after dinner  ", rate = 0.45f))
        assertEquals(listOf("Two pills after dinner"), voice.said)
        assertEquals(listOf(0.45f), voice.rates)
        assertEquals(1, captions.pauses)
        voice.finish()
        advanceTimeBy(300)
        runCurrent()
        assertEquals(0, captions.resumes)
        settle()
        assertEquals(1, captions.resumes)
    }

    @Test
    fun `a second phrase cutting off the first keeps captions paused until the second is said`() = runTest {
        val replies = SpokenReplies(voice, this, captions)
        replies.speak("Hello", rate = 0.45f)
        replies.speak("Thank you", rate = 0.45f)
        voice.onSpeakingChanged?.invoke(false)
        settle()
        assertEquals(0, captions.resumes)
        voice.finish()
        settle()
        assertEquals(1, captions.pauses)
        assertEquals(1, captions.resumes)
    }

    @Test
    fun `captions paused or resumed by hand meanwhile stay as she left them`() = runTest {
        val replies = SpokenReplies(voice, this, captions)
        replies.speak("Hello", rate = 0.45f)
        replies.userTookControl()
        voice.finish()
        settle()
        assertEquals(0, captions.resumes)
    }

    @Test
    fun `blank text, or text with no voice on the phone, is not said and leaves captions running`() = runTest {
        val replies = SpokenReplies(voice, this, captions)
        voice.hasHebrewVoice = false
        assertFalse(replies.speak("   ", rate = 0.45f))
        assertFalse(replies.speak("שתי כדורים אחרי האוכל", rate = 0.45f))
        assertEquals(emptyList(), voice.said)
        assertEquals(0, captions.pauses)
    }

    @Test
    fun `with captions off the phone just talks, and nothing turns them on afterwards`() = runTest {
        captions.isListening = false
        val replies = SpokenReplies(voice, this, captions)
        replies.speak("Hello", rate = 0.45f)
        voice.finish()
        settle()
        assertEquals(0, captions.pauses)
        assertEquals(0, captions.resumes)
    }

    @Test
    fun `a call cuts the phrase short, and captions come back when the call ends, not during it`() = runTest {
        val replies = SpokenReplies(voice, this, captions)
        replies.speak("Hello", rate = 0.45f)
        captions.duringCall = true
        replies.callChanged(began = true)
        assertFalse(voice.isBusy)
        settle()
        assertEquals(0, captions.resumes)
        captions.duringCall = false
        replies.callChanged(began = false)
        assertEquals(1, captions.resumes)
    }

    @Test
    fun `captions count as held for a phrase while the phone talks, not through a call that cut it short`() = runTest {
        val replies = SpokenReplies(voice, this, captions)
        replies.speak("Hello", rate = 0.45f)
        assertTrue(replies.holdsCaptionsForAPhrase)
        captions.duringCall = true
        replies.callChanged(began = true)
        assertTrue(replies.holdsCaptions)
        assertFalse(replies.holdsCaptionsForAPhrase)
    }

    @Test
    fun `captions that come on while the phone is talking wait until it is done, unless she turned them on`() = runTest {
        captions.isListening = false
        val replies = SpokenReplies(voice, this, captions)
        replies.speak("Hello", rate = 0.45f)
        captions.isListening = true
        replies.captionsCameOn()
        assertEquals(1, captions.pauses)
        voice.finish()
        settle()
        assertEquals(1, captions.resumes)

        captions.isListening = false
        captions.isPaused = false
        replies.speak("Thank you", rate = 0.45f)
        replies.userTookControl()
        captions.isListening = true
        replies.captionsCameOn()
        assertEquals(1, captions.pauses)
    }

    @Test
    fun `the screen hears when the phone starts and stops talking`() = runTest {
        val replies = SpokenReplies(voice, this, captions)
        val heard = mutableListOf<Boolean>()
        replies.onSpeaking = { heard += it }
        replies.speak("Hello", rate = 0.45f)
        voice.finish()
        assertEquals(listOf(true, false), heard)
    }

    @Test
    fun `asking them to repeat says it in the app's language`() = runTest {
        val replies = SpokenReplies(voice, this, captions)
        Localization.withLanguage(UILanguage.English) { replies.askToRepeat(rate = 0.5f) }
        assertEquals(listOf("Sorry, could you say that again?"), voice.said)
    }

    @Test
    fun `over Bluetooth captions wait for the audio to drain before coming back`() = runTest {
        val replies = SpokenReplies(voice, this, captions, route = { SpeakingOutput.Kind.Bluetooth })
        replies.speak("Hello", rate = 0.45f)
        voice.finish()
        settle()
        assertEquals(0, captions.resumes)
        advanceTimeBy(1_000)
        runCurrent()
        assertEquals(1, captions.resumes)
    }

    @Test
    fun `a reply the voice refuses brings captions back at once, without the Bluetooth wait`() = runTest {
        val replies = SpokenReplies(voice, this, captions, route = { SpeakingOutput.Kind.Bluetooth })
        voice.refuses = true
        replies.speak("Hello", rate = 0.45f)
        assertEquals(1, captions.pauses)
        runCurrent()
        assertEquals(1, captions.resumes)
    }

    @Test
    fun `a reply refused while the last one is still settling leaves captions waiting for that settle`() = runTest {
        val replies = SpokenReplies(voice, this, captions, now = { testScheduler.currentTime })
        replies.speak("Hello", rate = 0.45f)
        voice.finish()
        advanceTimeBy(100)
        voice.refuses = true
        replies.speak("Thank you", rate = 0.45f)
        runCurrent()
        assertEquals(0, captions.resumes)
        advanceTimeBy(300)
        runCurrent()
        assertEquals(1, captions.resumes)
    }
}
