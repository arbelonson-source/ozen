package com.arbelonson.ozen

import android.content.Context
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.os.ParcelFileDescriptor
import android.os.PowerManager
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.arbelonson.ozen.core.CallSource
import java.util.concurrent.CopyOnWriteArrayList
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class CallVoiceDeviceTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context: Context = instrumentation.targetContext
    private var outputs = emptyList<Int>()
    private val phone = listOf(AudioDeviceInfo.TYPE_BUILTIN_EARPIECE, AudioDeviceInfo.TYPE_BUILTIN_SPEAKER)

    private fun onMain(body: () -> Unit) = instrumentation.runOnMainSync(body)

    private fun waitFor(what: String, done: () -> Boolean) {
        val end = System.currentTimeMillis() + 30_000
        while (!done() && System.currentTimeMillis() < end) Thread.sleep(100)
        assertTrue(what, done())
    }

    @Test
    fun theFilterAndTheEarSensorGoOffWhileThePhoneSpeaks() {
        val did = CopyOnWriteArrayList<String>()
        outputs = phone
        var filter = false
        var ear = false
        val player = CallVoicePlayer(
            context,
            cancelEcho = { if (it != filter) did += "filter $it"; filter = it },
            atTheEar = { if (it != ear) did += "ear $it"; ear = it },
        )
        player.outputs = { outputs }
        player.playingOn = { if (player.aloud) AudioDeviceInfo.TYPE_BUILTIN_SPEAKER else outputs.first() }
        fun after(change: () -> Unit): List<String> {
            did.clear()
            onMain(change)
            return did.toList()
        }
        assertEquals(listOf("ear true"), after(player::start))
        assertEquals(listOf("filter true", "ear false"), after { player.aloud = true })
        assertEquals(listOf("filter false"), after { player.phoneSpeaks = true })
        assertEquals(listOf("filter true"), after { player.phoneSpeaks = false })
        assertEquals(listOf("filter false", "ear true"), after { player.aloud = false })
        assertEquals(listOf("ear false"), after { player.phoneSpeaks = true })
        assertEquals(listOf("ear true"), after { player.phoneSpeaks = false })
        assertEquals(listOf("ear false"), after { player.focusChanged(AudioManager.AUDIOFOCUS_LOSS_TRANSIENT) })
        assertEquals(listOf("ear true"), after { player.focusChanged(AudioManager.AUDIOFOCUS_GAIN) })
        after { player.aloud = true }
        assertEquals(listOf("filter false"), after(player::soundWouldTurnLoud))
        assertFalse(player.aloud)
        waitFor("back at the ear") { ear }
        after { player.aloud = true }
        outputs = listOf(AudioDeviceInfo.TYPE_HEARING_AID) + phone
        assertEquals(listOf("filter false"), after(player::outputsChanged))
        assertFalse(player.aloud)
        outputs = phone
        after(player::outputsChanged)
        assertEquals(listOf("ear false"), after(player::stop))
    }

    @Test
    fun inACallTheEarSensorWorksOnlyWhileTheVoiceIsInTheEarpiece() {
        CallTestSession().use { s ->
            val ear = CopyOnWriteArrayList<Boolean>()
            fun change(what: String, on: Boolean, body: () -> Unit) {
                s.onMain(body)
                waitFor(what) { ear.lastOrNull() == on }
            }
            ActivityScenario.launch(MainActivity::class.java).use {
                s.onMain {
                    val voice = s.app.captions.callVoice
                    voice.outputs = { phone }
                    voice.playingOn = { if (voice.aloud) AudioDeviceInfo.TYPE_BUILTIN_SPEAKER else AudioDeviceInfo.TYPE_BUILTIN_EARPIECE }
                    s.app.captions.callVoice.atTheEar = { if (it != ear.lastOrNull()) ear += it }
                    s.line.ring("Dana", source = CallSource.Line, id = "a")
                }
                assertTrue("a call that only rings: $ear", true !in ear)
                change("the voice is in the earpiece", true) { s.calls.answer("a") }
                change("the voice is on the loudspeaker", false) { s.calls.setAloud(true) }
                change("back in the earpiece", true) { s.calls.setAloud(false) }
                change("chosen again", false) { s.calls.setAloud(true) }
                change("another app plays, and then no longer", true) {
                    s.app.captions.callVoice.focusChanged(AudioManager.AUDIOFOCUS_LOSS_TRANSIENT)
                    s.app.captions.callVoice.focusChanged(AudioManager.AUDIOFOCUS_GAIN)
                }
                assertFalse("the bar still says loudspeaker", s.calls.aloud.value)
                change("the phone is speaking", false) { s.app.captions.callVoice.phoneSpeaks = true }
                change("the phone has spoken", true) { s.app.captions.callVoice.phoneSpeaks = false }
                change("the call is over", false) { s.calls.hangUp("a") }
            }
        }
    }

    private fun sensorIsHeld() = ParcelFileDescriptor.AutoCloseInputStream(instrumentation.uiAutomation.executeShellCommand("dumpsys power"))
        .use { it.readBytes().decodeToString() }
        .lines().any { "PROXIMITY_SCREEN_OFF_WAKE_LOCK" in it && ScreenOffAtTheEar.TAG in it }

    @Test
    fun theEarSensorIsTakenAndGivenBack() {
        assumeTrue("no ear sensor here", context.getSystemService(PowerManager::class.java).isWakeLockLevelSupported(PowerManager.PROXIMITY_SCREEN_OFF_WAKE_LOCK))
        val ear = ScreenOffAtTheEar.of(context)
        onMain { ear.set(true) }
        waitFor("taken", ::sensorIsHeld)
        onMain { ear.set(false) }
        waitFor("given back") { !sensorIsHeld() }
    }

    @Test
    fun aPhoneThatPlaysTheVoiceOnItsLoudspeakerStaysSilentUntilSomebodyChoosesThat() {
        assumeTrue("this phone has an earpiece", context.getSystemService(AudioManager::class.java).getDevices(AudioManager.GET_DEVICES_OUTPUTS).none { CallVoicePlayer.isPrivate(it.type) })
        var filter = false
        val player = CallVoicePlayer(context, cancelEcho = { filter = it }, atTheEar = {})
        onMain(player::start)
        try {
            val sound = FloatArray(1_600)
            waitFor("the phone to say where it plays") {
                player.play(sound)
                player.playingOn() != null
            }
            assertFalse(player.isHeard)
            onMain { player.aloud = true }
            assertTrue(player.isHeard && filter)
            onMain { player.aloud = false }
            assertFalse(player.isHeard || filter)
        } finally {
            onMain(player::stop)
        }
    }
}
