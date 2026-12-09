import CoreGraphics
import SwiftUI
import Testing
@testable import Ozen
@testable import OzenKit

private struct RenderNeverSettled: Error, CustomStringConvertible {
    var description: String { "the caption never drew the same picture twice in a row" }
}

@Suite("Numbers boxed in yellow on black")
@MainActor
struct CaptionNumberBoxTests {
    private let size = 48.0

    private func rgb(_ color: Color) -> [Double] {
        let resolved = color.resolve(in: EnvironmentValues())
        return [resolved.red, resolved.green, resolved.blue].map { (Double($0) * 100).rounded() / 100 }
    }

    private func pixels(of renderer: ImageRenderer<some View>) -> [[Bool]]? {
        guard let image = renderer.cgImage else { return nil }
        var grey = [UInt8](repeating: 0, count: image.width * image.height)
        grey.withUnsafeMutableBytes { bytes in
            let context = CGContext(data: bytes.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            context?.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return (0..<image.height).map { row in (0..<image.width).map { grey[row * image.width + $0] > 128 } }
    }

    private func settled(_ view: some View, stableFrames: Int, accepting: ([[Bool]]) -> Bool) async throws -> [[Bool]] {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        var previous: [[Bool]]?
        var repeats = 0
        for _ in 0..<40 {
            if let current = pixels(of: renderer), current.contains(where: { $0.contains(true) }), accepting(current) {
                repeats = current == previous ? repeats + 1 : 1
                if repeats >= stableFrames { return current }
                previous = current
            } else {
                previous = nil
                repeats = 0
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw RenderNeverSettled()
    }

    private func picture(_ text: Text, boxes: Bool, words: Color, direction: LayoutDirection) -> some View {
        text
            .font(.system(size: size, weight: .medium))
            .foregroundStyle(words)
            .boxingNumbers(boxes, color: .white, fontSize: size)
            .fixedSize()
            .environment(\.layoutDirection, direction)
            .padding(16)
            .background(Color.black)
    }

    private func lit(_ text: Text, boxes: Bool, expectingBox: Bool? = nil, words: Color = .white, direction: LayoutDirection = .leftToRight) async throws -> [[Bool]] {
        let wantsBox = boxes && (expectingBox ?? true)
        let bare = try await settled(picture(text, boxes: false, words: words, direction: direction), stableFrames: 2) { _ in true }
        guard boxes else { return bare }
        return try await settled(picture(text, boxes: true, words: words, direction: direction), stableFrames: wantsBox ? 2 : 4) { frame in
            guard frame.count == bare.count, frame.first?.count == bare.first?.count else { return false }
            let hasBox = frame.indices.contains { row in frame[row].indices.contains { frame[row][$0] && !bare[row][$0] } }
            return !wantsBox || hasBox
        }
    }

    private func ruledRows(_ pixels: [[Bool]]) -> [Int] {
        pixels.indices.filter { row in
            let longest = pixels[row].split(separator: false).map(\.count).max() ?? 0
            return longest > pixels[row].count / 2
        }
    }

    private func extent(_ pixels: [[Bool]], except other: [[Bool]]? = nil) throws -> (columns: ClosedRange<Int>, rows: ClosedRange<Int>) {
        var columns: [Int] = []
        var rows: [Int] = []
        for row in pixels.indices {
            for column in pixels[row].indices where pixels[row][column] && other?[row][column] != true {
                columns.append(column)
                rows.append(row)
            }
        }
        let left = try #require(columns.min(), "nothing was drawn")
        let right = try #require(columns.max())
        let top = try #require(rows.min())
        let bottom = try #require(rows.max())
        return (left...right, top...bottom)
    }

    private func caption(_ shown: String, boxing: Bool, numberColor: Color? = .white, doubtful: [String] = []) -> Text {
        Text(caption: shown, emphasizingNumbers: true, languageCode: "en", size: size, numberColor: numberColor, uncertainWords: doubtful, boxingNumbers: boxing)
    }

    @Test("only yellow on black boxes its numbers, and they stay white")
    func theme() {
        for choice in DisplayPreferences.Theme.allCases {
            for system in [ColorScheme.dark, .light] {
                #expect(CaptionTheme(choice, system: system).boxesNumbers == (choice == .highContrast), "\(choice)")
            }
        }
        #expect(rgb(CaptionTheme(.highContrast).numberText) == [1, 1, 1])
    }

    @Test("a box is drawn above and below a finished line's number")
    func drawn() async throws {
        let rendered = try await lit(caption("10:30", boxing: true), boxes: true)
        let rows = ruledRows(rendered)
        let top = try #require(rows.first, "no box was drawn")
        let bottom = try #require(rows.last)
        #expect(Double(bottom - top) > size, "one rule is not a box: rows \(rows)")
    }

    @Test("no box on a line still being written")
    func unfinished() async throws {
        let rendered = try await lit(caption("10:30", boxing: true, numberColor: nil), boxes: true, expectingBox: false)
        #expect(ruledRows(rendered).isEmpty)
    }

    @Test("the box goes round the number itself, in Hebrew from the right too", arguments: [
        ("Meet at 10:30 by the door", "en", LayoutDirection.leftToRight),
        ("\u{05E0}\u{05D9}\u{05E4}\u{05D2}\u{05E9} \u{05D1}-10:30 \u{05DC}\u{05D9}\u{05D3} \u{05D4}\u{05D3}\u{05DC}\u{05EA}", "he", LayoutDirection.rightToLeft),
    ])
    func aroundTheNumber(line: String, language: String, direction: LayoutDirection) async throws {
        let text = Text(caption: CaptionLayout.displayText(line, languageCode: language), emphasizingNumbers: true, languageCode: language, size: size, numberColor: .white, boxingNumbers: true)
        let dim = Color(white: 0.25)
        let plain = try await lit(text, boxes: false, words: dim, direction: direction)
        let boxed = try await lit(text, boxes: true, words: dim, direction: direction)
        try #require(plain.count == boxed.count && plain.first?.count == boxed.first?.count)
        let number = try extent(plain)
        let box = try extent(boxed, except: plain)
        let reach = Int(size)
        #expect(box.columns.lowerBound <= number.columns.lowerBound && box.columns.lowerBound > number.columns.lowerBound - reach, "box \(box.columns), number \(number.columns)")
        #expect(box.columns.upperBound >= number.columns.upperBound && box.columns.upperBound < number.columns.upperBound + reach, "box \(box.columns), number \(number.columns)")
        #expect(box.rows.lowerBound < number.rows.lowerBound && box.rows.upperBound > number.rows.upperBound, "box \(box.rows), number \(number.rows)")
    }

    @Test("the box only adds: the words and the dots under a doubted word are still drawn")
    func keepsEverythingElse() async throws {
        let text = caption("Meet at 10:30 maybe", boxing: true, doubtful: ["maybe"])
        let plain = try await lit(text, boxes: false)
        let boxed = try await lit(text, boxes: true)
        try #require(plain.count == boxed.count && plain.first?.count == boxed.first?.count)
        let lost = plain.indices.reduce(0) { total, row in
            total + plain[row].indices.filter { plain[row][$0] && !boxed[row][$0] }.count
        }
        #expect(lost == 0)
    }
}
