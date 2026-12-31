package com.arbelonson.ozen.core

class CaptionsHandover {
    var pausedHere = false
        private set

    private var startedAgain = false

    fun begin(phase: PipelinePhase, waitingForRetry: Boolean = false): Boolean {
        if (pausedHere) return false
        val loading = phase.isTransitioning || (phase is PipelinePhase.Failed && waitingForRetry)
        if (!phase.isListening && !loading) return false
        pausedHere = true
        startedAgain = loading
        return true
    }

    fun holdStart(phase: PipelinePhase): Boolean {
        if (phase != PipelinePhase.Idle && phase != PipelinePhase.Paused) return false
        pausedHere = true
        startedAgain = phase == PipelinePhase.Idle
        return true
    }

    fun end(phase: PipelinePhase): Boolean {
        if (!pausedHere) return false
        pausedHere = false
        return phase == if (startedAgain) PipelinePhase.Idle else PipelinePhase.Paused
    }

    fun cancel(): Boolean {
        val was = pausedHere
        pausedHere = false
        return was
    }
}
