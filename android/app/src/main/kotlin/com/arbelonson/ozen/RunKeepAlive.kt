package com.arbelonson.ozen

import com.arbelonson.ozen.core.FileTranscription

internal class RunKeepAlive(private val start: () -> Unit, private val stop: () -> Unit) {
    private var holding = false

    fun follow(state: FileTranscription) {
        val working = state is FileTranscription.Working
        if (working == holding) return
        holding = working
        if (working) start() else stop()
    }
}
