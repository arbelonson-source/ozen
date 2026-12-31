import SwiftUI
import Testing
import UIKit
@testable import Ozen
@testable import OzenKit

@Suite("Live caption reading margins")
@MainActor
struct LiveCaptionSpeakerLayoutTests {
    private let column: CGFloat = 280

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

    private func measure(_ row: CaptionRow, at type: DynamicTypeSize) -> CGSize {
        let host = UIHostingController(rootView: row.environment(\.dynamicTypeSize, type))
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
            #expect(abs(marked.height - plain.height) <= 12, "\(language) plain \(plain), marked \(marked)")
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

    @Test("Without increased contrast a line in the margin only ever means important, also while the words are still coming")
    func marginLineMeansImportant() throws {
        func ink(marked: Bool, committed: Bool) throws -> Int {
            let line = TranscriptSegment(id: UUID(), text: "Hello", isCommitted: committed, speakerClusterID: nil, startTimestamp: 0, lastUpdateTimestamp: 1)
            let sides = try marginInk(CaptionRow(
                segment: line, speakerName: nil, showsSpeakerLabel: false, display: DisplayPreferences(fontSize: 30, theme: .dark),
                theme: CaptionTheme(.dark), isKeywordHit: marked, isStarred: false, isUncertain: false, languageCode: "en"
            ))
            #expect(sides.right == 0)
            return sides.left
        }
        #expect(try ink(marked: false, committed: false) == 0)
        #expect(try ink(marked: false, committed: true) == 0)
        #expect(try ink(marked: true, committed: false) > 36)
        #expect(try ink(marked: true, committed: true) > 36)
    }

    @Test("A line that only went quiet looks like one still being heard until the recognizer has finished it")
    func quietIsNotFinished() throws {
        func brightest(_ phase: Phase) throws -> UInt8 {
            let line = TranscriptSegment(
                id: UUID(), text: "Hello", isCommitted: phase != .pending, speakerClusterID: nil,
                startTimestamp: 0, lastUpdateTimestamp: 1, isProvisionalCommit: phase == .provisional
            )
            return try self.gray(CaptionRow(
                segment: line, speakerName: nil, showsSpeakerLabel: false, display: DisplayPreferences(fontSize: 30, theme: .dark),
                theme: CaptionTheme(.dark), isKeywordHit: false, isStarred: false, isUncertain: false, languageCode: "en"
            )).values.max() ?? 0
        }
        let heard = try brightest(.pending)
        #expect(try brightest(.provisional) == heard)
        #expect(try brightest(.settled) > heard + 20)
    }

    @Test("Words still being heard get their line in the margin where color alone would tell them apart, and no finished ones do")
    func pendingShapeWithoutColor() {
        #expect(CaptionRow.marksPending(settled: false, sameColor: false, withoutColor: true))
        #expect(CaptionRow.marksPending(settled: false, sameColor: true, withoutColor: false))
        #expect(!CaptionRow.marksPending(settled: false, sameColor: false, withoutColor: false))
        #expect(!CaptionRow.marksPending(settled: true, sameColor: true, withoutColor: true))
    }

    private func gray(_ row: CaptionRow) throws -> (values: [UInt8], width: Int, height: Int) {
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
        try #require(width > 40 && bitmap.bytesPerRow == width)
        return (Array(UnsafeRawBufferPointer(start: pointer, count: width * bitmap.height)), width, bitmap.height)
    }

    private func marginInk(_ row: CaptionRow) throws -> (left: Int, right: Int) {
        let (gray, width, height) = try self.gray(row)
        let wordsDrawn = (0..<height).contains { y in
            gray[(y * width + 20)..<(y * width + width - 20)].contains { $0 > 128 }
        }
        try #require(wordsDrawn, "The renderer must draw the words before measuring the margins")
        func ink(from edge: Int) -> Int {
            (0..<height).reduce(0) { count, y in
                let start = y * width + edge
                return count + gray[start..<(start + 16)].filter { $0 > 128 }.count
            }
        }
        return (ink(from: 0), ink(from: width - 16))
    }
}
