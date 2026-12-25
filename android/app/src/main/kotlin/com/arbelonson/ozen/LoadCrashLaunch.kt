package com.arbelonson.ozen

import com.arbelonson.ozen.core.ModelLoadCrash
import com.arbelonson.ozen.core.PhoneModel
import com.arbelonson.ozen.core.UILanguage
import com.arbelonson.ozen.whisper.ModelLoadMarker
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow

class LoadCrashLaunch(crashed: PhoneModel?, offer: PhoneModel? = null) {
    data class Card(val crashed: PhoneModel, val lighter: PhoneModel?)

    private val card = MutableStateFlow(crashed?.let { Card(it, offer) })

    val showing: StateFlow<Card?> get() = card

    fun mayStartCaptions(): Boolean = card.value == null

    fun dismiss() {
        card.value = null
    }

    companion object {
        fun from(marker: ModelLoadMarker, current: PhoneModel, language: UILanguage, totalMemoryBytes: Long?, starter: PhoneModel? = null): LoadCrashLaunch {
            val marked = marker.take()
            return LoadCrashLaunch(ModelLoadCrash.crashed(marked, current, starter), ModelLoadCrash.offer(marked, current, language, totalMemoryBytes))
        }
    }
}
