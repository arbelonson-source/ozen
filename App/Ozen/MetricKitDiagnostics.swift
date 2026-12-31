import Foundation
import MetricKit
import OzenKit

final class MetricKitDiagnostics: NSObject, MXMetricManagerSubscriber {
    static let shared = MetricKitDiagnostics()

    private let store: CrashDiagnosticStore

    private override init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        store = CrashDiagnosticStore(fileURL: support.appendingPathComponent("ozen-crash-reports.json"))
        super.init()
    }

    func start() {
        MXMetricManager.shared.add(self)
    }

    static func reportLines() -> [String] {
        CrashDiagnosticsText.lines(shared.store.entries(), utcOffsetAt: { TimeZone.current.secondsFromGMT(for: Date(timeIntervalSince1970: $0)) })
    }

    nonisolated func didReceive(_ payloads: [MXDiagnosticPayload]) {
        for payload in payloads {
            let at = payload.timeStampEnd.timeIntervalSince1970
            for diagnostic in payload.crashDiagnostics ?? [] {
                store.add(CrashDiagnostic(
                    kind: .crash,
                    appVersion: Self.version(diagnostic),
                    at: at,
                    exceptionType: diagnostic.exceptionType?.intValue,
                    exceptionCode: diagnostic.exceptionCode?.intValue,
                    signal: diagnostic.signal?.intValue,
                    terminationReason: diagnostic.terminationReason,
                    frames: Self.frames(diagnostic)
                ))
            }
            for diagnostic in payload.hangDiagnostics ?? [] {
                store.add(CrashDiagnostic(
                    kind: .hang,
                    appVersion: Self.version(diagnostic),
                    at: at,
                    durationSeconds: diagnostic.hangDuration.converted(to: .seconds).value,
                    frames: Self.frames(diagnostic)
                ))
            }
            for diagnostic in payload.cpuExceptionDiagnostics ?? [] {
                store.add(CrashDiagnostic(
                    kind: .cpu,
                    appVersion: Self.version(diagnostic),
                    at: at,
                    durationSeconds: diagnostic.totalSampledTime.converted(to: .seconds).value,
                    frames: Self.frames(diagnostic)
                ))
            }
            for diagnostic in payload.diskWriteExceptionDiagnostics ?? [] {
                store.add(CrashDiagnostic(
                    kind: .disk,
                    appVersion: Self.version(diagnostic),
                    at: at,
                    frames: Self.frames(diagnostic)
                ))
            }
        }
    }

    nonisolated private static func version(_ diagnostic: MXDiagnostic) -> String {
        "\(diagnostic.metaData.applicationBuildVersion)"
    }

    nonisolated private static func frames(_ diagnostic: MXDiagnostic) -> [String] {
        let tree: MXCallStackTree
        switch diagnostic {
        case let value as MXCrashDiagnostic: tree = value.callStackTree
        case let value as MXHangDiagnostic: tree = value.callStackTree
        case let value as MXCPUExceptionDiagnostic: tree = value.callStackTree
        case let value as MXDiskWriteExceptionDiagnostic: tree = value.callStackTree
        default: return []
        }
        return CallStackFrames.top(fromJSON: tree.jsonRepresentation())
    }
}
