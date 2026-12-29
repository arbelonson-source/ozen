package com.arbelonson.ozen.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class BackupModelTest {
    private fun status(
        engine: TranscriptionEngineKind = TranscriptionEngineKind.HomeServer,
        installed: Boolean = false,
        downloading: Double? = null,
        failed: Boolean = false,
        shortfall: Int? = null,
        network: NetworkConditions? = NetworkConditions.wifi,
        allowCellular: Boolean = false,
        runsHere: Boolean = true,
        backupAllowed: Boolean = true,
    ) = BackupModel.status(
        engine = engine, installed = installed, sizeMegabytes = 626, downloading = downloading, failed = failed,
        shortfallMegabytes = shortfall, network = network, allowCellular = allowCellular, runsHere = runsHere,
        backupAllowed = backupAllowed,
    )

    @Test
    fun `a backup the phone has too little memory to run is neither offered nor downloaded, and not ready even once on the phone`() {
        val tooBig = status(runsHere = false)
        assertEquals(BackupModelStatus.TooLittleMemory, tooBig)
        assertEquals(BackupModelStatus.TooLittleMemory, status(runsHere = false, installed = true))
        assertEquals(BackupModelStatus.TooLittleMemory, status(runsHere = false, failed = true))
        assertEquals(BackupModelStatus.TooLittleMemory, status(runsHere = false, network = NetworkConditions.offline))
        assertFalse(BackupModel.canStart(tooBig))
        assertFalse(BackupModel.shouldOffer(EngineUnavailability.Kind.HomeServerUnreachable, tooBig))
        assertEquals(BackupModelStatus.NotNeeded, status(runsHere = false, engine = TranscriptionEngineKind.WhisperKit))
    }

    @Test
    fun `only a computer or cloud engine needs a backup - one already on the phone is ready`() {
        assertEquals(BackupModelStatus.NotNeeded, status(engine = TranscriptionEngineKind.WhisperKit))
        assertEquals(BackupModelStatus.NotNeeded, status(engine = TranscriptionEngineKind.AppleSpeech))
        assertEquals(BackupModelStatus.Missing(626), status(engine = TranscriptionEngineKind.Cloud))
        assertEquals(BackupModelStatus.Ready, status(installed = true))
        assertEquals(BackupModelStatus.Ready, status(installed = true, network = NetworkConditions.offline))
    }

    @Test
    fun `an installed backup that crashed is neither ready nor offered as a new download`() {
        val held = status(installed = true, network = NetworkConditions.offline, backupAllowed = false)
        assertEquals(BackupModelStatus.HeldAfterCrash, held)
        assertFalse(BackupModel.canStart(held))
        assertFalse(BackupModel.shouldOfferAfterPairing(held))
        assertTrue(BackupModel.announces(held, BackupModelStatus.Ready))
        assertEquals(BackupModelStatus.Ready, status(installed = true, backupAllowed = true))
    }

    @Test
    fun `a download in progress shows its progress, before any network or room problem`() {
        assertEquals(BackupModelStatus.Downloading(0.4), status(downloading = 0.4, network = NetworkConditions.cellular))
        assertEquals(BackupModelStatus.Downloading(0.4), status(downloading = 0.4, shortfall = 100))
    }

    @Test
    fun `a missing backup waits for Wi-Fi like any model download, says when the phone is full, and can be retried after a failure`() {
        assertEquals(BackupModelStatus.WaitingForWiFi, status(network = NetworkConditions.cellular))
        assertEquals(BackupModelStatus.Missing(626), status(network = NetworkConditions.cellular, allowCellular = true))
        assertEquals(BackupModelStatus.Offline, status(network = NetworkConditions.offline))
        assertEquals(BackupModelStatus.NotEnoughRoom(300), status(shortfall = 300))
        assertEquals(BackupModelStatus.Failed, status(failed = true))
        assertTrue(BackupModel.canStart(status()))
        assertTrue(BackupModel.canStart(status(failed = true)))
        assertFalse(BackupModel.canStart(status(network = NetworkConditions.cellular)))
        assertFalse(BackupModel.canStart(status(downloading = 0.1)))
        assertFalse(BackupModel.canStart(status(installed = true)))
    }

    @Test
    fun `pairing offers the backup only where a download could start right now with the person's yes`() {
        assertTrue(BackupModel.shouldOfferAfterPairing(BackupModelStatus.Missing(626)))
        assertTrue(BackupModel.shouldOfferAfterPairing(BackupModelStatus.Failed))
        assertFalse(BackupModel.shouldOfferAfterPairing(BackupModelStatus.WaitingForWiFi))
        assertFalse(BackupModel.shouldOfferAfterPairing(BackupModelStatus.Offline))
        assertFalse(BackupModel.shouldOfferAfterPairing(BackupModelStatus.NotEnoughRoom(300)))
        assertFalse(BackupModel.shouldOfferAfterPairing(BackupModelStatus.Downloading(0.2)))
        assertFalse(BackupModel.shouldOfferAfterPairing(BackupModelStatus.Ready))
        assertFalse(BackupModel.shouldOfferAfterPairing(BackupModelStatus.TooLittleMemory))
        assertFalse(BackupModel.shouldOfferAfterPairing(BackupModelStatus.NotNeeded))
    }

    @Test
    fun `the offer names the model's size for a retry after a failed download too, never zero`() {
        assertEquals(626, BackupModel.sizeToOffer(BackupModelStatus.Missing(626), 700))
        assertEquals(626, BackupModel.sizeToOffer(BackupModelStatus.Failed, 626))
        assertEquals(null, BackupModel.sizeToOffer(BackupModelStatus.Ready, 626))
        assertEquals(null, BackupModel.sizeToOffer(BackupModelStatus.WaitingForWiFi, 626))
    }

    @Test
    fun `a computer that can't be reached offers the backup only while one could still be fetched`() {
        val unreachable = EngineUnavailability.Kind.HomeServerUnreachable
        assertTrue(BackupModel.shouldOffer(unreachable, BackupModelStatus.Missing(626)))
        assertTrue(BackupModel.shouldOffer(unreachable, BackupModelStatus.Failed))
        assertTrue(BackupModel.shouldOffer(unreachable, BackupModelStatus.WaitingForWiFi))
        assertFalse(BackupModel.shouldOffer(unreachable, BackupModelStatus.Ready))
        assertFalse(BackupModel.shouldOffer(unreachable, BackupModelStatus.Downloading(0.2)))
        assertFalse(BackupModel.shouldOffer(unreachable, BackupModelStatus.Offline))
        assertFalse(BackupModel.shouldOffer(EngineUnavailability.Kind.HomeServerRejected, BackupModelStatus.Missing(626)))
        assertFalse(BackupModel.shouldOffer(null, BackupModelStatus.Missing(626)))
    }

    @Test
    fun `a change of the backup status is said aloud as on the iPhone, but not progress or the first look`() {
        val missing = BackupModelStatus.Missing(626)
        assertTrue(BackupModel.announces(BackupModelStatus.Downloading(0.1), missing))
        assertFalse(BackupModel.announces(BackupModelStatus.Downloading(0.5), BackupModelStatus.Downloading(0.1)))
        assertTrue(BackupModel.announces(BackupModelStatus.Ready, BackupModelStatus.Downloading(0.9)))
        assertTrue(BackupModel.announces(BackupModelStatus.Failed, BackupModelStatus.Downloading(0.9)))
        assertTrue(BackupModel.announces(BackupModelStatus.WaitingForWiFi, missing))
        assertTrue(BackupModel.announces(BackupModelStatus.NotEnoughRoom(100), missing))
        assertFalse(BackupModel.announces(BackupModelStatus.NotEnoughRoom(200), BackupModelStatus.NotEnoughRoom(100)))
        assertFalse(BackupModel.announces(BackupModelStatus.Ready, BackupModelStatus.Ready))
        assertFalse(BackupModel.announces(missing, BackupModelStatus.Failed))
        assertFalse(BackupModel.announces(BackupModelStatus.NotNeeded, BackupModelStatus.Ready))
        assertFalse(BackupModel.announces(BackupModelStatus.Ready, BackupModelStatus.NotNeeded))
    }
}
