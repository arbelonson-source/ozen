package com.arbelonson.ozen.core

import kotlin.math.roundToInt

sealed class BatteryWarning {
    abstract val percent: Int

    data class Low(override val percent: Int) : BatteryWarning()

    data class Critical(override val percent: Int) : BatteryWarning()

    companion object {
        const val NOTIFICATION_IDENTIFIER = "battery"
    }

    val notificationContent: AlertNotificationContent
        get() = when (this) {
            is Low -> AlertNotificationContent(
                identifier = NOTIFICATION_IDENTIFIER,
                title = tr("הסוללה ב־%1%", "Battery at %1%", listOf("$percent")),
                body = tr(
                    "הכתוביות וההתראות ממשיכות, אבל כדאי לחבר את הטלפון למטען.",
                    "Captions and alerts keep running, but it’s worth plugging in.",
                ),
                threadIdentifier = "status",
                isUrgent = false,
            )
            is Critical -> AlertNotificationContent(
                identifier = NOTIFICATION_IDENTIFIER,
                title = tr("הסוללה ב־%1%", "Battery at %1%", listOf("$percent")),
                body = tr(
                    "הטלפון עלול להיכבות, ואיתו הכתוביות וההתראות. חברו אותו למטען.",
                    "The phone might turn off, and captions and alerts with it. Plug it in.",
                ),
                threadIdentifier = "status",
                isUrgent = true,
            )
        }
}

class BatteryAdvisor(
    var lowThreshold: Float = 0.20f,
    var criticalThreshold: Float = 0.10f,
    var rearmMargin: Float = 0.05f,
) {
    private var warnedLow = false
    private var warnedCritical = false
    var current: BatteryWarning? = null
        private set

    fun update(level: Float?, isPluggedIn: Boolean): BatteryWarning? {
        current = null
        if (level == null || level < 0) return null
        if (level > lowThreshold + rearmMargin) warnedLow = false
        if (level > criticalThreshold + rearmMargin) warnedCritical = false
        val critical = level <= criticalThreshold
        if (isPluggedIn || (!critical && level > lowThreshold)) return null

        val percent = (level * 100).roundToInt()
        current = if (critical) BatteryWarning.Critical(percent) else BatteryWarning.Low(percent)
        val alreadyWarned = if (critical) warnedCritical else warnedLow
        if (alreadyWarned) return null
        if (critical) warnedCritical = true
        warnedLow = true
        return current
    }

    companion object {
        /**
         * Whether battery readings count in [phase]: from asking for
         * captions until they are stopped or paused. A failure counts too:
         * captions retrying, or the microphone kept on for sounds alone, run
         * the battery down, and the moment between two attempts took the
         * warning down, never to come back once given.
         */
        fun watches(phase: PipelinePhase, soundsOnly: Boolean = false, microphoneAllowed: Boolean = true): Boolean = microphoneAllowed && when (phase) {
            PipelinePhase.Idle, PipelinePhase.Paused -> soundsOnly
            PipelinePhase.RequestingMicrophonePermission, is PipelinePhase.PreparingEngine, PipelinePhase.StartingAudio, PipelinePhase.Listening -> true
            is PipelinePhase.Failed -> phase.reason.kind != PipelineFailure.Kind.MicrophonePermissionDenied
        }
    }
}
