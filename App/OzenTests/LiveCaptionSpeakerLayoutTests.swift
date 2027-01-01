import SwiftUI
import Testing
import UIKit
@testable import Ozen
@testable import OzenKit

@Suite("Live caption reading margins")
@MainActor
struct LiveCaptionSpeakerLayoutTests {
    private let column: CGFloat = 280

    @Test func markedHeightAtUsualSize() {
        for language in ["he", "en"] {
            Localization.$override.withValue(language == "he" ? .hebrew : .english) {
                for name in ["A", nil] {
                    for strong in [false, true] {
                        let plain = measure(row("123", language: language, name: name), at: .large, strong: strong)
                        let marked = measure(row("123", language: language, name: name, marked: true), at: .large, strong: strong)
                        #expect(abs(marked.height - plain.height) <= 12)
                    }
                }
            }
        }
    }

    private enum Phase { case pending, provisional, settled }

    private func row(_ text: String, language: String, name: String? = nil, size: Double = 30, marked: Bool = false, phase: Phase = .settled) -> CaptionRow {
        let line = TranscriptSegment(
            id: UUID(), text: text, isCommitted: phase != .pending, speakerClusterID: name == nil ? nil : 1,
            startTimestamp: 0, lastUpdateTimestamp: 1, isProvisionalCommit: phase == .provisional
        )
        return CaptionRow(
            segment: line, speakerName: name, showsSpeakerLabel: name != nil,
            display: DisplayPreferences(fontSize: size, theme: .highContrast), theme: CaptionTheme(.highContrast, contrast: .increased),
            isKeywordHit: marked, isStarred: marked, isUncertain: marked, languageCode: language
        )
    }

    private func measure(_ row: CaptionRow, at type: DynamicTypeSize, strong: Bool = false) -> CGSize {
        var display = row.display
        display.highContrastButtons = strong
        let host = UIHostingController(rootView: row.environment(\.dynamicTypeSize, type).environment(\.ozenDisplay, display))
        return host.sizeThatFits(in: CGSize(width: column, height: .infinity))
    }

    @Test("Marks beside a speaker leave the full line width for large captions")
    func markedSpeakerKeepsWordWrapping() {
        let size = DisplayPreferences.maximumFontSize
        for (language, text) in [("en", "Meet me by the front door before we leave."), ("he", "ניפגש ליד הדלת לפני שנצא לדרך.")] {
            let plain = measure(row(text, language: language, name: "A", size: size), at: .accessibility5)
            let marked = measure(row(text, language: language, name: "A", size: size, marked: true), at: .accessibility5)
            #expect(abs(marked.width - column) <= 0.5)
            #expect(plain.height > 3 * CGFloat(size))
            let short = measure(row("A", language: language, name: "A", size: size), at: .accessibility5)
            let labeled = measure(row("A", language: language, name: "A", size: size, marked: true), at: .accessibility5)
            let headingGrowth = labeled.height - short.height
            #expect(headingGrowth >= 44)
            #expect(abs(marked.height - plain.height - headingGrowth) <= 1, "\(language) plain \(plain), marked \(marked)")
        }
    }

    @Test("A long speaker name follows larger system type even when caption size was picked separately")
    func longNameGrowsWithoutWideningTheRow() {
        let named = row("Thanks", language: "en", name: "Main entrance reception and information desk", marked: true)
        let normal = measure(named, at: .large)
        let enlarged = measure(named, at: .accessibility5)
        let unnamed = row("Thanks", language: "en")
        #expect(abs(enlarged.width - column) <= 0.5)
        #expect(enlarged.height >= normal.height + 18)
        #expect(measure(unnamed, at: .large) == measure(unnamed, at: .accessibility5))
    }

    @Test("Even at increased contrast the pending cue stays in the reading margin and disappears without moving the words")
    func pendingCueFollowsTheCaptionDirection() throws {
        for (language, text) in [("en", "Hello"), ("he", "שלום")] {
            let final = row(text, language: language)
            for phase in [Phase.pending, .provisional] {
                let pending = row(text, language: language, phase: phase)
                #expect(measure(pending, at: .large) == measure(final, at: .large))
                let sides = try marginInk(pending)
                #expect((language == "he" ? sides.right : sides.left) > 36)
                #expect((language == "he" ? sides.left : sides.right) == 0)
            }
            let cleared = try marginInk(final)
            #expect(cleared.left + cleared.right == 0)
        }
    }

    private func marginInk(_ row: CaptionRow) throws -> (left: Int, right: Int) {
        let view = row.frame(width: column).padding(.horizontal, 20).background(Color.black)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        var rendered: CGContext?
        renderer.render { size, draw in
            let width = Int(size.width.rounded(.up))
            let height = Int(size.height.rounded(.up))
            guard let bitmap = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return }
            draw(bitmap)
            rendered = bitmap
        }
        let bitmap = try #require(rendered)
        let width = bitmap.width
        let pointer = try #require(bitmap.data)
        let gray = Array(UnsafeRawBufferPointer(start: pointer, count: bitmap.bytesPerRow * bitmap.height))
        try #require(width > 40 && bitmap.bytesPerRow == width)
        let wordsDrawn = (0..<bitmap.height).contains { y in
            gray[(y * width + 20)..<(y * width + width - 20)].contains { $0 > 128 }
        }
        try #require(wordsDrawn, "The renderer must draw the words before measuring the margins")
        func ink(from edge: Int) -> Int {
            (0..<bitmap.height).reduce(0) { count, y in
                let start = y * width + edge
                return count + gray[start..<(start + 16)].filter { $0 > 128 }.count
            }
        }
        return (ink(from: 0), ink(from: width - 16))
    }
}
