package com.arbelonson.ozen

import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Call
import androidx.compose.material.icons.rounded.Computer
import androidx.compose.material.icons.rounded.CreditCard
import androidx.compose.material.icons.rounded.Download
import androidx.compose.material.icons.rounded.ErrorOutline
import androidx.compose.material.icons.rounded.GraphicEq
import androidx.compose.material.icons.rounded.Hearing
import androidx.compose.material.icons.rounded.Key
import androidx.compose.material.icons.rounded.Memory
import androidx.compose.material.icons.rounded.Mic
import androidx.compose.material.icons.rounded.MicOff
import androidx.compose.material.icons.rounded.Pause
import androidx.compose.material.icons.rounded.PauseCircle
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.PlayCircle
import androidx.compose.material.icons.rounded.Public
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.Schedule
import androidx.compose.material.icons.rounded.Settings
import androidx.compose.material.icons.rounded.Stop
import androidx.compose.material.icons.rounded.Storage
import androidx.compose.material.icons.rounded.VolumeUp
import androidx.compose.material.icons.rounded.Warning
import androidx.compose.material.icons.rounded.Wifi
import androidx.compose.material.icons.rounded.Lock
import androidx.compose.material.icons.rounded.WifiOff
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import com.arbelonson.ozen.core.ByteSize
import com.arbelonson.ozen.core.CloudKeyCheck
import com.arbelonson.ozen.core.CloudSpeechError
import com.arbelonson.ozen.core.cloudKeyWasRejected
import com.arbelonson.ozen.core.cloudSecureLinkFailed
import com.arbelonson.ozen.core.cloudTimedOut
import com.arbelonson.ozen.core.DamagedModelNotice
import com.arbelonson.ozen.core.CaptionProblemText
import com.arbelonson.ozen.core.EnginePreparationProgress
import com.arbelonson.ozen.core.EngineUnavailability
import com.arbelonson.ozen.core.HomeServer
import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.MobileDataNote
import com.arbelonson.ozen.core.NetworkConditions
import com.arbelonson.ozen.core.PipelineFailure
import com.arbelonson.ozen.core.PipelinePhase
import com.arbelonson.ozen.core.ScheduledRetry
import com.arbelonson.ozen.core.StoppedCaptionsNotice
import com.arbelonson.ozen.core.TranscriptionEngineKind
import com.arbelonson.ozen.core.UILanguage
import com.arbelonson.ozen.core.WhisperModelCatalog
import com.arbelonson.ozen.core.tr
import com.arbelonson.ozen.ui.EmptyState
import com.arbelonson.ozen.ui.PrimaryButton
import com.arbelonson.ozen.ui.ProgressState
import com.arbelonson.ozen.ui.TonalButton
import java.text.BreakIterator
import kotlin.math.abs
import kotlin.math.floor

/** What a status colour stands for; the screen picks the actual shade. */
enum class PhaseTint {
    /** Nothing is running. */
    Inactive,

    /** Getting ready: asking, downloading, loading. */
    Working,

    /** Captions are coming in. */
    Active,

    /** Paused or waiting, something is worth a look. */
    Attention,

    /** Stopped, and it needs fixing. */
    Problem,
}

/**
 * Turns the pipeline's structured state into what the status control
 * shows: a short title, an optional second line saying what to do about
 * it, an icon, a tint, and a progress value when one exists. The pipeline
 * itself never produces user-facing text: every string lives here, in one
 * place, so the whole app's status vocabulary can be read (and translated)
 * top to bottom.
 */
class PhasePresentation private constructor(
    val title: String,
    val detail: String?,
    val systemImage: String,
    val tint: PhaseTint,
    val progress: Double? = null,
    val isBusy: Boolean = false,
    val action: Action = Action.None,
) {
    enum class MicrophoneReply { Trying, Busy, Stuck }

    fun withSoundWarning(stopped: Boolean): PhasePresentation =
        if (!stopped) this else PhasePresentation(
            title, StoppedCaptionsNotice.withSoundWarning(detail), systemImage, tint, progress, isBusy, action,
        )

    enum class Action {
        None,
        Start,
        Pause,
        Resume,

        /** Cut the phone off mid-phrase; captions then come back by themselves. */
        StopSpeaking,
        Retry,
        OpenSystemSettings,
        OpenEngineSettings,

        /** Settings, opened where the phone's own backup model is offered. */
        OpenBackupSettings,

        /** Ask before downloading the model over cellular data. */
        ConfirmCellularDownload,

        /** The same question, which now offers captions with the phone's built-in recognition first. */
        CaptionsWhileWaiting,
    }

    /** The Material symbol for [systemImage], whose names come from the shared status vocabulary. */
    val icon: ImageVector
        get() = when (systemImage) {
            "phone.fill" -> Icons.Rounded.Call
            "play.circle.fill" -> Icons.Rounded.PlayCircle
            "pause.circle.fill" -> Icons.Rounded.PauseCircle
            "mic.badge.plus", "mic" -> Icons.Rounded.Mic
            "mic.slash" -> Icons.Rounded.MicOff
            "waveform", "waveform.badge.plus" -> Icons.Rounded.GraphicEq
            "ear" -> Icons.Rounded.Hearing
            "speaker.wave.2.fill" -> Icons.Rounded.VolumeUp
            "arrow.clockwise" -> Icons.Rounded.Refresh
            "arrow.down.circle" -> Icons.Rounded.Download
            "gearshape.2" -> Icons.Rounded.Settings
            "cpu" -> Icons.Rounded.Memory
            "flame" -> Icons.Rounded.Memory
            "globe" -> Icons.Rounded.Public
            "wifi" -> Icons.Rounded.Wifi
            "wifi.slash", "wifi.exclamationmark" -> Icons.Rounded.WifiOff
            "externaldrive.badge.exclamationmark" -> Icons.Rounded.Storage
            "key" -> Icons.Rounded.Key
            "creditcard" -> Icons.Rounded.CreditCard
            "clock" -> Icons.Rounded.Schedule
            "lock.slash" -> Icons.Rounded.Lock
            "desktopcomputer.trianglebadge.exclamationmark" -> Icons.Rounded.Computer
            else -> if (tint == PhaseTint.Problem) Icons.Rounded.ErrorOutline else Icons.Rounded.Warning
        }

    /** Whether this is a getting-ready state that finishes by itself, as against one that waits for a person. */
    val isProgress: Boolean
        get() = isBusy && tint == PhaseTint.Working

    val detailFitsInStatus: Boolean
        get() = (detail?.let(::characterCount) ?: 0) <= STATUS_DETAIL_CAPACITY

    /**
     * The detail beside the status button, as on the iPhone: the "Tap to
     * pause" the button's own words now say is left out, alone or after a
     * " · ", so the state line reads "Listening · Can't reach the home
     * computer, so the phone carries on by itself" under "Pause captions".
     */
    val stateDetail: String?
        get() {
            val detail = detail ?: return null
            if (action == Action.None) return detail
            if (action == Action.StopSpeaking) return detail.substringBefore(" · ")
            val hints = listOf(
                tr("הקישו כדי להשהות", "Tap to pause"),
                tr("הקישו כדי להמשיך", "Tap to continue"),
                tr("הקישו כדי להתחיל", "Tap to start"),
                tr("הקישו כדי להחזיר כתוביות", "Tap to bring captions back"),
            )
            if (detail in hints) return null
            return hints.firstOrNull { detail.endsWith(" · $it") }?.let { detail.dropLast(it.length + 3) } ?: detail
        }

    companion object {
        /** Sound alerts are paused with the captions for a recording only when no microphone is listening for sounds meanwhile. */
        private fun pausedForARecording(soundAlertsPaused: Boolean) = PhasePresentation(
            title = if (soundAlertsPaused) {
                tr("הכתוביות והתראות הצליל מושהות בזמן שהקלטה הופכת לטקסט", "Captions and sound alerts are paused while a recording is turned into text")
            } else {
                tr("הכתוביות מושהות בזמן שהקלטה הופכת לטקסט", "Captions are paused while a recording is turned into text")
            },
            detail = tr("הן יחזרו לבד כשהיא תסתיים", "They come back when it’s done"),
            systemImage = "pause.circle.fill",
            tint = PhaseTint.Attention,
        )

        fun soundAlertsPausedForRecording(alertsOn: Boolean, listeningForSounds: Boolean): Boolean = alertsOn && !listeningForSounds

        /**
         * About what two lines of the status button hold on an ordinary
         * phone: 17-18 Hebrew letters a line. A longer detail was cut off
         * with an ellipsis, losing exactly its last part ("ask whoever set
         * up the phone"), so it goes on its own full-width line under the
         * buttons.
         */
        const val STATUS_DETAIL_CAPACITY = 36

        operator fun invoke(
            phase: PipelinePhase,
            engine: TranscriptionEngineKind?,
            interruptedBySystem: Boolean,
            scheduledRetry: ScheduledRetry? = null,
            downloadSecondsRemaining: Double? = null,
            pausedForSpeech: Boolean = false,
            coveringForCloud: Boolean = false,
            coveredEngine: TranscriptionEngineKind? = null,
            coverReason: EngineUnavailability.Kind? = null,
            offerBackup: Boolean = false,
            network: NetworkConditions? = null,
            soundsOnly: Boolean = false,
            builtInOffered: Boolean = false,
            modelGettingReady: Boolean = false,
            modelJustReady: Boolean = false,
            coverDetail: String? = null,
            spokenLanguage: UILanguage = UILanguage.Hebrew,
            pausedForRecording: Boolean = false,
            soundAlertsPaused: Boolean = false,
            coveredByStarterModel: Boolean = false,
            soundAlertsNotWorking: Boolean = false,
            soundsOnlyStartingAgain: Boolean = false,
            canRetrySounds: Boolean = false,
            microphoneReply: MicrophoneReply? = null,
        ): PhasePresentation {
            val audioFailed = phase.failure?.kind == PipelineFailure.Kind.AudioSessionFailed
            if ((interruptedBySystem && microphoneReply != null) ||
                (audioFailed && microphoneReply == MicrophoneReply.Stuck)
            ) {
                if (microphoneReply == MicrophoneReply.Stuck) {
                    return PhasePresentation(
                        title = tr("המיקרופון לא מגיב", "The microphone isn’t responding"),
                        detail = tr("סגרו את Ozen לגמרי ופתחו שוב", "Close Ozen completely, then open it again."),
                        systemImage = "phone.fill",
                        tint = PhaseTint.Attention,
                        action = Action.Retry,
                    )
                }
                val trying = microphoneReply == MicrophoneReply.Trying
                return PhasePresentation(
                    title = if (trying) tr("מפעילים את המיקרופון", "Starting the microphone") else tr("אפליקציה אחרת עדיין משתמשת במיקרופון", "Another app still has the microphone"),
                    detail = if (trying) null else tr("סיימו את השיחה או סגרו את האפליקציה ונסו שוב בלחיצה", "End the call or close that app, then tap again."),
                    systemImage = "phone.fill",
                    tint = PhaseTint.Attention,
                    action = Action.Retry,
                )
            }
            // Only captions the call interrupted come back when it ends: ones
            // paused or stopped by hand stay that way, and saying they would
            // continue on their own was false. So was it over a failure nothing
            // retries (no key, no microphone permission): the call ending
            // doesn't bring those back, and their own screen says what to do.
            val failedForGood = phase is PipelinePhase.Failed && scheduledRetry == null
            val onlySounds = soundsOnly && !pausedForSpeech && (phase == PipelinePhase.Idle || phase == PipelinePhase.Paused)
            if (onlySounds && interruptedBySystem) {
                return PhasePresentation(
                    title = tr("ההתראות על צלילים מושהות בגלל שיחה או אפליקציה אחרת", "Sound alerts paused for a call or another app"),
                    detail = tr("הן ימשיכו לבד כשהמיקרופון יתפנה", "They’ll continue on their own once the microphone is free"),
                    systemImage = "phone.fill",
                    tint = PhaseTint.Attention,
                    action = if (canRetrySounds) Action.Retry else Action.None,
                )
            }
            if (onlySounds && !pausedForRecording) {
                // The night notification shows this title, and someone asleep
                // trusts it for a smoke alarm: sounds alone being chosen is
                // not enough to say that they are listened for.
                return PhasePresentation(
                    title = when {
                        soundsOnlyStartingAgain -> tr("ההתראות על צלילים מופעלות מחדש", "Sound alerts are starting again")
                        soundAlertsNotWorking -> StoppedCaptionsNotice.soundAlertsNotWorkingTitle()
                        else -> tr("מאזינה לצלילים בלבד", "Listening for sounds only")
                    },
                    detail = tr("הקישו כדי להחזיר כתוביות", "Tap to bring captions back"),
                    systemImage = "ear",
                    tint = if (soundsOnlyStartingAgain || soundAlertsNotWorking) PhaseTint.Attention else PhaseTint.Active,
                    action = if (phase == PipelinePhase.Idle) Action.Start else Action.Resume,
                )
            }
            if (interruptedBySystem && phase != PipelinePhase.Idle &&
                (phase != PipelinePhase.Paused || pausedForSpeech) && !failedForGood
            ) {
                // The system may never say when a call ends: without a tap
                // the person would be stuck on this screen for good. A tap
                // tries to take the microphone back right now; if the call is
                // actually still going, the system just refuses again and the
                // captions stay safely paused.
                return PhasePresentation(
                    title = tr("הכתוביות מושהות בגלל שיחה או אפליקציה אחרת", "Captions paused for a call or another app"),
                    detail = tr("הכתוביות ימשיכו לבד כשהמיקרופון יתפנה · הקישו כדי לנסות עכשיו", "They’ll continue on their own once the microphone is free · Tap to try now"),
                    systemImage = "phone.fill",
                    tint = PhaseTint.Attention,
                    action = Action.Resume,
                )
            }

            return when (phase) {
                PipelinePhase.Idle -> if (pausedForRecording) pausedForARecording(soundAlertsPaused) else PhasePresentation(
                    title = tr("הכתוביות כבויות", "Captions are off"),
                    detail = tr("הקישו כדי להתחיל", "Tap to start"),
                    systemImage = "play.circle.fill",
                    tint = PhaseTint.Inactive,
                    action = Action.Start,
                )

                PipelinePhase.RequestingMicrophonePermission -> PhasePresentation(
                    title = tr("מבקשים גישה למיקרופון", "Asking for microphone access"),
                    detail = tr("אשרו בחלון שנפתח", "Allow it in the window that opens"),
                    systemImage = "mic.badge.plus",
                    tint = PhaseTint.Working,
                    isBusy = true,
                )

                is PipelinePhase.PreparingEngine -> preparing(phase.progress, downloadSecondsRemaining)

                PipelinePhase.StartingAudio -> PhasePresentation(
                    title = tr("מפעילים את המיקרופון", "Starting the microphone"),
                    detail = null,
                    systemImage = "mic",
                    tint = PhaseTint.Working,
                    isBusy = true,
                )

                PipelinePhase.Listening -> listening(engine, coveringForCloud, coveredEngine, coverReason, network, modelGettingReady, modelJustReady, coverDetail, spokenLanguage, coveredByStarterModel)

                PipelinePhase.Paused ->
                    if (pausedForSpeech) {
                        // Not "paused": that reads as something to fix, and tapping
                        // it would open the microphone onto the phone's own voice.
                        PhasePresentation(
                            title = tr("הטלפון מדבר", "The phone is talking"),
                            detail = tr("הכתוביות ימשיכו לבד כשהטלפון יסיים לדבר · הקישו כדי לעצור אותו", "Captions will continue on their own when it finishes · Tap to stop it"),
                            systemImage = "speaker.wave.2.fill",
                            tint = PhaseTint.Attention,
                            action = Action.StopSpeaking,
                        )
                    } else if (pausedForRecording) {
                        pausedForARecording(soundAlertsPaused)
                    } else {
                        PhasePresentation(
                            title = tr("מושהה", "Paused"),
                            detail = tr("הקישו כדי להמשיך", "Tap to continue"),
                            systemImage = "pause.circle.fill",
                            tint = PhaseTint.Attention,
                            action = Action.Resume,
                        )
                    }

                is PipelinePhase.Failed -> failed(phase.reason, engine, scheduledRetry, offerBackup, builtInOffered, spokenLanguage)
            }
        }

        private fun listening(
            engine: TranscriptionEngineKind?,
            coveringForCloud: Boolean,
            coveredEngine: TranscriptionEngineKind?,
            coverReason: EngineUnavailability.Kind?,
            network: NetworkConditions?,
            modelGettingReady: Boolean,
            modelJustReady: Boolean,
            coverDetail: String?,
            spokenLanguage: UILanguage,
            coveredByStarterModel: Boolean,
        ): PhasePresentation {
            fun listening(detail: String, action: Action) = PhasePresentation(
                title = tr("מאזינה", "Listening"),
                detail = detail,
                systemImage = "waveform",
                tint = PhaseTint.Active,
                action = action,
            )
            return when {
                coveringForCloud && coveredEngine == TranscriptionEngineKind.HomeServer &&
                    coverReason == EngineUnavailability.Kind.HomeServerRejected ->
                    listening(HomeServer.rejectedCoverDetail(coverDetail), Action.Pause)

                coveringForCloud && coveredEngine == TranscriptionEngineKind.HomeServer &&
                    coverReason == EngineUnavailability.Kind.HomeServerUnreachable &&
                    HomeServer.addressCoverDetail(coverDetail) != null ->
                    listening(HomeServer.addressCoverDetail(coverDetail)!!, Action.Pause)

                coveringForCloud && coveredEngine == TranscriptionEngineKind.HomeServer &&
                    coverReason == EngineUnavailability.Kind.HomeServerUnreachable &&
                    HomeServer.languageCoverDetail(coverDetail, spokenLanguage) != null ->
                    listening(HomeServer.languageCoverDetail(coverDetail, spokenLanguage)!!, Action.Pause)

                coveringForCloud && coveredEngine == TranscriptionEngineKind.HomeServer &&
                    coverReason == EngineUnavailability.Kind.HomeServerUnreachable && coverDetail == HomeServer.CODE_NOT_OPENED ->
                    listening(HomeServer.codeNotOpenedTitle() + " · " + tr("הקישו כדי להשהות", "Tap to pause"), Action.Pause)

                coveringForCloud && coveredEngine == TranscriptionEngineKind.HomeServer ->
                    listening(
                        tr("אין חיבור למחשב בבית, ממשיכים בזיהוי שבטלפון · הקישו כדי להשהות", "Can’t reach the home computer, so the phone carries on by itself · Tap to pause"),
                        Action.Pause,
                    )

                // Cloud problems only a person can fix (no key, no credit) get
                // their own detail; a generic "unavailable" here would leave the
                // family with no clue what to actually go fix. While the phone
                // covers, the button still pauses, as on the iPhone: it opened
                // Settings in these four cases, which can last days until
                // someone fixes them, and nothing else on the caption screen
                // pauses. Settings is one tap away on its own button.
                coveringForCloud && coveredEngine == TranscriptionEngineKind.Cloud &&
                    coverReason == EngineUnavailability.Kind.CloudKeyNeeded &&
                    coverDetail == CloudSpeechError.KEY_REJECTED_DETAIL ->
                    listening(CloudKeyCheck.Rejected.message + " · " + tr("הקישו כדי להשהות", "Tap to pause"), Action.Pause)

                coveringForCloud && coveredEngine == TranscriptionEngineKind.Cloud &&
                    coverReason == EngineUnavailability.Kind.CloudKeyNeeded ->
                    listening(
                        tr("התמלול בענן לא מוגדר, ממשיכים בזיהוי שבטלפון · בקשו עזרה ממי שהגדיר את הטלפון", "Cloud transcription isn’t set up, so the phone carries on by itself · Ask whoever set up the phone for help"),
                        Action.Pause,
                    )

                coveringForCloud && coveredEngine == TranscriptionEngineKind.Cloud &&
                    coverReason == EngineUnavailability.Kind.CloudOutOfCredit ->
                    listening(
                        tr("נגמר הקרדיט לתמלול בענן, ממשיכים בזיהוי שבטלפון · בקשו עזרה ממי שהגדיר את הטלפון", "Cloud transcription’s budget ran out, so the phone carries on by itself · Ask whoever set up the phone for help"),
                        Action.Pause,
                    )

                coveringForCloud && coveredEngine == TranscriptionEngineKind.Cloud &&
                    coverReason == EngineUnavailability.Kind.CloudLanguageNotCovered ->
                    listening(
                        tr("השירות הזה לא מתמלל את השפה הזו, ממשיכים בזיהוי שבטלפון · בחרו שירות אחר בהגדרות", "This service can’t caption this language, so the phone carries on by itself · Choose another service in Settings"),
                        Action.Pause,
                    )

                // The phone's built-in recognition writes the captions until the
                // chosen model, still to download, is ready (see `BuiltInWhileWaiting`).
                coveringForCloud && coverReason == EngineUnavailability.Kind.WaitingForWiFi && coveredByStarterModel ->
                    listening(
                        if (modelGettingReady) {
                            tr("עם מודל התחלה קטן, בזמן שהמודל שבחרתם בהכנה · הקישו כדי להשהות", "With a small starter model while the model you chose gets ready · Tap to pause")
                        } else {
                            tr("עם מודל התחלה קטן, עד שהמודל שבחרתם יירד ב־Wi‑Fi · הקישו כדי להשהות", "With a small starter model until the model you chose downloads over Wi‑Fi · Tap to pause")
                        },
                        Action.Pause,
                    )

                coveringForCloud && coverReason == EngineUnavailability.Kind.WaitingForWiFi ->
                    listening(
                        if (modelGettingReady) {
                            tr("בזיהוי הדיבור המובנה בטלפון, בזמן שהמודל בהכנה · הקישו כדי להשהות", "With the phone’s built-in recognition while the model gets ready · Tap to pause")
                        } else {
                            tr("בזיהוי הדיבור המובנה בטלפון, עד שהמודל יירד ב־Wi‑Fi · הקישו כדי להשהות", "With the phone’s built-in recognition until the model downloads over Wi‑Fi · Tap to pause")
                        },
                        Action.Pause,
                    )

                coveringForCloud && engine == TranscriptionEngineKind.HomeServer && coveredEngine == TranscriptionEngineKind.Cloud ->
                    listening(
                        tr("אין חיבור לענן, ממשיכים עם המחשב בבית · הקישו כדי להשהות", "Can’t reach the cloud, so the home computer carries on · Tap to pause"),
                        Action.Pause,
                    )

                // Still captioning, so still active: the words keep coming, only
                // from the phone's own model while the cloud can't be used.
                coveringForCloud ->
                    listening(
                        tr("התמלול בענן לא זמין, ממשיכים בזיהוי שבטלפון · הקישו כדי להשהות", "Cloud captions aren’t available, so the phone carries on by itself · Tap to pause"),
                        Action.Pause,
                    )

                modelJustReady ->
                    listening(tr("המודל מוכן, הכתוביות ממשיכות איתו", "The model is ready, captions continue with it") + " · " + tr("הקישו כדי להשהות", "Tap to pause"), Action.Pause)

                MobileDataNote.shows(engine, coveringForCloud, network) ->
                    listening(tr("דרך חבילת הגלישה · הקישו כדי להשהות", "Over mobile data · Tap to pause"), Action.Pause)

                else -> listening(tr("הקישו כדי להשהות", "Tap to pause"), Action.Pause)
            }
        }

        private fun failed(
            failure: PipelineFailure,
            engine: TranscriptionEngineKind?,
            scheduledRetry: ScheduledRetry?,
            offerBackup: Boolean,
            builtInOffered: Boolean,
            spokenLanguage: UILanguage,
        ): PhasePresentation {
            var result = presentingFailure(failure, engine, spokenLanguage)
            if (scheduledRetry != null && !HomeServer.missingAddress(failure.engineUnavailability)) {
                // The pipeline is already on it. Say so, calmly, and keep the
                // tap as "try right now" rather than the only way out.
                result = PhasePresentation(
                    title = result.title,
                    detail = tr("מנסים שוב אוטומטית · הקישו כדי לנסות עכשיו", "Trying again on its own · Tap to try now"),
                    systemImage = "arrow.clockwise",
                    tint = PhaseTint.Attention,
                    isBusy = true,
                    action = Action.Retry,
                )
            }
            // The phone's built-in recognition can caption right away while
            // the model waits: the tap still opens the mobile data question,
            // which then offers it first.
            val waiting = failure.engineUnavailability?.takeIf { it.kind == EngineUnavailability.Kind.WaitingForWiFi }
            if (builtInOffered && waiting != null) {
                val size = waiting.downloadMegabytes?.let { if (it > 0) ByteSize.megabytes(it) else null }
                result = PhasePresentation(
                    title = result.title,
                    detail = listOfNotNull(
                        size,
                        tr("יורד לבד ב־Wi‑Fi בלי הגבלת נפח", "Downloads on its own on Wi‑Fi without a data limit"),
                        tr("הקישו לכתוביות כבר עכשיו", "Tap for captions right now"),
                    ).joinToString(" · "),
                    systemImage = result.systemImage,
                    tint = result.tint,
                    action = Action.CaptionsWhileWaiting,
                )
            }
            if (offerBackup && failure.engineUnavailability?.kind == EngineUnavailability.Kind.HomeServerUnreachable &&
                failure.engineUnavailability?.detail != HomeServer.WAITING_APPROVAL &&
                !HomeServer.refusedPlainAddress(failure.engineUnavailability) &&
                !HomeServer.missingAddress(failure.engineUnavailability)
            ) {
                // Without the phone's own model nothing can cover for the
                // computer, so the way out is a backup, not another retry.
                val backupDetail = if (scheduledRetry != null) {
                    tr("מנסים שוב אוטומטית · הקישו כדי להוסיף גיבוי בטלפון", "Trying again on its own · Tap to add a backup on the phone")
                } else if (HomeServer.answeredWrongly(failure.engineUnavailability) || HomeServer.languageNotCovered(failure.engineUnavailability) || HomeServer.codeNotOpened(failure.engineUnavailability)) {
                    tr("הקישו כדי להוסיף גיבוי בטלפון", "Tap to add a backup on the phone")
                } else {
                    HomeServer.unreachableBackupDetail()
                }
                result = PhasePresentation(
                    title = result.title,
                    // A code that keeps not opening is the phone's own trouble: the restart advice stays beside the backup.
                    detail = if (HomeServer.codeNotOpened(failure.engineUnavailability)) HomeServer.codeNotOpenedAdvice() + " · " + backupDetail else backupDetail,
                    systemImage = result.systemImage,
                    tint = PhaseTint.Attention,
                    isBusy = scheduledRetry != null,
                    action = Action.OpenBackupSettings,
                )
            }
            return result
        }

        private fun preparing(preparation: EnginePreparationProgress, secondsRemaining: Double?): PhasePresentation {
            val modelName = preparation.detail?.let { WhisperModelCatalog.option(it)?.displayName ?: it }
            return when (preparation.stage) {
                EnginePreparationProgress.Stage.CheckingSupport -> PhasePresentation(
                    title = tr("בודקים את מנוע התמלול", "Checking the transcription engine"),
                    detail = null,
                    systemImage = "gearshape.2",
                    tint = PhaseTint.Working,
                    isBusy = true,
                )

                EnginePreparationProgress.Stage.RequestingPermission -> PhasePresentation(
                    title = tr("מבקשים אישור לזיהוי דיבור", "Asking for speech recognition permission"),
                    detail = tr("אשרו בחלון שנפתח", "Allow it in the window that opens"),
                    systemImage = "waveform.badge.plus",
                    tint = PhaseTint.Working,
                    isBusy = true,
                )

                EnginePreparationProgress.Stage.DownloadingModel -> {
                    val percent = preparation.fraction?.let { roundHalfAwayFromZero(it * 100) }
                    val title = percent?.let { tr("מורידים את מודל הדיבור · %1%", "Downloading the language model · %1%", listOf("$it")) }
                        ?: tr("מורידים את מודל הדיבור", "Downloading the language model")
                    // The download only runs while the app is open; the screen
                    // is kept on meanwhile, but the person might still switch
                    // away.
                    val detail = listOfNotNull(
                        secondsRemaining?.let(::remainingText),
                        modelName,
                        tr("פעם אחת בלבד", "Just this once"),
                        tr("השאירו את האפליקציה פתוחה", "Leave the app open"),
                    ).joinToString(" · ")
                    PhasePresentation(
                        title = title,
                        detail = detail,
                        systemImage = "arrow.down.circle",
                        tint = PhaseTint.Working,
                        progress = preparation.fraction,
                        isBusy = true,
                    )
                }

                EnginePreparationProgress.Stage.CheckingModel -> PhasePresentation(
                    title = tr("בודקים את הקובץ…", "Checking the file…"),
                    detail = listOfNotNull(modelName, tr("השאירו את האפליקציה פתוחה", "Leave the app open")).joinToString(" · "),
                    systemImage = "gearshape.2",
                    tint = PhaseTint.Working,
                    isBusy = true,
                )

                EnginePreparationProgress.Stage.LoadingModel ->
                    if (preparation.isFirstTime) {
                        PhasePresentation(
                            title = tr("מתאימים את המודל לטלפון הזה", "Setting the model up for this phone"),
                            detail = tr("זה עשוי לקחת כמה דקות", "It can take a few minutes") + " · " + tr("השאירו את האפליקציה פתוחה", "Leave the app open"),
                            systemImage = "cpu",
                            tint = PhaseTint.Working,
                            isBusy = true,
                        )
                    } else if (preparation.isTakingLong) {
                        val detail = tr("זה עשוי לקחת כמה דקות", "It can take a few minutes") + " · " + tr("השאירו את האפליקציה פתוחה", "Leave the app open")
                        PhasePresentation(
                            title = tr("המודל עדיין נטען", "Still loading the model"),
                            detail = detail,
                            systemImage = "cpu",
                            tint = PhaseTint.Working,
                            isBusy = true,
                        )
                    } else {
                        PhasePresentation(
                            title = tr("טוענים את המודל", "Loading the model"),
                            detail = tr("רק רגע", "Just a moment"),
                            systemImage = "cpu",
                            tint = PhaseTint.Working,
                            isBusy = true,
                        )
                    }

                EnginePreparationProgress.Stage.WarmingUp -> PhasePresentation(
                    title = tr("כמעט מוכנים", "Almost ready"),
                    detail = null,
                    systemImage = "flame",
                    tint = PhaseTint.Working,
                    isBusy = true,
                )
            }
        }

        private fun presentingFailure(failure: PipelineFailure, engine: TranscriptionEngineKind?, spokenLanguage: UILanguage): PhasePresentation =
            when (failure.kind) {
                PipelineFailure.Kind.MicrophonePermissionDenied -> PhasePresentation(
                    title = tr("אין גישה למיקרופון", "No microphone access"),
                    detail = tr("הקישו כדי לפתוח את הגדרות המכשיר ולאשר גישה", "Tap to open device settings and allow it"),
                    systemImage = "mic.slash",
                    tint = PhaseTint.Problem,
                    action = Action.OpenSystemSettings,
                )

                PipelineFailure.Kind.AudioSessionFailed -> PhasePresentation(
                    title = CaptionProblemText.microphoneNotResponding(failure.inputName),
                    detail = tr("הקישו כדי לנסות שוב", "Tap to try again"),
                    systemImage = "exclamationmark.triangle",
                    tint = PhaseTint.Problem,
                    action = Action.Retry,
                )

                PipelineFailure.Kind.NoAudioInputs -> PhasePresentation(
                    title = tr("לא נמצא מיקרופון", "No microphone found"),
                    detail = tr("הקישו כדי לנסות שוב", "Tap to try again"),
                    systemImage = "mic.slash",
                    tint = PhaseTint.Problem,
                    action = Action.Retry,
                )

                PipelineFailure.Kind.TranscriptionStopped -> PhasePresentation(
                    title = CaptionProblemText.transcriptionStopped(),
                    detail = tr("הקישו כדי להמשיך", "Tap to continue"),
                    systemImage = "exclamationmark.triangle",
                    tint = PhaseTint.Attention,
                    action = Action.Retry,
                )

                PipelineFailure.Kind.EngineUnavailable -> engineFailure(failure.engineUnavailability, engine, spokenLanguage)
            }

        private fun engineFailure(engineFailure: EngineUnavailability?, engine: TranscriptionEngineKind?, spokenLanguage: UILanguage): PhasePresentation {
            return when (engineFailure?.kind) {
                EngineUnavailability.Kind.PermissionDenied -> PhasePresentation(
                    title = tr("אין אישור לזיהוי דיבור", "No speech recognition permission"),
                    detail = tr("הקישו כדי לפתוח את הגדרות המכשיר ולאשר גישה", "Tap to open device settings and allow it"),
                    systemImage = "waveform.slash",
                    tint = PhaseTint.Problem,
                    action = Action.OpenSystemSettings,
                )

                EngineUnavailability.Kind.LanguageNotSupportedOnDevice -> PhasePresentation(
                    title = CaptionProblemText.languageNotAvailable(engine, spokenLanguage),
                    detail = tr("הקישו כדי לעבור למנוע אחר בהגדרות", "Tap to switch engines in Settings"),
                    systemImage = "globe",
                    tint = PhaseTint.Problem,
                    action = Action.OpenEngineSettings,
                )

                EngineUnavailability.Kind.ModelDownloadFailed -> PhasePresentation(
                    title = CaptionProblemText.modelDownloadFailed(),
                    detail = tr("בדקו את החיבור לאינטרנט והקישו כדי לנסות שוב", "Check the internet connection and tap to try again"),
                    systemImage = "wifi.exclamationmark",
                    tint = PhaseTint.Problem,
                    action = Action.Retry,
                )

                EngineUnavailability.Kind.ModelNotOnDevice -> PhasePresentation(
                    title = CaptionProblemText.modelNotOnDevice(),
                    detail = tr("בקשו עזרה ממי שהגדיר את הטלפון", "Ask whoever set up the phone for help"),
                    systemImage = "arrow.down.circle",
                    tint = PhaseTint.Problem,
                    action = Action.OpenEngineSettings,
                )

                EngineUnavailability.Kind.WaitingForWiFi -> {
                    val size = engineFailure.downloadMegabytes?.let { if (it > 0) ByteSize.megabytes(it) else null }
                    PhasePresentation(
                        title = tr("ממתינים ל־Wi‑Fi כדי להוריד את מודל הדיבור", "Waiting for Wi‑Fi to download the language model"),
                        detail = listOfNotNull(size, tr("יורד לבד ב־Wi‑Fi בלי הגבלת נפח · הקישו כדי להוריד עכשיו", "Downloads on its own on Wi‑Fi without a data limit · Tap to download now")).joinToString(" · "),
                        systemImage = "wifi",
                        tint = PhaseTint.Attention,
                        action = Action.ConfirmCellularDownload,
                    )
                }

                EngineUnavailability.Kind.NotEnoughStorage -> {
                    val missing = engineFailure.missingMegabytes?.let {
                        if (it > 0) tr("צריך לפנות עוד %1", "Need to free up %1 more", listOf(sizeText(it))) else null
                    }
                    PhasePresentation(
                        title = tr("אין מספיק מקום פנוי בטלפון", "Not enough free space on the phone"),
                        detail = listOfNotNull(missing, tr("או הקישו כדי לבחור מודל קטן יותר", "Or tap to choose a smaller model")).joinToString(" · "),
                        systemImage = "externaldrive.badge.exclamationmark",
                        tint = PhaseTint.Problem,
                        action = Action.OpenEngineSettings,
                    )
                }

                EngineUnavailability.Kind.ModelLoadFailed -> PhasePresentation(
                    title = CaptionProblemText.modelLoadFailed(),
                    detail = tr("הקישו כדי לנסות שוב, או בחרו מודל קטן יותר בהגדרות", "Tap to try again, or choose a smaller model in Settings"),
                    systemImage = "cpu",
                    tint = PhaseTint.Problem,
                    action = Action.Retry,
                )

                EngineUnavailability.Kind.NotEnoughMemory -> PhasePresentation(
                    title = CaptionProblemText.notEnoughMemory(),
                    detail = tr("הקישו כדי לבחור מודל קל יותר", "Tap to choose a lighter model"),
                    systemImage = "cpu",
                    tint = PhaseTint.Problem,
                    action = Action.OpenEngineSettings,
                )

                EngineUnavailability.Kind.ModelDamaged -> PhasePresentation(
                    title = DamagedModelNotice.text(),
                    detail = tr("הקישו כדי להוריד אותו שוב", "Tap to download it again"),
                    systemImage = "arrow.down.circle",
                    tint = PhaseTint.Attention,
                    action = Action.Retry,
                )

                EngineUnavailability.Kind.CloudKeyNeeded -> PhasePresentation(
                    title = if (engineFailure.cloudKeyWasRejected) CloudKeyCheck.Rejected.message else tr("התמלול בענן לא מוגדר", "Cloud transcription isn’t set up"),
                    detail = tr("בקשו ממי שהגדיר את הטלפון לתקן את זה · הקישו כדי לפתוח את ההגדרות", "Ask whoever set up the phone to fix it · Tap for Settings"),
                    systemImage = "key",
                    tint = PhaseTint.Attention,
                    action = Action.OpenEngineSettings,
                )

                EngineUnavailability.Kind.CloudLanguageNotCovered -> PhasePresentation(
                    title = tr("השירות לא מתמלל את השפה הזו", "This service can’t caption this language"),
                    detail = tr("בחרו שירות אחר · הקישו כדי לפתוח את ההגדרות", "Choose another service · Tap for Settings"),
                    systemImage = "globe",
                    tint = PhaseTint.Attention,
                    action = Action.OpenEngineSettings,
                )

                EngineUnavailability.Kind.CloudOutOfCredit -> PhasePresentation(
                    title = tr("נגמר הקרדיט לתמלול בענן", "Cloud transcription’s budget ran out"),
                    detail = tr("בקשו ממי שהגדיר את הטלפון להוסיף קרדיט · הקישו כדי לפתוח את ההגדרות", "Ask whoever set up the phone to add budget · Tap for Settings"),
                    systemImage = "creditcard",
                    tint = PhaseTint.Attention,
                    action = Action.OpenEngineSettings,
                )

                EngineUnavailability.Kind.NoInternet -> if (engineFailure.cloudSecureLinkFailed) {
                    PhasePresentation(
                        title = tr("אי אפשר ליצור חיבור מאובטח", "Can’t make a secure connection"),
                        detail = tr("ייתכן שהרשת דורשת התחברות או חוסמת את השירות · הקישו כדי לנסות שוב", "The network may need a sign-in or be blocking the service · Tap to try again"),
                        systemImage = "lock.slash",
                        tint = PhaseTint.Attention,
                        action = Action.Retry,
                    )
                } else if (engineFailure.cloudTimedOut) {
                    PhasePresentation(
                        title = CaptionProblemText.temporarilyUnavailable(engine),
                        detail = tr("הקישו כדי לנסות שוב", "Tap to try again"),
                        systemImage = "clock",
                        tint = PhaseTint.Attention,
                        action = Action.Retry,
                    )
                } else PhasePresentation(
                    title = tr("אין חיבור לאינטרנט", "No internet connection"),
                    detail = tr("התמלול בענן צריך חיבור לאינטרנט · הקישו כדי לנסות שוב", "Cloud transcription needs the internet · Tap to try again"),
                    systemImage = "wifi.slash",
                    tint = PhaseTint.Attention,
                    action = Action.Retry,
                )

                // The phone itself refuses a plain ws:// address out on the
                // internet, before asking: the computer may well be on, and
                // only the address in Settings can change that.
                EngineUnavailability.Kind.HomeServerUnreachable -> if (engineFailure.detail == HomeServer.WAITING_APPROVAL) {
                    PhasePresentation(title = HomeServer.waitingText(), detail = null, systemImage = "desktopcomputer", tint = PhaseTint.Attention, action = Action.OpenEngineSettings)
                } else if (HomeServer.missingAddress(engineFailure)) {
                    PhasePresentation(
                        title = HomeServer.rejectionTitle(engineFailure.detail),
                        detail = tr("בקשו ממי שהגדיר את הטלפון לסרוק שוב את קוד ה־QR · הקישו כדי לפתוח את ההגדרות", "Ask whoever set up the phone to scan the QR code again · Tap for Settings"),
                        systemImage = "key",
                        tint = PhaseTint.Attention,
                        action = Action.OpenEngineSettings,
                    )
                } else if (HomeServer.languageNotCovered(engineFailure)) {
                    PhasePresentation(
                        title = HomeServer.languageNotCoveredTitle(spokenLanguage),
                        detail = tr("הקישו כדי לעבור למנוע אחר בהגדרות", "Tap to switch engines in Settings"),
                        systemImage = "globe",
                        tint = PhaseTint.Attention,
                        action = Action.OpenEngineSettings,
                    )
                } else if (HomeServer.codeNotOpened(engineFailure)) {
                    PhasePresentation(
                        title = HomeServer.codeNotOpenedTitle(),
                        detail = HomeServer.codeNotOpenedAdvice() + " · " + tr("הקישו כדי לנסות שוב", "Tap to try again"),
                        systemImage = "key",
                        tint = PhaseTint.Attention,
                        action = Action.Retry,
                    )
                } else if (HomeServer.answeredWrongly(engineFailure)) {
                    PhasePresentation(
                        title = HomeServer.answeredWronglyText(engineFailure?.detail),
                        detail = tr("הקישו כדי לנסות שוב", "Tap to try again"),
                        systemImage = "desktopcomputer.trianglebadge.exclamationmark",
                        tint = PhaseTint.Attention,
                        action = Action.Retry,
                    )
                } else if (HomeServer.refusedPlainAddress(engineFailure)) {
                    PhasePresentation(
                        title = tr("אין חיבור למחשב בבית", "Can’t reach the home computer"),
                        detail = tr("מחוץ לרשת הביתית צריך להשתמש בכתובת שמתחילה ב־wss:// · הקישו כדי לפתוח את ההגדרות", "Outside the home network, use the address that starts with wss:// · Tap for Settings"),
                        systemImage = "desktopcomputer.trianglebadge.exclamationmark",
                        tint = PhaseTint.Attention,
                        action = Action.OpenEngineSettings,
                    )
                } else {
                    PhasePresentation(
                        title = tr("אין חיבור למחשב בבית", "Can’t reach the home computer"),
                        detail = HomeServer.unreachableDetail(),
                        systemImage = "desktopcomputer.trianglebadge.exclamationmark",
                        tint = PhaseTint.Attention,
                        action = Action.Retry,
                    )
                }

                EngineUnavailability.Kind.HomeServerRejected -> PhasePresentation(
                    title = HomeServer.rejectionTitle(engineFailure.detail),
                    detail = tr("בקשו ממי שהגדיר את הטלפון לסרוק שוב את קוד ה־QR · הקישו כדי לפתוח את ההגדרות", "Ask whoever set up the phone to scan the QR code again · Tap for Settings"),
                    systemImage = "key",
                    tint = PhaseTint.Attention,
                    action = Action.OpenEngineSettings,
                )

                EngineUnavailability.Kind.TemporarilyUnavailable -> PhasePresentation(
                    title = CaptionProblemText.temporarilyUnavailable(engine),
                    detail = tr("הקישו כדי לנסות שוב", "Tap to try again"),
                    systemImage = "clock",
                    tint = PhaseTint.Attention,
                    action = Action.Retry,
                )

                EngineUnavailability.Kind.Other, null -> PhasePresentation(
                    title = CaptionProblemText.unavailable(engine),
                    detail = tr("הקישו כדי לנסות שוב", "Tap to try again"),
                    systemImage = "exclamationmark.triangle",
                    tint = PhaseTint.Problem,
                    action = Action.Retry,
                )
            }
        }

        /** How long a download has left, in words and never falsely precise. */
        fun remainingText(seconds: Double): String = when {
            seconds < 60 -> tr("עוד פחות מדקה", "Less than a minute left")
            seconds < 90 -> tr("עוד כדקה", "About a minute left")
            seconds < 59.5 * 60 -> {
                val minutes = roundHalfAwayFromZero(seconds / 60)
                if (minutes == 2) tr("עוד כשתי דקות", "About 2 minutes left") else aboutMinutesLeftText(minutes)
            }
            else -> tr("עוד יותר משעה", "More than an hour left")
        }

        /**
         * "450 MB", or "1.3 GB" once it's that big, in the same decimal units
         * as the model list and the Settings app, written in Ozen's language
         * ("1,3 Go" in French). Rounded up: this is how much room to free,
         * and freeing a little less wouldn't do.
         */
        fun sizeText(megabytes: Int): String = ByteSize.roundedUp(megabytes)

        private fun aboutMinutesLeftText(minutes: Int): String {
            val text = tr("עוד כ־%1 דקות", "About %1 minutes left", listOf("$minutes"))
            val endsInOne = minutes % 10 == 1 && minutes % 100 != 11
            return when {
                Localization.language == UILanguage.Russian && endsInOne -> text.replace(" минут", " минуты")
                Localization.language == UILanguage.Ukrainian && endsInOne -> text.replace(" хвилин", " хвилини")
                Localization.language == UILanguage.Arabic && minutes in 3..10 -> text.replace("دقيقة", "دقائق")
                else -> text
            }
        }

        private fun roundHalfAwayFromZero(value: Double): Int {
            val rounded = floor(abs(value) + 0.5).toInt()
            return if (value < 0) -rounded else rounded
        }

        private fun characterCount(text: String): Int {
            val boundaries = BreakIterator.getCharacterInstance()
            boundaries.setText(text)
            var count = 0
            while (boundaries.next() != BreakIterator.DONE) count++
            return count
        }
    }
}

/**
 * A page-sized view of [presentation]: a progress state with a title,
 * percentage and Cancel while the phone gets ready or downloads, and an
 * icon, explanation and a primary button for [actionLabel] when something
 * stopped. [onCancel] shows Cancel only while a download or load runs.
 */
@Composable
internal fun PhaseStateView(
    presentation: PhasePresentation,
    onAction: () -> Unit,
    modifier: Modifier = Modifier,
    actionLabel: String? = phaseActionLabel(presentation.action),
    onCancel: (() -> Unit)? = null,
) {
    if (presentation.isProgress) {
        val percent = presentation.progress?.let { (it * 100).toInt().coerceIn(0, 100) }
        val title = if (percent != null) presentation.title.substringBeforeLast(" · ") else presentation.title
        ProgressState(presentation.icon, title, modifier, percent = percent, detail = presentation.detail) {
            if (onCancel != null) TonalButton(tr("ביטול", "Cancel"), onCancel, Modifier.fillMaxWidth())
        }
    } else {
        EmptyState(presentation.icon, presentation.title, presentation.detail.orEmpty(), modifier) {
            if (actionLabel != null) PrimaryButton(actionLabel, onAction, Modifier.fillMaxWidth())
        }
    }
}

private fun phaseActionLabel(action: PhasePresentation.Action): String? = when (action) {
    PhasePresentation.Action.Retry -> tr("נסו שוב", "Try again")
    PhasePresentation.Action.OpenSystemSettings -> tr("פתיחת הגדרות הטלפון", "Open phone settings")
    PhasePresentation.Action.OpenEngineSettings, PhasePresentation.Action.OpenBackupSettings -> tr("הגדרות", "Settings")
    else -> null
}

/**
 * What the caption screen's status button says and shows: what a tap
 * does, never the state. "Listening" in green read as a label, and Pause
 * and Continue told apart by colour alone; null while a tap does nothing.
 */
internal fun statusAction(action: PhasePresentation.Action): Pair<String, ImageVector>? = when (action) {
    PhasePresentation.Action.Pause -> tr("השהיית כתוביות", "Pause captions") to Icons.Rounded.Pause
    PhasePresentation.Action.Resume -> tr("המשך כתוביות", "Continue captions") to Icons.Rounded.PlayArrow
    PhasePresentation.Action.Start -> tr("התחלת כתוביות", "Start captions") to Icons.Rounded.PlayArrow
    PhasePresentation.Action.StopSpeaking -> tr("עצירת הדיבור", "Stop speaking") to Icons.Rounded.Stop
    PhasePresentation.Action.ConfirmCellularDownload -> tr("להוריד עכשיו", "Download now") to Icons.Rounded.Download
    PhasePresentation.Action.CaptionsWhileWaiting -> tr("התחלת כתוביות", "Start captions") to Icons.Rounded.PlayArrow
    PhasePresentation.Action.Retry -> tr("נסו שוב", "Try again") to Icons.Rounded.Refresh
    PhasePresentation.Action.None -> null
    else -> phaseActionLabel(action)?.let { it to Icons.Rounded.Settings }
}
