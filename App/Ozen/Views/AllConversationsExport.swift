import CoreTransferable
import Foundation
import UniformTypeIdentifiers
import OzenKit

struct AllConversationsExport: Transferable, Sendable {
    let store: TranscriptHistoryStore
    let marksUncertain: Bool
    var currentLanguageCode = "he"
    var onSkipped: @MainActor @Sendable (Int) -> Void = { _ in }

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .plainText) { export in
            SentTransferredFile(try export.writeFile())
        }
    }

    func writeFile(now: Date = Date(), in scratch: ExportScratchFolder = .standard) throws -> URL {
        let folder = try scratch.makeFolder()
        let name = TranscriptHistoryStore.exportAllFileName(
            now: now.timeIntervalSince1970,
            utcOffsetSeconds: TimeZone.current.secondsFromGMT(for: now)
        )
        let url = folder.appendingPathComponent(name)
        let outcome = try store.writeExportAllCounting(
            to: url,
            utcOffsetAt: { TimeZone.current.secondsFromGMT(for: Date(timeIntervalSince1970: $0)) },
            marksUncertain: marksUncertain,
            currentLanguageCode: currentLanguageCode
        )
        Task { @MainActor in onSkipped(outcome.skipped) }
        guard outcome.wroteAny else {
            try? FileManager.default.removeItem(at: folder)
            throw CocoaError(.fileNoSuchFile)
        }
        return url
    }
}
