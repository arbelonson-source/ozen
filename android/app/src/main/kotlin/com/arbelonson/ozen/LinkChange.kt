package com.arbelonson.ozen

import com.arbelonson.ozen.core.CallLine
import com.arbelonson.ozen.core.CallText
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

internal class LinkChange(private val line: CallLine, private val scope: CoroutineScope) {
    enum class Step { None, Making, Unconfirmed, Ready }

    private val now = MutableStateFlow(Step.None)
    val step: StateFlow<Step> get() = now
    private var change: Job? = null

    fun make() {
        val old = line.link.value
        change?.cancel()
        now.value = Step.Making
        change = scope.launch {
            val new: suspend () -> Unit = { line.link.first { it != null && it != old } }
            line.makeNewLink()
            if (withTimeoutOrNull(ANSWER_MILLIS) { new() } == null) {
                now.value = Step.Unconfirmed
                new()
            }
            now.value = Step.Ready
        }
    }

    fun forget() {
        if (now.value != Step.Making) now.value = Step.None
    }

    companion object {
        const val ANSWER_MILLIS = 15_000L

        fun words(step: Step): String? = when (step) {
            Step.None -> null
            Step.Making -> CallText.makingNewLink
            Step.Unconfirmed -> CallTexts.newLinkUnconfirmed
            Step.Ready -> CallText.newLinkReady
        }
    }
}
