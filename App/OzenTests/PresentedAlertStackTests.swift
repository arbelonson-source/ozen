import OzenKit
import SwiftUI
import Testing
import UIKit
@testable import Ozen

@MainActor
struct PresentedAlertStackTests {
    private func height<V: View>(_ view: V, available: CGFloat) -> CGFloat {
        let host = UIHostingController(rootView: view.environment(\.dynamicTypeSize, .accessibility5))
        return host.sizeThatFits(in: CGSize(width: 288, height: available)).height
    }

    @Test("An alert over a short sheet stays inside it at the largest text size")
    func tallAlertFitsTheSheet() {
        let alert = SoundAlert(event: SoundEventCatalog.events[0], confidence: 1, timestamp: 0)
        let banner = SoundAlertBanner(alert: alert, onDismiss: {})
        let ideal = height(banner, available: .infinity)
        let stack = PresentedAlertStack(soundID: alert.id) { banner }
        #expect(ideal > 128)
        #expect(abs(height(stack, available: 100) - 100) < 1)
        #expect(abs(height(stack, available: ideal + 300) - ideal) < 1)
    }
}
