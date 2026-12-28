package com.arbelonson.ozen.core

import java.util.UUID

enum class FileTranscriptionProblem {
    CouldNotRead, NoAudio, NoSpeech, NeedsWiFi, Offline, NotEnoughStorage, ModelFailed, ModelDownloadFailed, Unexpected;

    val message: String
        get() = when (this) {
            CouldNotRead -> tr("לא הצלחנו לפתוח את הקובץ. ייתכן שהוא פגום או שהסוג שלו לא נתמך.", "This file couldn’t be opened. It may be damaged, or its type isn’t supported.")
            NoAudio -> tr("בקובץ הזה אין קול להמרה לטקסט.", "This file has no sound to turn into text.")
            NoSpeech -> tr("לא נמצא דיבור בהקלטה הזו.", "No speech was found in this recording.")
            NeedsWiFi -> tr("הורדת המודל ממתינה ל־Wi‑Fi. אפשר להתחבר ל־Wi‑Fi, או לאשר בהגדרות להוריד גם בחבילת הגלישה.", "The model download is waiting for Wi‑Fi. Connect to Wi‑Fi, or allow downloads over cellular data in Settings.")
            Offline -> tr("אין חיבור לאינטרנט, ולכן אי אפשר להוריד את המודל.", "There is no internet connection, so the model can’t be downloaded.")
            NotEnoughStorage -> tr("אין מספיק מקום פנוי בטלפון להורדת המודל.", "There isn’t enough free space on the phone to download the model.")
            ModelFailed -> tr("המודל לא נטען. אפשר לנסות שוב או לבחור מודל אחר.", "The model didn’t load. Try again, or choose another model.")
            ModelDownloadFailed -> tr("הורדת המודל נכשלה. כדאי לבדוק את החיבור ולנסות שוב.", "The model download failed. Check the connection and try again.")
            Unexpected -> tr("משהו השתבש בהמרת ההקלטה לטקסט. אפשר לנסות שוב.", "Something went wrong while turning the recording into text. Try again.")
        }

    val canTryAgain: Boolean
        get() = this != CouldNotRead && this != NoAudio

    companion object {
        fun of(failure: EngineUnavailability): FileTranscriptionProblem = when (failure.kind) {
            EngineUnavailability.Kind.NotEnoughStorage -> NotEnoughStorage
            EngineUnavailability.Kind.WaitingForWiFi -> NeedsWiFi
            EngineUnavailability.Kind.ModelLoadFailed, EngineUnavailability.Kind.ModelDamaged, EngineUnavailability.Kind.NotEnoughMemory -> ModelFailed
            EngineUnavailability.Kind.ModelDownloadFailed, EngineUnavailability.Kind.ModelNotOnDevice -> ModelDownloadFailed
            else -> Unexpected
        }
    }
}

sealed interface FileTranscription {
    data object Idle : FileTranscription

    data class Ready(
        val name: String,
        val language: UILanguage,
        val model: PhoneModel?,
        val downloaded: List<PhoneModel>,
        val toDownload: PhoneModel,
        val durationSeconds: Double?,
        val captionsRunning: Boolean,
    ) : FileTranscription

    data class Working(
        val name: String,
        val language: UILanguage,
        val model: PhoneModel,
        val stage: Stage,
        val fraction: Float?,
        val timeLeftSeconds: Double?,
        val lines: List<TranscribedLine>,
    ) : FileTranscription {
        enum class Stage { Downloading, Loading, Transcribing }
    }

    data class Done(
        val name: String,
        val language: UILanguage,
        val model: PhoneModel,
        val lines: List<TranscribedLine>,
        val history: HistorySave,
        val endMissing: Boolean = false,
        val stoppedBy: FileTranscriptionProblem? = null,
    ) : FileTranscription {
        val recordId: UUID? get() = (history as? HistorySave.Saved)?.id

        val title: String
            get() = if (stoppedBy != null) {
                tr("רק חלק מההקלטה הומר לטקסט.", "Only part of the recording was turned into text.")
            } else {
                tr("ההקלטה הומרה לטקסט", "Recording turned into text")
            }

        val endingWarning: String?
            get() {
                val problem = stoppedBy ?: return if (endMissing) endMissingMessage else null
                return tr(
                    "ההמרה לטקסט נעצרה באמצע, ולכן הטקסט נקטע לפני הסוף.",
                    "Turning the recording into text stopped partway, so the text ends early.",
                ) + " " + problem.message
            }
    }

    data class Failed(val name: String, val problem: FileTranscriptionProblem, val textKept: Boolean = false) : FileTranscription

    /**
     * Finished text that History doesn't hold (saving off, or the save
     * failed) lives only on the screen showing it: one tap on Done or Back
     * threw it away after a long wait, so leaving asks first.
     */
    val leavingLosesText: Boolean get() = this is Done && history !is HistorySave.Saved
}

sealed interface HistorySave {
    data class Saved(val id: UUID) : HistorySave

    data object Off : HistorySave

    data object Failed : HistorySave

    val message: String
        get() = when (this) {
            is Saved -> tr("נשמר בהיסטוריה, ואפשר לחפש אותו שם.", "Saved to History, where you can search it.")
            Off -> tr(
                "שמירת שיחות כבויה, ולכן ההקלטה לא נשמרה בהיסטוריה. כדאי לשתף את הטקסט לפני שסוגרים את המסך.",
                "History saving is off, so this wasn’t saved to History. Share the text before you close this screen.",
            )
            Failed -> tr(
                "השמירה בהיסטוריה נכשלה. ייתכן שהטלפון מלא. כדאי לשתף את הטקסט לפני שסוגרים את המסך.",
                "Couldn’t save to History. The phone may be full. Share the text before you close this screen.",
            )
        }
}

val FileTranscription.Working.Stage.title: String
    get() = when (this) {
        FileTranscription.Working.Stage.Downloading -> tr("מורידים את המודל", "Downloading the model")
        FileTranscription.Working.Stage.Loading -> tr("מכינים את המודל", "Getting the model ready")
        FileTranscription.Working.Stage.Transcribing -> tr("ממירים את ההקלטה לטקסט", "Turning the recording into text")
    }

val endMissingMessage: String
    get() = tr("לא היה אפשר לקרוא את סוף ההקלטה, ולכן הטקסט נקטע לפני הסוף.", "The end of this recording couldn’t be read, so the text stops early.")

/**
 * What a screen reader hears when the screen moves from [previous] to this
 * state: a new stage, the result or the problem. The whole screen is replaced
 * each time, so without this a blind reader heard nothing start, finish or
 * fail. Progress within one stage stays quiet. Mirrors the iPhone.
 */
fun FileTranscription.announcement(previous: FileTranscription): String? = when {
    this is FileTranscription.Working && previous is FileTranscription.Working && stage == previous.stage -> null
    this is FileTranscription.Working -> stage.title
    this is FileTranscription.Done && previous is FileTranscription.Done && name == previous.name -> null
    this is FileTranscription.Done && stoppedBy != null -> listOfNotNull(title, endingWarning, history.message).joinToString(" ")
    this is FileTranscription.Done -> {
        val details = listOfNotNull(history.message, endingWarning).joinToString(" ")
        tr("ההקלטה הומרה לטקסט. %1", "Recording turned into text. %1", listOf(details))
    }
    this is FileTranscription.Failed && previous is FileTranscription.Failed && name == previous.name && problem == previous.problem -> null
    this is FileTranscription.Failed -> problem.message
    else -> null
}
