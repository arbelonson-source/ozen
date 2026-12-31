package com.arbelonson.ozen

import com.arbelonson.ozen.core.PipelinePhase
import kotlin.test.Test
import kotlin.test.assertEquals

class ServiceKeepAliveTest {
    @Test
    fun theServiceEndsOnIdleOrPausedAsBeforeButStaysWhileOnlySoundsAreListenedFor() {
        assertEquals(true, ServiceKeepAlive.ends(PipelinePhase.Idle, pausedForSpeech = false, soundsOnly = false))
        assertEquals(true, ServiceKeepAlive.ends(PipelinePhase.Paused, pausedForSpeech = false, soundsOnly = false))
        assertEquals(false, ServiceKeepAlive.ends(PipelinePhase.Paused, pausedForSpeech = true, soundsOnly = false))
        assertEquals(false, ServiceKeepAlive.ends(PipelinePhase.Listening, pausedForSpeech = false, soundsOnly = false))
        assertEquals(false, ServiceKeepAlive.ends(PipelinePhase.Idle, pausedForSpeech = false, soundsOnly = true))
        assertEquals(false, ServiceKeepAlive.ends(PipelinePhase.Paused, pausedForSpeech = false, soundsOnly = true))
    }

    @Test
    fun staysUpWhilePausedForARecordingButNotOnceItIsOver() {
        assertEquals(false, ServiceKeepAlive.ends(PipelinePhase.Paused, pausedForSpeech = false, soundsOnly = false, pausedForRecording = true))
        assertEquals(true, ServiceKeepAlive.ends(PipelinePhase.Paused, pausedForSpeech = false, soundsOnly = false, pausedForRecording = false))
        assertEquals(true, ServiceKeepAlive.ends(PipelinePhase.Idle, pausedForSpeech = false, soundsOnly = false, pausedForRecording = true))
    }

    @Test
    fun staysUpWhileAStartThatWasStoppedForARecordingWaitsToStartAgain() {
        assertEquals(false, ServiceKeepAlive.ends(PipelinePhase.Idle, pausedForSpeech = false, soundsOnly = false, pausedForRecording = true, startsAgainAfterRecording = true))
        assertEquals(true, ServiceKeepAlive.ends(PipelinePhase.Idle, pausedForSpeech = false, soundsOnly = false, pausedForRecording = false, startsAgainAfterRecording = false))
    }

    @Test
    fun staysUpThroughACallWhateverCaptionsDo() {
        for (phase in listOf(PipelinePhase.Idle, PipelinePhase.Paused)) {
            assertEquals(false, ServiceKeepAlive.ends(phase, pausedForSpeech = false, soundsOnly = false, inCall = true))
            assertEquals(true, ServiceKeepAlive.ends(phase, pausedForSpeech = false, soundsOnly = false, inCall = false))
        }
    }
}
