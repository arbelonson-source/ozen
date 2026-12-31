package com.arbelonson.ozen.core

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow

data class CallComputer(
    val address: String,
    val certificatePin: String? = null,
    val pairingCode: String,
    val shownName: String = "",
)

class HomeCallLine(
    private val scope: CoroutineScope,
    private val connector: HomeServerConnecting,
    private val client: String = "",
    private val now: () -> Double = { System.currentTimeMillis() / 1000.0 },
    private val sleep: suspend (Long) -> Unit = { delay(it) },
    private val computer: suspend () -> CallComputer?,
) : CallLine {
    override val state = MutableStateFlow<CallLineState>(CallLineState.Off)
    override val link = MutableStateFlow<String?>(null)
    override val needsAwayAddress = MutableStateFlow(false)
    override val phase = MutableStateFlow<CallPhase>(CallPhase.Idle)
    override val isMuted = MutableStateFlow(false)
    override val isQuiet = MutableStateFlow(false)
    override val endsSoon = MutableStateFlow(false)
    override var sound: CallSound? = null
        private set
    override var onPhaseChange: ((CallPhase) -> Unit)? = null
    override var mayRing: (IncomingCall) -> Boolean = { true }

    override fun open() {
        if (state.value == CallLineState.Off) state.value = CallLineState.Connecting
    }

    override fun open(call: IncomingCall) {
        open()
        if (!phase.value.isBusy) phase.value = CallPhase.Ringing(call)
    }

    override fun registerDevice(pushToken: String?, sandbox: Boolean) = Unit

    override fun close() {
        state.value = CallLineState.Off
    }

    override fun answer() = Unit

    override fun decline() = Unit

    override fun hangUp() = Unit

    override fun setMuted(muted: Boolean) {
        isMuted.value = muted
    }

    override fun say(text: String) = Unit

    override fun heard(text: String) = Unit

    override fun makeNewLink() = Unit

    override fun clearEnded() {
        if (phase.value is CallPhase.Ended) phase.value = CallPhase.Idle
    }
}
