import SwiftUI
import OzenKit

struct InstallExpiryBanner: View {
    let expiresAt: Date
    let now: Date
    let onDismiss: () -> Void

    static func spoken(expiresAt: Date, now: Date) -> String {
        "\(title(expiresAt: expiresAt, now: now)). \(InstallExpiry.warningDetail)"
    }

    private static func title(expiresAt: Date, now: Date) -> String {
        InstallExpiry.warningTitle(expiresAt: expiresAt, now: now, utcOffsetSeconds: TimeZone.current.secondsFromGMT(for: expiresAt))
    }

    var body: some View {
        WarningCard(
            systemImage: "calendar.badge.exclamationmark",
            title: Self.title(expiresAt: expiresAt, now: now),
            detail: InstallExpiry.warningDetail,
            tint: Color.purple.deepShade.opacity(0.92),
            closeIdentifier: "installExpiryClose",
            onClose: onDismiss
        )
    }
}
