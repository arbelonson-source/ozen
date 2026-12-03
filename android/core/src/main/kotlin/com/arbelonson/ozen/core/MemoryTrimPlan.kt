package com.arbelonson.ozen.core

enum class MemorySeverity { Low, Critical, OutOfSight }

enum class MemoryTrimAction { ReleaseVoiceModel, ReleaseWaitingModel, DropEngines }

object MemoryTrimPlan {
    fun actions(severity: MemorySeverity, captionsRunning: Boolean): Set<MemoryTrimAction> {
        if (!captionsRunning) {
            return setOf(MemoryTrimAction.DropEngines, MemoryTrimAction.ReleaseVoiceModel, MemoryTrimAction.ReleaseWaitingModel)
        }
        return when (severity) {
            MemorySeverity.Low -> emptySet()
            MemorySeverity.Critical, MemorySeverity.OutOfSight ->
                setOf(MemoryTrimAction.ReleaseWaitingModel)
        }
    }
}
