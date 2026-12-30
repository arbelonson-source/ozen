import OzenKit
import SwiftUI
import Testing
import UIKit
@testable import Ozen

@Suite("Comparing speech models on the phone")
@MainActor
struct ModelRowPresentationTests {
    @Test("A failed download credits the part already on disk when saying how much to free")
    func remainingSpaceAfterPartialDownload() throws {
        let option = try #require(WhisperModelCatalog.option(for: "small"))
        Localization.$override.withValue(.english) {
            let message = ModelManagerView.storageWarning(for: option, onDiskBytes: 100_000_000, availableBytes: 599_999_999)
            #expect(message == "Need to free up 37\u{00A0}MB more")
        }
    }

    @Test("A model compiled on the phone accounts for peak storage and rounds up in the interface language")
    func peakSpaceForCompilation() throws {
        let option = try #require(WhisperModelCatalog.option(for: "ozen-turbo-hebrew-a3-8bit"))
        Localization.$override.withValue(.french) {
            let message = ModelManagerView.storageWarning(for: option, onDiskBytes: 0, availableBytes: 1_000_000_000)
            #expect(message.contains("1,1\u{00A0}Go"))
        }
    }

    @Test("The transfer percentage and remaining time stack in a narrow list at maximum text size")
    func downloadTimeFitsBesideOrBelowProgress() {
        for language in [UILanguage.english, .hebrew] {
            Localization.$override.withValue(language) {
                let meter = ModelDownloadMeter(fraction: 0.46, secondsRemaining: 180)
                    .environment(\.dynamicTypeSize, .accessibility5)
                    .environment(\.layoutDirection, language == .hebrew ? .rightToLeft : .leftToRight)
                let host = UIHostingController(rootView: meter)
                let narrow = host.sizeThatFits(in: CGSize(width: 248, height: CGFloat.infinity))
                let wide = host.sizeThatFits(in: CGSize(width: 1_500, height: CGFloat.infinity))
                #expect(narrow.width <= 248.5)
                #expect(narrow.height > wide.height * 1.5)
            }
        }
    }

    @Test("Only a small forward progress update animates")
    func progressDoesNotReplayResumedOrRetriedBytes() {
        #expect(ModelTransferBar.shouldAnimate(from: 0.28, to: 0.29, reduceMotion: false))
        #expect(ModelTransferBar.shouldAnimate(from: 0.57, to: 0.58, reduceMotion: false))
        #expect(!ModelTransferBar.shouldAnimate(from: 0.28, to: 0.29, reduceMotion: true))
        #expect(!ModelTransferBar.shouldAnimate(from: 0.29, to: 0.28, reduceMotion: false))
        #expect(!ModelTransferBar.shouldAnimate(from: 0, to: 0.72, reduceMotion: false))
        #expect(!ModelTransferBar.shouldAnimate(from: 0.72, to: 0, reduceMotion: false))
    }

    @Test("A recommendation waits for the storage scan and withdraws its switch prompt when the row is blocked")
    func recommendationRespectsStorage() throws {
        let option = try #require(WhisperModelCatalog.option(for: "small"))
        Localization.$override.withValue(.english) {
            let pending = ModelManagerView.switchOffer(for: option, storage: nil, onDiskBytes: 0, availableBytes: nil)
            #expect(!pending.enabled)
            let blocked = ModelManagerView.switchOffer(for: option, storage: .block, onDiskBytes: 0, availableBytes: 500_000_000)
            #expect(!blocked.enabled)
            #expect(blocked.text.contains("Small"))
            #expect(blocked.text.contains("236\u{00A0}MB"))
            #expect(!blocked.text.contains("Tap to switch"))
            let installed = ModelManagerView.switchOffer(for: option, storage: .available, onDiskBytes: 486_000_000, availableBytes: 0)
            #expect(installed.enabled)
            #expect(installed.text.contains("Tap to switch to Small"))
        }
    }
}
