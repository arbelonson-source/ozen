package com.arbelonson.ozen

import com.arbelonson.ozen.core.AppSettings
import com.arbelonson.ozen.core.BackupModel
import com.arbelonson.ozen.core.ModelLoadCrash
import com.arbelonson.ozen.core.PhoneModel
import com.arbelonson.ozen.core.StarterModel
import com.arbelonson.ozen.core.TranscriptionEngineKind
import com.arbelonson.ozen.core.UILanguage
import com.arbelonson.ozen.whisper.ModelLoadMarker
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow

class LoadCrashLaunch(crashed: PhoneModel?, offer: PhoneModel? = null, private val marker: ModelLoadMarker? = null) {
    data class Card(val crashed: PhoneModel, val lighter: PhoneModel?) {
        fun forSelection(settings: AppSettings): Card? = takeIf {
            crashed.file == settings.phoneModel.file || crashed.file == StarterModel.settingsFor(settings)?.phoneModel?.file
        }
    }

    private val card = MutableStateFlow(crashed?.let { Card(it, offer) })

    val showing: StateFlow<Card?> get() = card

    fun mayStartCaptions(engine: TranscriptionEngineKind = TranscriptionEngineKind.WhisperKit): Boolean =
        card.value == null || BackupModel.appliesTo(engine)

    fun backupAllowed(file: String): Boolean = card.value?.crashed?.file != file

    fun dismiss() {
        val previous = card.value ?: return
        marker?.releaseBackup(previous.crashed.file)
        card.value = null
    }

    companion object {
        fun from(
            marker: ModelLoadMarker,
            current: PhoneModel,
            language: UILanguage,
            totalMemoryBytes: Long?,
            starter: PhoneModel? = null,
            engine: TranscriptionEngineKind = TranscriptionEngineKind.WhisperKit,
        ): LoadCrashLaunch {
            val marked = marker.take(keepingBackup = current.file.takeIf { BackupModel.appliesTo(engine) })
            return LoadCrashLaunch(
                ModelLoadCrash.crashed(marked, current, starter),
                ModelLoadCrash.offer(marked, current, language, totalMemoryBytes),
                marker,
            )
        }
    }
}
