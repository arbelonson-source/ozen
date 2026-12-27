import Testing
@testable import OzenKit

@Suite("Model row tap")
struct ModelRowTapTests {
    @Test("a selected model whose download failed starts the captions again")
    func failedDownloadRetries() {
        #expect(ModelRowTap.onSelectedModel(failure: .modelDownloadFailed, captionsIdle: false, installed: false) == .retryCaptions)
        #expect(ModelRowTap.onSelectedModel(failure: .waitingForWiFi, captionsIdle: false, installed: false) == .retryCaptions)
    }

    @Test("a selected model that is missing downloads when captions are paused or failed another way")
    func missingModelDownloads() {
        #expect(ModelRowTap.onSelectedModel(failure: nil, captionsIdle: false, installed: false) == .downloadModel)
        #expect(ModelRowTap.onSelectedModel(failure: .modelLoadFailed, captionsIdle: false, installed: false) == .downloadModel)
    }

    @Test("stopped captions start, and an installed model asks for nothing more")
    func idleStartsInstalledDoesNothing() {
        #expect(ModelRowTap.onSelectedModel(failure: nil, captionsIdle: true, installed: false) == .startCaptions)
        #expect(ModelRowTap.onSelectedModel(failure: nil, captionsIdle: false, installed: true) == .nothing)
        #expect(ModelRowTap.onSelectedModel(failure: .modelLoadFailed, captionsIdle: false, installed: true) == .nothing)
    }
}
