import Testing
@testable import OzenKit

struct BackupModelTests {
    private func status(
        engine: TranscriptionEngineKind = .homeServer,
        installed: Bool = false,
        downloading: Double? = nil,
        failed: Bool = false,
        shortfall: Int? = nil,
        network: NetworkConditions? = .wifi,
        allowCellular: Bool = false
    ) -> BackupModelStatus {
        BackupModel.status(
            engine: engine, installed: installed, sizeMegabytes: 626, downloading: downloading, failed: failed,
            shortfallMegabytes: shortfall, network: network, allowCellular: allowCellular
        )
    }

    @Test("only a computer or cloud engine needs a backup; one already on the phone is ready")
    func needAndReady() {
        #expect(status(engine: .whisperKit) == .notNeeded)
        #expect(status(engine: .appleSpeech) == .notNeeded)
        #expect(status(engine: .cloud) == .missing(megabytes: 626))
        #expect(status(installed: true) == .ready)
        #expect(status(installed: true, network: .offline) == .ready)
    }

    @Test("a download in progress shows its progress, before any network or room problem")
    func downloading() {
        #expect(status(downloading: 0.4, network: .cellular) == .downloading(fraction: 0.4))
        #expect(status(downloading: 0.4, shortfall: 100) == .downloading(fraction: 0.4))
    }

    @Test("a missing backup waits for Wi-Fi like any model download, says when the phone is full, and can be retried after a failure")
    func blockers() {
        #expect(status(network: .cellular) == .waitingForWiFi)
        #expect(status(network: .cellular, allowCellular: true) == .missing(megabytes: 626))
        #expect(status(network: .offline) == .offline)
        #expect(status(shortfall: 300) == .notEnoughRoom(megabytes: 300))
        #expect(status(failed: true) == .failed)
        #expect(BackupModel.canStart(status()))
        #expect(BackupModel.canStart(status(failed: true)))
        #expect(!BackupModel.canStart(status(network: .cellular)))
        #expect(!BackupModel.canStart(status(downloading: 0.1)))
        #expect(!BackupModel.canStart(status(installed: true)))
        #expect(BackupModel.canStart(status(network: .cellular), overCellular: true))
        #expect(!BackupModel.canStart(status(network: .offline), overCellular: true))
        #expect(!BackupModel.canStart(status(downloading: 0.1), overCellular: true))
    }

    @Test("a computer that can't be reached offers the backup only while one could still be fetched")
    func offer() {
        #expect(BackupModel.shouldOffer(after: .homeServerUnreachable, status: .missing(megabytes: 626)))
        #expect(BackupModel.shouldOffer(after: .homeServerUnreachable, status: .failed))
        #expect(BackupModel.shouldOffer(after: .homeServerUnreachable, status: .waitingForWiFi))
        #expect(!BackupModel.shouldOffer(after: .homeServerUnreachable, status: .ready))
        #expect(!BackupModel.shouldOffer(after: .homeServerUnreachable, status: .downloading(fraction: 0.2)))
        #expect(!BackupModel.shouldOffer(after: .homeServerUnreachable, status: .offline))
        #expect(!BackupModel.shouldOffer(after: .homeServerRejected, status: .missing(megabytes: 626)))
        #expect(!BackupModel.shouldOffer(after: nil, status: .missing(megabytes: 626)))
    }

    @Test("pairing offers the backup once, only where a download could start right now with the person's yes")
    func offerAfterPairing() {
        #expect(BackupModel.shouldOfferAfterPairing(status: .missing(megabytes: 626)))
        #expect(BackupModel.shouldOfferAfterPairing(status: .failed))
        #expect(!BackupModel.shouldOfferAfterPairing(status: .waitingForWiFi))
        #expect(!BackupModel.shouldOfferAfterPairing(status: .offline))
        #expect(!BackupModel.shouldOfferAfterPairing(status: .notEnoughRoom(megabytes: 300)))
        #expect(!BackupModel.shouldOfferAfterPairing(status: .downloading(fraction: 0.2)))
        #expect(!BackupModel.shouldOfferAfterPairing(status: .ready))
        #expect(!BackupModel.shouldOfferAfterPairing(status: .notNeeded))
    }

    @Test("the offer names the model's size for a retry after a failed download too, never zero")
    func offerSize() {
        #expect(BackupModel.sizeToOffer(status: .missing(megabytes: 626), modelMegabytes: 700) == 626)
        #expect(BackupModel.sizeToOffer(status: .failed, modelMegabytes: 626) == 626)
        #expect(BackupModel.sizeToOffer(status: .ready, modelMegabytes: 626) == nil)
        #expect(BackupModel.sizeToOffer(status: .waitingForWiFi, modelMegabytes: 626) == nil)
    }

    @Test("VoiceOver hears the backup start, finish or stop, once each, not every percent")
    func announcedChanges() {
        #expect(BackupModel.announces(.downloading(fraction: 0), after: .missing(megabytes: 626)))
        #expect(BackupModel.announces(.downloading(fraction: 0), after: .failed))
        #expect(!BackupModel.announces(.downloading(fraction: 0.4), after: .downloading(fraction: 0.3)))
        #expect(BackupModel.announces(.ready, after: .downloading(fraction: 0.99)))
        #expect(BackupModel.announces(.failed, after: .downloading(fraction: 0.5)))
        #expect(BackupModel.announces(.waitingForWiFi, after: .downloading(fraction: 0.5)))
        #expect(BackupModel.announces(.offline, after: .missing(megabytes: 626)))
        #expect(BackupModel.announces(.notEnoughRoom(megabytes: 120), after: .downloading(fraction: 0.1)))
    }

    @Test("nothing is said when nothing new happened or there is nothing to report")
    func quietChanges() {
        #expect(!BackupModel.announces(.notEnoughRoom(megabytes: 80), after: .notEnoughRoom(megabytes: 120)))
        #expect(!BackupModel.announces(.ready, after: .ready))
        #expect(!BackupModel.announces(.missing(megabytes: 626), after: .failed))
        #expect(!BackupModel.announces(.missing(megabytes: 626), after: .offline))
        #expect(!BackupModel.announces(.notNeeded, after: .ready))
    }

    @Test("the row turning up after picking the home computer is read in place, not called out over the picker")
    func quietWhenTheRowAppears() {
        #expect(!BackupModel.announces(.ready, after: .notNeeded))
        #expect(!BackupModel.announces(.offline, after: .notNeeded))
        #expect(!BackupModel.announces(.notEnoughRoom(megabytes: 120), after: .notNeeded))
    }

    @Test("a phone under 3.5 GB is offered the best model it can load")
    func offerFitsMemory() {
        let small: Int64 = 3_200_000_000
        let big: Int64 = 6_000_000_000
        let missing = BackupModelStatus.missing(megabytes: 819)
        #expect(BackupModel.variantToOffer(wanted: "large-v3", language: .english, memoryBytes: small)?.variant == "base")
        #expect(BackupModel.variantToOffer(wanted: "large-v3", language: .english, memoryBytes: big)?.variant == "large-v3")
        #expect(BackupModel.variantToOffer(wanted: "tiny", language: .english, memoryBytes: small)?.variant == "tiny")
        #expect(BackupModel.variantToOffer(wanted: "large-v3", language: .english, memoryBytes: nil)?.variant == "large-v3")
        #expect(BackupModel.shouldOfferAfterPairing(status: missing, wantedVariant: "large-v3", language: .english, memoryBytes: small))
        #expect(BackupModel.shouldOfferAfterPairing(status: missing, wantedVariant: "large-v3", language: .english, memoryBytes: big))
        #expect(!BackupModel.shouldOfferAfterPairing(status: .ready, wantedVariant: "large-v3", language: .english, memoryBytes: big))
        #expect(BackupModel.shouldOfferAfterPairing(status: .failed, wantedVariant: "large-v3", language: .english, memoryBytes: small))
    }

    @Test("the size to offer follows the status")
    func sizeToOfferByStatus() {
        #expect(BackupModel.sizeToOffer(status: .missing(megabytes: 626), modelMegabytes: 300) == 626)
        #expect(BackupModel.sizeToOffer(status: .failed, modelMegabytes: 300) == 300)
        #expect(BackupModel.sizeToOffer(status: .notNeeded, modelMegabytes: 300) == nil)
        #expect(BackupModel.sizeToOffer(status: .ready, modelMegabytes: 300) == nil)
        #expect(BackupModel.sizeToOffer(status: .downloading(fraction: 0.2), modelMegabytes: 300) == nil)
        #expect(BackupModel.sizeToOffer(status: .waitingForWiFi, modelMegabytes: 300) == nil)
        #expect(BackupModel.sizeToOffer(status: .offline, modelMegabytes: 300) == nil)
        #expect(BackupModel.sizeToOffer(status: .notEnoughRoom(megabytes: 90), modelMegabytes: 300) == nil)
    }

    @Test("the model the backup downloads is the model the captions fall back to")
    func downloadedIsSelected() {
        for memory: Int64? in [nil, 3_200_000_000, 6_000_000_000] {
            for option in WhisperModelCatalog.options {
                let selected = BackupModel.selectionForBackup(selected: option.variant, language: .english, memoryBytes: memory)
                let offered = BackupModel.variantToOffer(wanted: option.variant, language: .english, memoryBytes: memory)?.variant
                #expect(selected == offered, "\(option.variant) \(String(describing: memory))")
                if let selected, let chosen = WhisperModelCatalog.option(for: selected) {
                    #expect(DeviceModelAdvisor.fitsMemory(chosen, memoryBytes: memory))
                    let again = BackupModel.variantToOffer(wanted: selected, language: .english, memoryBytes: memory)?.variant
                    #expect(again == selected)
                }
                if DeviceModelAdvisor.fitsMemory(option, memoryBytes: memory) {
                    #expect(selected == option.variant)
                }
            }
        }
    }
}
