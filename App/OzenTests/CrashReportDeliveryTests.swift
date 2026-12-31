import Foundation
import Testing
@testable import Ozen

@MainActor
struct CrashReportDeliveryTests {
    @Test("iOS can hand over crash reports on a background thread")
    func deliveredAwayFromTheMainThread() async {
        let receiver = MetricKitDiagnostics.shared
        let delivered = await Task.detached {
            _ = receiver.perform(Selector(("didReceiveDiagnosticPayloads:")), with: NSArray())
            return true
        }.value
        #expect(delivered)
    }
}
