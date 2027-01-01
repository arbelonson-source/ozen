package com.arbelonson.ozen.core

object SoundAlertSpeech {
    fun spoken(alert: SoundAlert): String = if (alert.uncertainBang) {
        tr("שימו לב! %1", "Attention! %1", listOf(alert.spokenName))
    } else spoken(alert.event)

    fun isUrgent(event: SoundEvent): Boolean = event.importance == SoundEvent.Importance.Critical

    fun spoken(event: SoundEvent): String =
        if (isUrgent(event)) tr("שימו לב! %1", "Attention! %1", listOf(event.name)) else tr("התראה: %1", "Alert: %1", listOf(event.name))
}
