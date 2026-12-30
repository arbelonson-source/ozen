import OzenKit
import SwiftUI
import Testing
import UIKit
@testable import Ozen

@MainActor
struct HomeServerSetupLayoutTests {
    @Test func theInstallerLinkIsPartOfTheDownloadStep() {
        for language in UILanguage.allCases {
            Localization.$override.withValue(language) {
                let steps = HomeServerGuideView.steps
                #expect(steps.filter { $0.download != nil }.map(\.id) == [2], "\(language)")
                #expect(steps.compactMap(\.download) == [HomeServer.setupDownload], "\(language)")
                #expect(steps.first { $0.id == 3 }?.fileName == HomeServer.setupDownload.lastPathComponent, "\(language)")
            }
        }
    }

    @Test func homeServerActionsFillTheRowAndWrapAtLargeSizes() {
        let room = CGSize(width: 248, height: CGFloat.infinity)
        for language in [UILanguage.hebrew, .arabic, .english, .german] {
            Localization.$override.withValue(language) {
                let direction: LayoutDirection = language.isRightToLeft ? .rightToLeft : .leftToRight
                let copy = HomeServerActionLabel(title: tr("העתקה", "Copy"), systemImage: "doc.on.doc")
                    .environment(\.layoutDirection, direction)
                    .environment(\.dynamicTypeSize, .large)
                let target = UIHostingController(rootView: copy).sizeThatFits(in: room)
                #expect(abs(target.width - room.width) <= 0.5, "\(language) \(target)")
                #expect(target.height >= 44, "\(language) \(target)")

                let title = tr("להוריד עכשיו בחבילת הגלישה", "Download now over cellular data")
                let cellular = HomeServerActionLabel(title: title, systemImage: "antenna.radiowaves.left.and.right")
                    .environment(\.layoutDirection, direction)
                    .environment(\.dynamicTypeSize, .accessibility5)
                let host = UIHostingController(rootView: cellular)
                let narrow = host.sizeThatFits(in: room)
                let wide = host.sizeThatFits(in: CGSize(width: 1600, height: CGFloat.infinity))
                #expect(abs(narrow.width - room.width) <= 0.5, "\(language) \(narrow)")
                #expect(narrow.height > wide.height * 1.5, "\(language) narrow \(narrow), wide \(wide)")
            }
        }
    }
}
