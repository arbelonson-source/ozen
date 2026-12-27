import Testing
@testable import Ozen
import OzenKit

@Suite("Speech model transfer in Settings")
@MainActor
struct ModelTransferStatusTests {
    @Test("Checking a file replaces the completed download percentage")
    func checkingWins() {
        let completed = EnginePreparationProgress(stage: .downloadingModel, fraction: 1, detail: "small")
        let checking = EnginePreparationProgress(stage: .checkingModel, detail: "small")
        #expect(ModelTransferStatus(variant: "small", preparation: completed, backgroundChecking: true) == .checking)
        #expect(ModelTransferStatus(variant: "small", preparation: checking, backup: 1) == .checking)
    }

    @Test("Each row follows its own transfer, even when a different model is preparing")
    func separateTransfers() {
        let active = EnginePreparationProgress(stage: .downloadingModel, fraction: 0.42, detail: "small")
        #expect(ModelTransferStatus(variant: "small", preparation: active, background: 0.28) == .downloading(0.42))
        #expect(ModelTransferStatus(variant: "base", preparation: active, background: 0.28) == .downloading(0.28))
        #expect(ModelTransferStatus(variant: "base", preparation: active, backup: 0.52) == .downloading(0.52))
        #expect(ModelTransferStatus(variant: "base", preparation: active) == .idle)
    }

    @Test("An active transfer with no measurement does not claim zero percent")
    func unknownProgress() {
        let active = EnginePreparationProgress(stage: .downloadingModel, detail: "small")
        #expect(ModelTransferStatus(variant: "small", preparation: active) == .downloading(nil))
        #expect(ModelTransferStatus(variant: "small", preparation: active, background: 0.36) == .downloading(0.36))
        #expect(ModelTransferStatus(variant: "small", preparation: nil, background: .nan) == .downloading(nil))
        #expect(ModelTransferStatus(variant: "small", preparation: nil, backup: 0) == .downloading(0))
    }
}
