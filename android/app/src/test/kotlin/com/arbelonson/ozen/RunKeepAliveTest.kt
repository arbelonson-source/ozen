package com.arbelonson.ozen

import com.arbelonson.ozen.core.FileTranscription
import com.arbelonson.ozen.core.FileTranscriptionProblem
import com.arbelonson.ozen.core.PhoneModelCatalog
import com.arbelonson.ozen.core.UILanguage
import kotlin.test.Test
import kotlin.test.assertEquals

class RunKeepAliveTest {
    private val log = mutableListOf<String>()
    private val keepAlive = RunKeepAlive(start = { log += "start" }, stop = { log += "stop" })

    private fun working() = FileTranscription.Working("a.mp3", UILanguage.English, PhoneModelCatalog.all.first(), FileTranscription.Working.Stage.Loading, null, null, emptyList())

    @Test
    fun theServiceStartsWhenARunBeginsAndOnlyOnce() {
        keepAlive.follow(working())
        keepAlive.follow(working())
        assertEquals(listOf("start"), log)
    }

    @Test
    fun theServiceStopsWhenTheRunEndsAnyWay() {
        keepAlive.follow(working())
        keepAlive.follow(FileTranscription.Failed("a.mp3", FileTranscriptionProblem.Unexpected, false))
        assertEquals(listOf("start", "stop"), log)
        keepAlive.follow(working())
        keepAlive.follow(FileTranscription.Idle)
        assertEquals(listOf("start", "stop", "start", "stop"), log)
    }

    @Test
    fun nothingIsStartedOrStoppedWhileNoRunIsGoing() {
        keepAlive.follow(FileTranscription.Idle)
        assertEquals(emptyList(), log)
    }
}
