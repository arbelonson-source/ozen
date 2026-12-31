package com.arbelonson.ozen

import com.arbelonson.ozen.core.ReplySettle
import com.arbelonson.ozen.core.SpeakingOutput
import com.arbelonson.ozen.core.SpeechPauseCoordinator
import com.arbelonson.ozen.core.SpeechSynthesizing
import com.arbelonson.ozen.core.tr
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch

class SpokenReplies(
    private val voice: SpeechSynthesizing,
    private val scope: CoroutineScope,
    private val captions: Captions,
    private val route: () -> SpeakingOutput.Kind = { SpeakingOutput.Kind.PhoneSpeaker },
    private val latencyMillis: () -> Int? = { null },
    private val now: () -> Long = { System.nanoTime() / 1_000_000 },
) {
    interface Captions {
        val isListening: Boolean
        val isPaused: Boolean
        val duringCall: Boolean

        fun pause()

        fun resume()
    }

    private val hold = SpeechPauseCoordinator()
    private var started = false
    private var settleUntil = 0L

    private var lastReply: Pair<String, Float>? = null

    var onSpeaking: ((Boolean) -> Unit)? = null

    /** On from before the microphone could hear the phone's voice until its last sound has died away. */
    var onSound: ((Boolean) -> Unit)? = null

    val notSpoken = MutableStateFlow(false)

    init {
        voice.onSpeakingChanged = ::speakingChanged
        voice.onNotSpoken = { notSpoken.value = true }
    }

    val isSpeaking: Boolean get() = voice.isSpeaking

    val holdsCaptions: Boolean get() = hold.isHoldingCaptions

    val holdsCaptionsForAPhrase: Boolean get() = hold.isHoldingCaptions && !captions.duringCall

    fun canSay(text: String): Boolean = voice.canSay(text)

    fun speak(text: String, rate: Float): Boolean {
        val trimmed = text.trim()
        if (trimmed.isEmpty() || !voice.canSay(trimmed)) return false
        notSpoken.value = false
        lastReply = trimmed to rate
        onSound?.invoke(true)
        if (hold.willSpeak(captions.isListening)) captions.pause()
        voice.speak(trimmed, rate)
        return true
    }

    fun speakAgain(): Boolean = lastReply?.let { (text, rate) -> speak(text, rate) } ?: false

    fun askToRepeat(rate: Float): Boolean = speak(REPEAT_REQUEST, rate)

    fun dismissNotSpoken() {
        notSpoken.value = false
    }

    fun stop() {
        notSpoken.value = false
        voice.stop()
    }

    fun userTookControl() = hold.userTookControl()

    fun callChanged(began: Boolean) {
        if (began && (hold.isHoldingCaptions || voice.isBusy)) voice.stop()
        if (!began && hold.callEnded(captions.isPaused)) captions.resume()
    }

    fun captionsCameOn() {
        if (captions.isListening && voice.isBusy && hold.captionsCameOnWhileSpeaking()) captions.pause()
    }

    private fun speakingChanged(speaking: Boolean) {
        onSpeaking?.invoke(speaking)
        if (speaking) {
            started = true
            return
        }
        val spoken = started
        started = false
        val generation = hold.speechWentQuiet()
        val wait = (ReplySettle.seconds(spoken, route(), latencyMillis()) * 1_000).toLong()
        settleUntil = maxOf(settleUntil, now() + wait)
        scope.launch {
            delay((settleUntil - now()).coerceAtLeast(0))
            if (!voice.isBusy) onSound?.invoke(false)
            if (generation != null && hold.shouldResume(generation, voice.isBusy, captions.isPaused, captions.duringCall)) captions.resume()
        }
    }

    companion object {
        val REPEAT_REQUEST: String get() = tr("סליחה, אפשר לחזור על זה?", "Sorry, could you say that again?")
    }
}
