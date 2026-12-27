package com.arbelonson.ozen.core

object SoundAlertSpeech {
    fun isUrgent(event: SoundEvent): Boolean = event.importance == SoundEvent.Importance.Critical

    fun spoken(event: SoundEvent): String =
        if (isUrgent(event)) tr("שימו לב! %1", "Attention! %1", listOf(event.name)) else tr("התראה: %1", "Alert: %1", listOf(event.name))
}
