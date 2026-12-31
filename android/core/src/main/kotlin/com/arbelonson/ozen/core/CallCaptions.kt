package com.arbelonson.ozen.core

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.stateIn
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

/**
 * Ties the call line to the captions, so neither screen has to: opens and
 * closes the line as the settings say, turns the captions to the caller
 * when a call connects and back afterwards, shows the caller what was
 * understood, and ends the call when captions stop or a real phone call
 * comes in. Built once by the app, next to the pipeline, and kept.
 *
 * Screens show the line itself; from here they need [settingsChanged] and
 * [microphoneIsOn]. In the app:
 *
 *     val audio = CallAudioSwitch(the real microphone)
 *     val pipeline = CaptionPipeline(scope, audio, ...)
 *     val line = HomeCallLine(scope, WebSocketConnector(...)) { computer from the settings, or null }
 *     val calls = CallCaptions(scope, line, audio, pipeline, { settings }) { call -> start a conversation }
 *     calls.settingsChanged()
 *
 * The line works before any of the rest exists. What the caller says until
 * captions are ready is kept, and captioned then.
 *
 * What it sees to, whatever the screens do:
 * - The microphone reaches the caller only once the computer says the call
 *   is connected, never at the tap of Answer.
 * - A call by link never rings during a sounds-only night. An ordinary
 *   call always rings.
 * - The caller is shown only this call's own lines, never what the room
 *   said, an earlier line, or anyone marked not to be captioned.
 * - Sound alerts go on listening to the room.
 *
 * [audio] is the one the pipeline was made with. [settings] gives the
 * settings as they are now. A call that is already connected is taken up at
 * once. Everything runs on the main thread.
 *
 * [newConversation] is asked to close the conversation on screen and start
 * another, because only the app knows History: with the call, as it
 * connects and before its first line, for one titled "Call with Dana" (the
 * name may be empty); with null after its last line, for an ordinary one.
 */
class CallCaptions(
    scope: CoroutineScope,
    private val line: CallLine,
    private val audio: CallAudioSwitch,
    private val pipeline: CaptionPipeline,
    private val settings: () -> AppSettings,
    private val newConversation: (IncomingCall?) -> Unit,
) {
    /**
     * For the bar over the captions: the caller hears this phone's
     * microphone right now. False while muted, and also for the moment the
     * microphone itself is starting over.
     */
    val microphoneIsOn: StateFlow<Boolean> =
        combine(line.phase, line.isMuted, audio.isCapturing) { _, _, capturing -> capturing && line.sendsMicrophone }
            .stateIn(scope, SharingStarted.Eagerly, false)

    init {
        line.onPhaseChange = ::changed
        line.mayRing = { it.source == CallSource.Line || !pipeline.soundsOnlyChosen }
        if (line.phase.value.isConnected) changed(line.phase.value)
    }

    /**
     * Call at launch and after every change of the settings: opens the line
     * when calls are on, closes it when they are off, and connects again
     * when the computer's address, its code or the shown name changed. Safe
     * to call often.
     */
    fun settingsChanged() {
        if (settings().calls.takesCalls) line.open() else line.close()
    }

    private fun changed(phase: CallPhase) {
        val sound = line.sound
        if (phase is CallPhase.Connected && sound != null) audio.enter(sound) else audio.leave()
    }
}

/**
 * [showsCallerWhatWasHeard]: the caller sees the captions of what they
 * say, and can repeat a word that came out wrong. [usesSimpleScreen]: a call
 * is only who it is, very large captions and Hang up, for a person who
 * should have nothing else to do.
 */
data class CallSettings(
    val takesCalls: Boolean = false,
    val nameShownToCallers: String = "",
    val showsCallerWhatWasHeard: Boolean = true,
    val usesSimpleScreen: Boolean = false,
) {
    internal fun toJsonObject(): JsonObject = buildJsonObject {
        put("takesCalls", takesCalls)
        put("nameShownToCallers", nameShownToCallers)
        put("showsCallerWhatWasHeard", showsCallerWhatWasHeard)
        put("usesSimpleScreen", usesSimpleScreen)
    }

    companion object {
        internal fun fromJsonObject(saved: JsonObject): CallSettings {
            fun flag(key: String) = (saved[key] as? JsonPrimitive)?.takeIf { !it.isString }?.booleanOrNull
            return CallSettings(
                takesCalls = flag("takesCalls") ?: false,
                nameShownToCallers = (saved["nameShownToCallers"] as? JsonPrimitive)?.takeIf { it.isString }?.content ?: "",
                showsCallerWhatWasHeard = flag("showsCallerWhatWasHeard") ?: true,
                usesSimpleScreen = flag("usesSimpleScreen") ?: false,
            )
        }
    }
}
