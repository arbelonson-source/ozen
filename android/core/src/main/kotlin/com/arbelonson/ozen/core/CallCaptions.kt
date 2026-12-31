package com.arbelonson.ozen.core

import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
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
 *     val calls = CallCaptions(scope, line, audio, pipeline, { settings }, { "its name (in the call)" }) { call -> start a conversation }
 *     calls.settingsChanged()
 *
 * The line works before any of the rest exists. What the caller says until
 * captions are ready is kept, and captioned then.
 *
 * Captions that are paused, off or were never started are started for the
 * call, with no screen needed, and afterwards are again what they were. If
 * they can't start, the call goes on without them and the pipeline's phase
 * has the reason. A person who pauses or stops them ends the call, and they
 * stay as the person left them.
 *
 * What it sees to, whatever the screens do:
 * - The microphone reaches the caller only once the computer says the call
 *   is connected, never at the tap of Answer.
 * - A call by link never rings during a sounds-only night, and nothing
 *   rings during a real phone call. An ordinary call rings at night too.
 * - The caller is shown only this call's own lines, never what the room
 *   said, an earlier line, or anyone marked not to be captioned.
 * - Sound alerts go on listening to the room.
 *
 * [scope] is the pipeline's. [audio] is the one the pipeline was made with.
 * [settings] gives the settings as they are now. A call that is already
 * connected is taken up at once. Everything runs on the main thread.
 *
 * [speaker] is what stands over the lines of a caller who typed a name. Say
 * there that it is someone in the call ("Dana (in the call)"): the name is
 * only what was typed, and a saved voice may have it too.
 *
 * [newConversation] is asked to close the conversation on screen and start
 * another, because only the app knows History: with the call, as it
 * connects and before its first line, for one titled "Call with Dana" (the
 * name may be empty); with null after its last line, for an ordinary one.
 * It runs just before captions start for the call, so it is also the place
 * for what the system wants before that, such as the listening service.
 */
class CallCaptions(
    private val scope: CoroutineScope,
    private val line: CallLine,
    private val audio: CallAudioSwitch,
    private val pipeline: CaptionPipeline,
    private val settings: () -> AppSettings,
    private val speaker: (IncomingCall) -> String,
    private val newConversation: (IncomingCall?) -> Unit,
) {
    private sealed interface Before {
        data object Running : Before

        data object Paused : Before

        data object Off : Before

        data class SoundsOnly(val paused: Boolean) : Before
    }

    /**
     * For the bar over the captions: the caller hears this phone's
     * microphone right now. False while muted, while the microphone is
     * starting over, and from the moment the call connects or a mute ends
     * until the first piece of sound has really gone out: a tenth of a
     * second, or about a second on a phone whose recorder doesn't say when
     * it recorded.
     */
    val microphoneIsOn: StateFlow<Boolean> =
        combine(line.phase, line.isMuted, audio.isCapturing, audio.reachesCaller, audio.roomIsSilent) { _, _, capturing, reaches, silent ->
            capturing && reaches && !silent && line.sendsMicrophone
        }.stateIn(scope, SharingStarted.Eagerly, false)

    /**
     * In this call the microphone delivers nothing, though it should be on:
     * the caller hears nothing, and no sound in the room can alert. It is
     * started over again and again meanwhile. Captions of the caller go on.
     */
    val roomIsSilent: StateFlow<Boolean> get() = audio.roomIsSilent

    /**
     * Why [roomIsSilent]: the person hasn't allowed Ozen to hear the
     * microphone, or hasn't been asked yet. False when the microphone is
     * allowed and just doesn't work, which nobody can do much about.
     */
    val microphoneIsNotAllowed: StateFlow<Boolean> get() = audio.isNotAllowed

    // What captions were when the call began; null outside a call.
    private var before: Before? = null

    // The person stopped or paused them since: that is their newest wish.
    private var personDecided = false

    // Captions wait for a real phone call to give the microphone back.
    private var resumesAfterPhoneCall = false
    private var turn = Any()
    private var following: Job? = null
    private var watching: Job? = null

    init {
        line.onPhaseChange = ::changed
        line.mayRing = { !pipeline.isInPhoneCall && (it.source == CallSource.Line || !pipeline.soundsOnlyChosen) }
        audio.onRoomSilent = pipeline::roomWentSilent
        pipeline.onCallEvent = ::captionsSaid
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
        if (phase is CallPhase.Connected && sound != null) {
            audio.enter(sound, scope)
            watchTheRoom()
            val mine = Any().also { turn = it }
            scope.launch { begin(phase.call, mine) }
        } else if (phase is CallPhase.Ended && audio.isInCall) {
            audio.leave()
            watching?.cancel()
            watching = null
            val mine = Any().also { turn = it }
            scope.launch { finish(mine) }
        }
    }

    private fun captionsSaid(event: CaptionPipeline.CallEvent) {
        when (event) {
            CaptionPipeline.CallEvent.CaptionsEnded -> {
                if (before == null && !audio.isInCall) return
                personDecided = true
                resumesAfterPhoneCall = false
                line.hangUp()
            }
            is CaptionPipeline.CallEvent.PhoneCall -> if (event.began) {
                line.decline()
                line.hangUp()
            } else if (resumesAfterPhoneCall) {
                resumesAfterPhoneCall = false
                if (pipeline.phase == PipelinePhase.Paused && before == null) scope.launch { pipeline.resume(settings()) }
            }
        }
    }

    private suspend fun begin(call: IncomingCall, mine: Any) {
        if (turn !== mine) return
        if (before == null) {
            before = whatCaptionsAre()
            personDecided = false
        }
        resumesAfterPhoneCall = false
        if (pipeline.phase != PipelinePhase.Idle || pipeline.soundsOnlyChosen) pipeline.pauseForCall()
        newConversation(call)
        follow(call)
        pipeline.resume(settings())
        if (pipeline.phase == PipelinePhase.Idle) pipeline.start(settings())
        // Captions that never got as far as the microphone (another file is
        // being transcribed, say) must not leave the caller with silence.
        if (!callerHearsNobody(mine) || audio.requestPermission() != AudioPermission.Granted || !callerHearsNobody(mine)) return
        try {
            audio.prepareSession(settings().preferredInputUID)
        } catch (error: CancellationException) {
            throw error
        } catch (_: Exception) {
        }
    }

    private fun callerHearsNobody(mine: Any) = turn === mine && audio.isInCall && !audio.isCapturing.value

    private suspend fun finish(mine: Any) {
        if (turn !== mine || before == null) return
        pipeline.waitForLastWords()
        if (turn !== mine) return
        val was = before ?: return
        before = null
        following?.cancel()
        following = null
        if (personDecided) {
            pipeline.callIsOver()
            newConversation(null)
            return
        }
        pipeline.pauseForCall()
        pipeline.callIsOver()
        newConversation(null)
        when (was) {
            Before.Running -> if (pipeline.isInPhoneCall) resumesAfterPhoneCall = true else pipeline.resume(settings())
            Before.Paused -> Unit
            Before.Off -> pipeline.stop()
            is Before.SoundsOnly -> {
                if (!was.paused) pipeline.stop()
                pipeline.listenForSoundsOnly(settings(), broughtBack = true)
            }
        }
    }

    private fun watchTheRoom() {
        watching?.cancel()
        watching = scope.launch {
            while (isActive) {
                delay(1.seconds)
                audio.secondPassed()
            }
        }
    }

    private fun whatCaptionsAre(): Before = when {
        pipeline.soundsOnlyChosen -> Before.SoundsOnly(paused = pipeline.phase == PipelinePhase.Paused)
        pipeline.phase == PipelinePhase.Idle -> Before.Off
        pipeline.phase == PipelinePhase.Paused -> Before.Paused
        else -> Before.Running
    }

    // Shows the caller their newest lines as they come, when the setting is
    // on. Only what is on this phone's screen: a line held back for a hidden
    // voice never gets here.
    private fun follow(call: IncomingCall) {
        pipeline.callBegan(if (call.source == CallSource.Link && call.name.isNotEmpty()) speaker(call) else "")
        following?.cancel()
        following = null
        if (call.source != CallSource.Link) return
        following = scope.launch {
            var told = ""
            while (isActive) {
                if (settings().calls.showsCallerWhatWasHeard) {
                    val heard = pipeline.newestLinesOfThisCall(HEARD_LINES).joinToString(" ") { it.text }
                    if (heard != told) {
                        told = heard
                        line.heard(heard)
                    }
                }
                delay(HEARD_SECONDS.seconds)
            }
        }
    }

    private companion object {
        /** How often the caller's page is told what was understood. */
        const val HEARD_SECONDS = 0.5

        /** The caller checks what they said last, so older lines aren't sent. */
        const val HEARD_LINES = 12
    }
}

/**
 * Where the caller's own voice plays when a call begins, for a person who
 * hears some of it. Captions come either way. [Ear] is also a headset or a
 * hearing aid: everything that only one person listens to.
 */
enum class CallerVoice(val rawValue: String) {
    Ear("ear"),
    Aloud("aloud"),
    Off("off"),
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
    val callerVoice: CallerVoice = CallerVoice.Ear,
) {
    internal fun toJsonObject(): JsonObject = buildJsonObject {
        put("takesCalls", takesCalls)
        put("nameShownToCallers", nameShownToCallers)
        put("showsCallerWhatWasHeard", showsCallerWhatWasHeard)
        put("usesSimpleScreen", usesSimpleScreen)
        put("callerVoice", callerVoice.rawValue)
    }

    companion object {
        internal fun fromJsonObject(saved: JsonObject): CallSettings {
            fun flag(key: String) = (saved[key] as? JsonPrimitive)?.takeIf { !it.isString }?.booleanOrNull
            return CallSettings(
                takesCalls = flag("takesCalls") ?: false,
                nameShownToCallers = (saved["nameShownToCallers"] as? JsonPrimitive)?.takeIf { it.isString }?.content ?: "",
                showsCallerWhatWasHeard = flag("showsCallerWhatWasHeard") ?: true,
                usesSimpleScreen = flag("usesSimpleScreen") ?: false,
                callerVoice = CallerVoice.entries.find { it.rawValue == (saved["callerVoice"] as? JsonPrimitive)?.takeIf { value -> value.isString }?.content } ?: CallerVoice.Ear,
            )
        }
    }
}
