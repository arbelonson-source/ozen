package com.arbelonson.ozen

import android.os.Looper
import android.os.ParcelFileDescriptor
import android.speech.tts.TextToSpeech
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.arbelonson.ozen.core.UILanguage
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Assume.assumeFalse
import org.junit.Test
import org.junit.runner.RunWith

// A cold emulator can answer with no voices while installing English.
// Wait for the test input before timing speech or interrupting the engine.
internal suspend fun PhoneVoice.awaitEnglishVoice() {
    val answered = withTimeoutOrNull(10_000) {
        while (installed.value == null) delay(100)
        true
    }
    assertTrue("the speech engine never answered", answered == true)
    val ready = withTimeoutOrNull(20_000) {
        while (UILanguage.English !in installed.value.orEmpty()) {
            delay(500)
            withContext(Dispatchers.Main) {
                if (!isLooking && UILanguage.English !in installed.value.orEmpty()) refreshVoice()
            }
        }
        true
    }
    assertTrue("no offline English voice: ${installed.value}", ready == true)
}

@RunWith(AndroidJUnit4::class)
class PhoneVoiceDeviceTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context = instrumentation.targetContext
    private val voices = CopyOnWriteArrayList<PhoneVoice>()
    private val probes = CopyOnWriteArrayList<TextToSpeech>()

    @After
    fun letGo() {
        instrumentation.runOnMainSync {
            voices.forEach { it.shutdown() }
            probes.forEach { it.shutdown() }
            (context.applicationContext as OzenApplication).captions.refreshVoice()
        }
    }

    @Test
    fun aReplyIsStillSaidAfterThePhonesSpeechEngineWasStopped() {
        val voice = connected()
        speechEngineStopped()
        val reconnectedAt = AtomicLong()
        voice.onReconnect = { reconnectedAt.set(System.currentTimeMillis()) }
        val askedAt = System.currentTimeMillis()
        assertEquals("the reply was not said", listOf(true, false), said(voice, engineMillis = 60_000))
        val reconnected = reconnectedAt.get()
        assertTrue("the voice never asked the speech engine to connect again", reconnected != 0L)
        assertTrue("the voice took ${reconnected - askedAt} ms to ask the speech engine to connect again", reconnected - askedAt < 5_000)
    }

    @Test
    fun comingBackAfterThePhonesSpeechEngineWasStoppedStillFindsItsVoices() {
        val voice = connected()
        val before = voice.installed.value
        speechEngineStopped()
        instrumentation.runOnMainSync { voice.refreshVoice() }
        assertWithin(10_000, { "voices after coming back: ${voice.installed.value}" }) { voice.installed.value == before }
    }

    @Test
    fun restingLetsGoOfThePhonesSpeechEngine() {
        val voice = connected()
        val held = connections()
        assertTrue("nothing holds the speech engine", held > 0)
        instrumentation.runOnMainSync { voice.rest() }
        assertWithin(5_000, { "still held after resting: ${connections()} of $held" }) { connections() == held - 1 }
        instrumentation.runOnMainSync { voice.refreshVoice() }
        assertWithin(10_000, { "not held again after coming back: ${connections()} of $held" }) { connections() == held }
    }

    @Test
    fun aReplyAskedForWhileRestingIsStillSaid() {
        val voice = connected()
        instrumentation.runOnMainSync { voice.rest() }
        assertTrue(voice.isResting)
        assertEquals("the reply was not said", listOf(true, false), said(voice))
        assertFalse(voice.isResting)
    }

    @Test
    fun aReplyCutOffByTheSpeechEngineStoppingEndsOnComingBack() = checkEngineLoss(refresh = true)

    @Test
    fun aReplyCutOffByTheSpeechEngineStoppingEndsByItself() = checkEngineLoss(refresh = false)

    private fun checkEngineLoss(refresh: Boolean) {
        val voice = connected()
        val events = CopyOnWriteArrayList<Boolean>()
        val notices = AtomicInteger()
        instrumentation.runOnMainSync {
            voice.onNotSpoken = { notices.incrementAndGet() }
            voice.onSpeakingChanged = { events += it }
            voice.speak("Please read this sentence aloud slowly. ".repeat(20).trim(), 0.5f)
        }
        assertTrue("never spoke", within(10_000) { voice.isSpeaking })
        speechEngineStopped()
        if (refresh) instrumentation.runOnMainSync { voice.refreshVoice() }
        assertWithin(if (refresh) 10_000L else 20_000L, { "missing interruption notice: $events" }) { notices.get() > 0 }
        instrumentation.runOnMainSync {
            assertEquals(1, notices.get())
            assertFalse("still speaking after engine loss: $events", voice.isBusy || voice.isSpeaking)
            assertEquals(false, events.last())
        }
    }

    @Test
    fun anInterruptedPieceStopsTheReplyBeforeOneNoticeAndIgnoresLateCallbacks() = checkStoppedPiece(interrupted = true)

    @Test
    fun aFinishedFirstPieceDoesNotCountAsSuccessWhenQueuedPiecesAreStopped() = checkStoppedPiece(interrupted = false)

    private fun checkStoppedPiece(interrupted: Boolean) {
        val voice = connected()
        val events = CopyOnWriteArrayList<String>()
        instrumentation.runOnMainSync {
            voice.pieceLimit = 40
            voice.onStopping = { events += "stop" }
            voice.onSpeakingChanged = { if (!it) events += "quiet" }
            voice.onNotSpoken = { events += "notice" }
            voice.onHanded = { ids ->
                if (interrupted) {
                    voice.utteranceListener.onStop(ids.first(), true)
                    voice.utteranceListener.onStop(ids.last(), true)
                } else {
                    voice.utteranceListener.onDone(ids.first())
                    ids.drop(1).forEach { voice.utteranceListener.onStop(it, false) }
                }
                voice.utteranceListener.onDone(ids.first())
                voice.utteranceListener.onStart(ids.last())
            }
            voice.speak("Please read this sentence aloud slowly. ".repeat(3).trim(), 0.5f)
        }
        assertWithin(10_000, { "missing interruption notice: $events" }) { "notice" in events }
        instrumentation.runOnMainSync {
            assertEquals(listOf("stop", "quiet", "notice"), events.toList())
            assertFalse(voice.isBusy || voice.isSpeaking)
        }
    }

    // The phone's speech engine runs as an app of its own, tens of megabytes
    // held for as long as Ozen is connected to it: nothing connects it
    // before a reply or a screen that speaks needs it.
    @Test
    fun aNewVoiceLeavesThePhonesSpeechEngineAloneUntilAReplyNeedsItAndThenSaysIt() {
        lateinit var voice: PhoneVoice
        val tries = AtomicInteger()
        instrumentation.runOnMainSync {
            voice = PhoneVoice(context)
            voice.onReconnect = { tries.incrementAndGet() }
        }
        voices += voice
        instrumentation.waitForIdleSync()
        assertTrue("the speech engine was connected as the voice was made", voice.isResting)
        assertEquals("the speech engine was connected before anything needed it", 0, tries.get())
        assertNull(voice.installed.value)
        assertEquals("the reply asked for before the speech engine was connected was not said", listOf(true, false), said(voice))
    }

    // Coming back to the app looks again for the phone's voices; asking the
    // speech engine took a tenth of a second on the screen's own thread.
    @Test
    fun comingBackLooksForThePhonesVoicesOffTheScreensThread() {
        val voice = connected()
        val real = voice.installed.value
        val stale = setOf(UILanguage.Amharic)
        var seen: Set<UILanguage>? = null
        val lookedOn = CopyOnWriteArrayList<Thread>()
        voice.onLookup = { lookedOn += Thread.currentThread() }
        instrumentation.runOnMainSync {
            voice.installed.value = stale
            voice.refreshVoice()
            seen = voice.installed.value
        }
        assertEquals("the voices were looked for on the screen's own thread", stale, seen)
        assertWithin(10_000, { "voices after coming back: ${voice.installed.value}" }) { voice.installed.value == real }
        assertTrue("never looked: $lookedOn", lookedOn.isNotEmpty())
        assertTrue("looked on the screen's own thread", lookedOn.none { it === Looper.getMainLooper().thread })
    }

    @Test
    fun thePhonesSpeechEngineIsLetGoOfOnceNothingHasNeededItForAWhile() {
        val voice = connected()
        assertEquals("the reply was not said", listOf(true, false), said(voice))
        assertWithin(40_000, { "the speech engine was still held after the reply" }) { voice.isResting }
        assertEquals("the reply after letting go was not said", listOf(true, false), said(voice))
    }

    // Captions come back once the phone has gone quiet: a reply that is
    // stopped goes quiet only once the speech engine has stopped saying it,
    // even with a look for the voices ahead of the stop on its thread, or the
    // microphone would caption the phone's own voice.
    @Test
    fun aStoppedReplyGoesQuietOnlyOnceTheSpeechEngineHasStoppedIt() {
        val voice = connected()
        val events = CopyOnWriteArrayList<Boolean>()
        val notices = AtomicInteger()
        instrumentation.runOnMainSync {
            voice.onNotSpoken = { notices.incrementAndGet() }
            voice.onSpeakingChanged = { events += it }
            voice.speak("Please read this sentence aloud slowly. ".repeat(20).trim(), 0.5f)
        }
        assertTrue("never spoke", within(10_000) { voice.isSpeaking })
        var heldAfterStop = false
        instrumentation.runOnMainSync {
            voice.refreshVoice()
            voice.stop()
            heldAfterStop = voice.isBusy && voice.isSpeaking
        }
        assertTrue("went quiet before the speech engine had stopped: $events", heldAfterStop)
        assertWithin(5_000, { "never went quiet after stopping: $events" }) { !voice.isBusy && !voice.isSpeaking }
        instrumentation.runOnMainSync {
            assertEquals(false, events.last())
            assertEquals("manual stop reported as an interruption", 0, notices.get())
        }
    }

    // The same with the look held at the engine's thread: the stop waits
    // behind it, and nothing goes quiet until the look is let through.
    @Test
    fun aStoppedReplyStaysHeldWhileALookAheadOfTheStopHoldsTheSpeechEnginesThread() {
        val voice = connected()
        val events = CopyOnWriteArrayList<Boolean>()
        instrumentation.runOnMainSync {
            voice.onSpeakingChanged = { events += it }
            voice.speak("Please read this sentence aloud slowly. ".repeat(20).trim(), 0.5f)
        }
        assertTrue("never spoke", within(10_000) { voice.isSpeaking })
        val looking = CountDownLatch(1)
        val letThrough = CountDownLatch(1)
        voice.onLookup = {
            looking.countDown()
            letThrough.await(20, TimeUnit.SECONDS)
        }
        instrumentation.runOnMainSync {
            voice.refreshVoice()
            voice.stop()
        }
        assertTrue("the look never reached the speech engine's thread", looking.await(10, TimeUnit.SECONDS))
        Thread.sleep(500)
        instrumentation.waitForIdleSync()
        val early = events.toList()
        val heldWhileLooking = voice.isBusy && voice.isSpeaking
        letThrough.countDown()
        assertEquals("went quiet before the speech engine had stopped", listOf(true), early)
        assertTrue("let go of before the speech engine had stopped: $early", heldWhileLooking)
        assertWithin(5_000, { "never went quiet after stopping: $events" }) { !voice.isBusy && !voice.isSpeaking }
        assertEquals(listOf(true, false), events.toList())
    }

    // A look ahead of the stop that finds no voices on an engine still
    // speaking connects again, and still goes quiet only once the engine has
    // stopped the reply.
    @Test
    fun aStoppedReplyStaysHeldUntilTheSpeechEngineStopsItWhenALookAheadFindsNoVoices() {
        val voice = connected()
        val events = CopyOnWriteArrayList<Boolean>()
        instrumentation.runOnMainSync {
            voice.onSpeakingChanged = { events += it }
            voice.speak("Please read this sentence aloud slowly. ".repeat(20).trim(), 0.5f)
        }
        assertTrue("never spoke", within(10_000) { voice.isSpeaking })
        val stopping = CountDownLatch(1)
        val letThrough = CountDownLatch(1)
        voice.voicesListed = { false }
        voice.onStopping = {
            stopping.countDown()
            letThrough.await(20, TimeUnit.SECONDS)
        }
        instrumentation.runOnMainSync {
            voice.refreshVoice()
            voice.stop()
        }
        assertTrue("the stop never reached the speech engine's thread", stopping.await(10, TimeUnit.SECONDS))
        Thread.sleep(500)
        instrumentation.waitForIdleSync()
        val early = events.toList()
        val heldWhileStopping = voice.isBusy && voice.isSpeaking
        letThrough.countDown()
        assertEquals("went quiet before the speech engine had stopped", listOf(true), early)
        assertTrue("let go of before the speech engine had stopped: $early", heldWhileStopping)
        assertWithin(5_000, { "never went quiet after stopping: $events" }) { !voice.isBusy && !voice.isSpeaking }
        assertEquals(listOf(true, false), events.toList())
    }

    // The voices looked for as the app came back may be out of date: a reply
    // in a language the speech engine has no voice for is not said in another
    // language's voice, and the list is put right for the notices.
    @Test
    fun aReplyInALanguageTheSpeechEngineHasNoVoiceForIsNotSaidInAnotherVoice() {
        val voice = connected()
        assumeFalse("the phone has an Amharic voice", UILanguage.Amharic in voice.installed.value!!)
        val events = CopyOnWriteArrayList<Boolean>()
        instrumentation.runOnMainSync {
            voice.installed.value = voice.installed.value!! + UILanguage.Amharic
            voice.onSpeakingChanged = { events += it }
            voice.speak(AMHARIC, 0.5f)
        }
        assertWithin(10_000, { "never finished: $events" }) { !voice.isBusy && events.lastOrNull() == false }
        assertFalse("said in another language's voice: $events", true in events)
        assertFalse("still listed with an Amharic voice", UILanguage.Amharic in voice.installed.value!!)
    }

    // A reply replaced by one in a language with no voice on the phone is
    // stopped all the same: captions come back once the phone goes quiet,
    // and must not hear the rest of the first reply.
    @Test
    fun aReplyReplacedByOneWithNoVoiceStopsThePhoneSpeaking() {
        val voice = connected()
        assumeFalse("the phone has an Amharic voice", UILanguage.Amharic in voice.installed.value!!)
        val engine = listening()
        val events = CopyOnWriteArrayList<Boolean>()
        instrumentation.runOnMainSync {
            voice.onSpeakingChanged = { events += it }
            voice.speak("Please read this sentence aloud slowly. ".repeat(20).trim(), 0.5f)
        }
        assertTrue("never spoke", within(10_000) { engine.isSpeaking })
        instrumentation.runOnMainSync {
            voice.installed.value = voice.installed.value!! + UILanguage.Amharic
            voice.speak(AMHARIC, 0.5f)
        }
        assertWithin(10_000, { "never finished: $events" }) { !voice.isBusy && events.lastOrNull() == false }
        assertWithin(1_000, { "the first reply was still being said after going quiet: $events" }) { !engine.isSpeaking }
    }

    @Test
    fun aReplyTheSpeechEngineFailsOnIsSaidAgainOnce() {
        val voice = connected()
        val queued = AtomicInteger()
        val notSpoken = AtomicInteger()
        voice.onNotSpoken = { notSpoken.incrementAndGet() }
        voice.onQueued = { ids -> if (queued.incrementAndGet() == 1) voice.utteranceListener.onError(ids[0], TextToSpeech.ERROR_SYNTHESIS) }
        val events = said(voice)
        assertEquals("the reply was not said again", 2, queued.get())
        assertEquals("told not spoken though it was said", 0, notSpoken.get())
        assertEquals("the speaking did not end", false, events.lastOrNull())
    }

    @Test
    fun aReplyTheSpeechEngineFailsOnTwiceIsReportedNotSpoken() {
        val voice = connected()
        val queued = AtomicInteger()
        val notSpoken = AtomicInteger()
        voice.onNotSpoken = { notSpoken.incrementAndGet() }
        voice.onQueued = { ids ->
            queued.incrementAndGet()
            voice.utteranceListener.onError(ids[0], TextToSpeech.ERROR_SYNTHESIS)
        }
        val events = said(voice)
        assertWithin(5_000, { "never told not spoken after ${queued.get()} tries: $events" }) { notSpoken.get() == 1 }
        assertEquals("said more than once more", 2, queued.get())
        assertFalse("still busy", voice.isBusy)
        assertEquals("the speaking did not end", false, events.lastOrNull())
    }

    @Test
    fun aReplyTheEngineFailsOnAfterTakingItIsSaidAgainOnce() {
        val voice = connected()
        val queued = AtomicInteger()
        val notSpoken = AtomicInteger()
        voice.onNotSpoken = { notSpoken.incrementAndGet() }
        voice.onQueued = { queued.incrementAndGet() }
        voice.onHanded = { ids ->
            if (queued.get() == 1) {
                voice.failed(ids[0])
                voice.utteranceListener.onStop(ids[0], true)
                voice.utteranceListener.onDone(ids[0])
            }
        }
        val events = said(voice)
        assertEquals("the reply was not said again", 2, queued.get())
        assertEquals("told not spoken though it was said", 0, notSpoken.get())
        assertEquals("the speaking did not end", false, events.lastOrNull())
        assertFalse("still busy", voice.isBusy)
    }

    @Test
    fun aReplyTheEngineFailsOnTwiceAfterTakingItIsReportedNotSpokenAndFreed() {
        val voice = connected()
        val queued = AtomicInteger()
        val notSpoken = AtomicInteger()
        voice.onNotSpoken = { notSpoken.incrementAndGet() }
        voice.onQueued = { queued.incrementAndGet() }
        voice.onHanded = { ids -> voice.failed(ids[0]) }
        val events = said(voice)
        assertWithin(5_000, { "never told not spoken after ${queued.get()} tries: $events" }) { notSpoken.get() == 1 }
        assertWithin(2_000, { "still busy after giving up: $events" }) { !voice.isBusy }
        assertEquals("said more than once more", 2, queued.get())
        assertEquals("the speaking did not end", false, events.lastOrNull())
    }

    @Test
    fun aReplyThatPartlyPlayedBeforeTheEngineFailedIsNotSaidAgain() {
        val voice = connected()
        val queued = AtomicInteger()
        val notSpoken = AtomicInteger()
        voice.pieceLimit = 6
        voice.onNotSpoken = { notSpoken.incrementAndGet() }
        voice.onQueued = { queued.incrementAndGet() }
        voice.onHanded = { ids ->
            voice.utteranceListener.onStart(ids[0])
            voice.utteranceListener.onError(ids[1], TextToSpeech.ERROR_SYNTHESIS)
        }
        val events = said(voice)
        assertWithin(5_000, { "never told not spoken: $events" }) { notSpoken.get() == 1 }
        assertWithin(2_000, { "still busy after giving up: $events" }) { !voice.isBusy }
        assertEquals("the part that played was said again", 1, queued.get())
    }

    private fun connected(): PhoneVoice {
        lateinit var voice: PhoneVoice
        instrumentation.runOnMainSync {
            voice = PhoneVoice(context)
            voice.refreshVoice()
        }
        voices += voice
        runBlocking { voice.awaitEnglishVoice() }
        return voice
    }

    // A second connection to the speech engine, whose answer to isSpeaking
    // covers everything the engine is saying, for any connection.
    private fun listening(): TextToSpeech {
        val ready = AtomicInteger(Int.MIN_VALUE)
        lateinit var engine: TextToSpeech
        instrumentation.runOnMainSync { engine = TextToSpeech(context) { ready.set(it) } }
        probes += engine
        assertTrue("the second connection never answered", within(10_000) { ready.get() != Int.MIN_VALUE })
        assertEquals(TextToSpeech.SUCCESS, ready.get())
        return engine
    }

    // Each voice's connection to the phone's speech engine. Since Android 11
    // the system makes it for the app, so the system is the one listed.
    private fun connections(): Int {
        val out = instrumentation.uiAutomation.executeShellCommand("dumpsys activity services com.google.android.tts")
        val text = ParcelFileDescriptor.AutoCloseInputStream(out).use { it.readBytes().decodeToString() }
        return text.lines().count { it.startsWith("      ConnectionRecord{") }
    }

    private fun speechEngineStopped() {
        val out = instrumentation.uiAutomation.executeShellCommand("am force-stop com.google.android.tts")
        ParcelFileDescriptor.AutoCloseInputStream(out).use { it.readBytes() }
        Thread.sleep(3_000)
    }

    // A speech engine started from nothing (after the phone stopped it) can
    // take over ten seconds to say its first phrase, on a phone with no
    // network to fetch its default voice from; [engineMillis] is for that.
    private fun said(voice: PhoneVoice, engineMillis: Long = 10_000): List<Boolean> {
        val events = CopyOnWriteArrayList<Boolean>()
        instrumentation.runOnMainSync {
            voice.onSpeakingChanged = { events += it }
            voice.speak("Hello there", 0.5f)
        }
        within(engineMillis) { events.lastOrNull() == false }
        return events.toList()
    }

    private fun within(millis: Long, condition: () -> Boolean): Boolean {
        val until = System.currentTimeMillis() + millis
        while (System.currentTimeMillis() < until) {
            if (condition()) return true
            Thread.sleep(50)
        }
        return condition()
    }

    private fun assertWithin(millis: Long, message: () -> String, condition: () -> Boolean) {
        if (!within(millis, condition)) fail(message())
    }

    private companion object {
        const val AMHARIC = "\u1230\u120B\u121D \u12A5\u1295\u12F4\u1275 \u1290\u1205"
    }
}
