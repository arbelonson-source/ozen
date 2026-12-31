package com.arbelonson.ozen

import com.arbelonson.ozen.core.SpeechSynthesizing

internal class FakeVoice : SpeechSynthesizing {
    override var isSpeaking = false
    override var isBusy = false
    override var hasHebrewVoice = true
    override var onSpeakingChanged: ((Boolean) -> Unit)? = null
    override var onNotSpoken: (() -> Unit)? = null
    var refuses = false
    val said = mutableListOf<String>()
    val rates = mutableListOf<Float>()

    override fun refreshVoice() = Unit

    override fun speak(text: String, rate: Float) {
        said += text
        rates += rate
        if (refuses) {
            onSpeakingChanged?.invoke(false)
            return
        }
        isBusy = true
        isSpeaking = true
        onSpeakingChanged?.invoke(true)
    }

    override fun stop() = finish()

    fun engineFailed() {
        finish()
        onNotSpoken?.invoke()
    }

    fun finish() {
        isBusy = false
        isSpeaking = false
        onSpeakingChanged?.invoke(false)
    }
}
