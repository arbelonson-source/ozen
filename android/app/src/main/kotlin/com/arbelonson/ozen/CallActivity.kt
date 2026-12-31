package com.arbelonson.ozen

import android.content.Context
import android.content.Intent
import android.media.AudioManager
import android.os.Build
import android.os.Bundle
import android.view.WindowManager
import android.app.KeyguardManager
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.unit.LayoutDirection
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.arbelonson.ozen.core.CallSource
import com.arbelonson.ozen.core.DisplayPreferences
import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.PipelinePhase
import com.arbelonson.ozen.core.SoundEvent
import com.arbelonson.ozen.ui.OzenTheme

/**
 * Where the notification's Answer leads, and a tap on the notification. A call is answered like any other,
 * also on a locked phone, so this screen may show over the lock; it holds
 * the call and nothing else, and the rest of Ozen, with its saved
 * conversations, stays behind the lock. On an unlocked phone it hands over
 * to the app, unless the person has the simple call screen, which this is.
 *
 * Closed to other apps: one of them answering a call would open the
 * microphone to whoever is calling.
 */
class CallActivity : ComponentActivity() {
    private val captions get() = (application as OzenApplication).captions

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val app = application as OzenApplication
        // The phone can start the app for this screen alone, with no other to set its language.
        StartCaptionsRequest.applyAppLanguage(app.settings)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            setShowWhenLocked(true)
            setTurnScreenOn(true)
        } else {
            @Suppress("DEPRECATION")
            window.addFlags(WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON)
        }
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        volumeControlStream = AudioManager.STREAM_VOICE_CALL
        enableEdgeToEdge()
        if (savedInstanceState == null) answer(intent)
        setContent { CallOnly(app, onAnswer = ::answer, onDone = ::leave) }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        answer(intent)
    }

    override fun onStart() {
        super.onStart()
        captions.screenStarted()
    }

    override fun onStop() {
        captions.screenStopped(rebuilding = isChangingConfigurations)
        super.onStop()
    }

    private fun answer(intent: Intent) {
        val id = intent.getStringExtra(CALL_ID)
        when {
            // A tap on the notification itself. On an unlocked phone the app
            // shows the call; one that is over by now has its card there.
            intent.action == ACTION_SHOW -> if (id == null || captions.calls.screen.value.callId != id || !staysHere()) handOver()
            intent.action != ACTION_ANSWER || id == null || !answer(id) -> leave()
        }
    }

    private fun staysHere() = locked(this) || captions.calls.simple

    private fun answer(id: String): Boolean {
        if ((captions.calls.screen.value as? CallScreen.Ringing)?.call?.id != id) return false
        return captions.calls.answer(id).also { if (it) answered() }
    }

    private fun answered() {
        if (!staysHere()) handOver()
    }

    private fun handOver() {
        startActivity(Intent(this, MainActivity::class.java).setAction(CALL_IN_THE_APP).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        finish()
    }

    private fun leave() = finish()

    companion object {
        private const val ACTION_ANSWER = "com.arbelonson.ozen.ANSWER_CALL"
        /** Asks the app to bring the call in front of whatever is open in it. */
        const val CALL_IN_THE_APP = "com.arbelonson.ozen.CALL_IN_THE_APP"
        private const val ACTION_SHOW = "com.arbelonson.ozen.SHOW_THE_CALL"
        private const val CALL_ID = "callId"

        fun show(context: Context, callId: String): Intent =
            Intent(context, CallActivity::class.java).setAction(ACTION_SHOW).putExtra(CALL_ID, callId).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)

        fun answer(context: Context, callId: String): Intent =
            Intent(context, CallActivity::class.java).setAction(ACTION_ANSWER).putExtra(CALL_ID, callId).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)

        internal var locked: (Context) -> Boolean = { it.getSystemService(KeyguardManager::class.java)?.isKeyguardLocked == true }
    }
}

@Composable
private fun CallOnly(app: OzenApplication, onAnswer: (String) -> Boolean, onDone: () -> Unit) {
    val current by app.settings.current.collectAsStateWithLifecycle()
    val screen by app.captions.calls.screen.collectAsStateWithLifecycle()
    LaunchedEffect(screen == CallScreen.None) { if (screen == CallScreen.None) onDone() }
    // Back leaves the call going; its notification brings it back.
    BackHandler(onBack = onDone)
    val moreContrast = phoneAsksForMoreContrast()
    val look = CaptionTheme.of(current.display.theme, isSystemInDarkTheme(), moreContrast)
    OzenTheme(dark = !look.isLight, highContrast = moreContrast || current.display.theme == DisplayPreferences.Theme.HighContrast) {
        CompositionLocalProvider(LocalLayoutDirection provides if (Localization.language.isRightToLeft) LayoutDirection.Rtl else LayoutDirection.Ltr) {
            SimpleCall(app.captions, screen, look, current.display.fontSize, onAnswer = { onAnswer(it) }, onDone = {
                app.captions.calls.putAway()
                onDone()
            })
        }
    }
}

/** [SimpleCallScreen] with the call as it goes, and a safety alert over it when the room has one. */
@Composable
internal fun SimpleCall(captions: CaptionSession, screen: CallScreen, look: CaptionTheme, captionSize: Double, onAnswer: (String) -> Unit, onDone: () -> Unit) {
    val calls = captions.calls
    val state by CaptionState.screen.collectAsStateWithLifecycle()
    val nobodySpeaks by calls.nobodySpeaks.collectAsStateWithLifecycle()
    val endsSoon by calls.endsSoon.collectAsStateWithLifecycle()
    val callerUnheard by calls.callerUnheard.collectAsStateWithLifecycle()
    val aloud by calls.aloud.collectAsStateWithLifecycle()
    val microphoneOn by captions.callMicrophoneOn.collectAsStateWithLifecycle()
    val roomIsSilent by captions.roomIsSilent.collectAsStateWithLifecycle()
    val kept by captions.lastCallWords.collectAsStateWithLifecycle()
    val words = wordsOf(screen, state.lines, calls.lineBefore, kept, calls.talkedIn)
    val sound = state.sound?.takeIf { it.event.importance >= SoundEvent.Importance.High }
    LaunchedEffect(sound?.id) {
        if (sound == null) return@LaunchedEffect
        kotlinx.coroutines.delay((captions.soundBannerSecondsLeft(sound) * 1_000).toLong())
        captions.dismissSoundAlert(sound.id)
    }
    SimpleCallScreen(
        screen,
        words,
        captionsRun = state.captionsRunning,
        failure = (state.phase as? PipelinePhase.Failed)?.reason,
        callerUnheard = !microphoneOn && (callerUnheard || roomIsSilent),
        nobodySpeaks = nobodySpeaks,
        endsSoon = endsSoon,
        look = look,
        chosenSize = captionSize,
        onAnswer = onAnswer,
        onDecline = calls::decline,
        onHangUp = calls::hangUp,
        onDone = onDone,
        aloud = aloud.takeIf { ((screen as? CallScreen.Talking)?.call ?: (screen as? CallScreen.Over)?.call)?.source == CallSource.Link },
        onAloud = calls::setAloud,
        paragraphs = calls.paragraphs,
        times = remember(words) { captions.wordTimes() },
        alert = { if (sound != null) SoundAlertBanner(sound) { captions.dismissSoundAlert(sound.id) } },
    )
}
