package com.arbelonson.ozen.core

sealed class BackupModelStatus {
    data object NotNeeded : BackupModelStatus()

    data object Ready : BackupModelStatus()

    data object HeldAfterCrash : BackupModelStatus()

    data class Missing(val megabytes: Int) : BackupModelStatus()

    data class Downloading(val fraction: Double) : BackupModelStatus()

    data object WaitingForWiFi : BackupModelStatus()

    data object Offline : BackupModelStatus()

    data class NotEnoughRoom(val megabytes: Int) : BackupModelStatus()

    data object TooLittleMemory : BackupModelStatus()

    data object Failed : BackupModelStatus()
}

object BackupModel {
    fun appliesTo(engine: TranscriptionEngineKind): Boolean = engine == TranscriptionEngineKind.HomeServer || engine == TranscriptionEngineKind.Cloud

    fun status(
        engine: TranscriptionEngineKind,
        installed: Boolean,
        sizeMegabytes: Int,
        downloading: Double?,
        failed: Boolean,
        shortfallMegabytes: Int?,
        network: NetworkConditions?,
        allowCellular: Boolean,
        runsHere: Boolean,
        backupAllowed: Boolean = true,
    ): BackupModelStatus {
        if (!appliesTo(engine)) return BackupModelStatus.NotNeeded
        if (!runsHere) return BackupModelStatus.TooLittleMemory
        if (installed) return if (backupAllowed) BackupModelStatus.Ready else BackupModelStatus.HeldAfterCrash
        if (downloading != null) return BackupModelStatus.Downloading(downloading)
        if (shortfallMegabytes != null) return BackupModelStatus.NotEnoughRoom(shortfallMegabytes)
        return when (ModelDownloadGate.decide(network, allowCellular)) {
            ModelDownloadGate.Decision.Offline -> BackupModelStatus.Offline
            ModelDownloadGate.Decision.WaitForWiFi -> BackupModelStatus.WaitingForWiFi
            ModelDownloadGate.Decision.Proceed -> if (failed) BackupModelStatus.Failed else BackupModelStatus.Missing(sizeMegabytes)
        }
    }

    fun announces(status: BackupModelStatus, previous: BackupModelStatus): Boolean = when {
        status == BackupModelStatus.NotNeeded || status is BackupModelStatus.Missing || previous == BackupModelStatus.NotNeeded -> false
        status is BackupModelStatus.Downloading && previous is BackupModelStatus.Downloading -> false
        status is BackupModelStatus.NotEnoughRoom && previous is BackupModelStatus.NotEnoughRoom -> false
        else -> status != previous
    }

    fun shouldOffer(unreachable: EngineUnavailability.Kind?, status: BackupModelStatus, spoken: UILanguage = UILanguage.Hebrew, variant: String = ""): Boolean {
        if (unreachable != EngineUnavailability.Kind.HomeServerUnreachable || !PhoneModelLanguage.writes(variant, spoken)) return false
        return status is BackupModelStatus.Missing || status == BackupModelStatus.Failed || status == BackupModelStatus.WaitingForWiFi
    }

    fun shouldOfferAfterPairing(status: BackupModelStatus, spoken: UILanguage = UILanguage.Hebrew, variant: String = ""): Boolean =
        PhoneModelLanguage.writes(variant, spoken) && (status is BackupModelStatus.Missing || status == BackupModelStatus.Failed)

    fun sizeToOffer(status: BackupModelStatus, modelMegabytes: Int): Int? = when (status) {
        is BackupModelStatus.Missing -> status.megabytes
        BackupModelStatus.Failed -> modelMegabytes
        else -> null
    }

    fun canStart(status: BackupModelStatus): Boolean =
        status is BackupModelStatus.Missing || status == BackupModelStatus.Failed
}
