import CoreGraphics
import SwiftUI
import Testing
@testable import Ozen
@testable import OzenKit

@Suite("Numbers boxed in yellow on black")
@MainActor
struct CaptionNumberBoxTests {
    private let size = 48.0

    private func rgb(_ color: Color) -> [Double] {
        let resolved = color.resolve(in: EnvironmentValues())
        return [resolved.red, resolved.green, resolved.blue].map { (Double($0) * 100).rounded() / 100 }
    }

    private func lit(_ text: Text, boxes: Bool) throws -> [[Bool]] {
        let view = text
            .font(.system(size: size, weight: .medium))
            .foregroundStyle(.white)
            .boxingNumbers(boxes, color: .white, fontSize: size)
            .fixedSize()
            .padding(16)
            .background(Color.black)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        let image = try #require(renderer.cgImage)
        var grey = [UInt8](repeating: 0, count: image.width * image.height)
        grey.withUnsafeMutableBytes { bytes in
            let context = CGContext(data: bytes.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            context?.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return (0..<image.height).map { row in (0..<image.width).map { grey[row * image.width + $0] > 128 } }
    }

    private func ruledRows(_ pixels: [[Bool]]) -> [Int] {
        pixels.indices.filter { row in pixels[row].filter { $0 }.count > pixels[row].count / 2 }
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
    func drawn() throws {
        let rows = ruledRows(try lit(caption("10:30", boxing: true), boxes: true))
        let top = try #require(rows.first, "no box was drawn")
        let bottom = try #require(rows.last)
        #expect(Double(bottom - top) > size, "one rule is not a box: rows \(rows)")
    }

    @Test("no box on a line still being written")
    func unfinished() throws {
        #expect(ruledRows(try lit(caption("10:30", boxing: true, numberColor: nil), boxes: true)).isEmpty)
    }

    @Test("the box only adds: the words and the dots under a doubted word are still drawn")
    func keepsEverythingElse() throws {
        let text = caption("Meet at 10:30 maybe", boxing: true, doubtful: ["maybe"])
        let plain = try lit(text, boxes: false)
        let boxed = try lit(text, boxes: true)
        try #require(plain.count == boxed.count && plain.first?.count == boxed.first?.count)
        let lost = plain.indices.reduce(0) { total, row in
            total + plain[row].indices.filter { plain[row][$0] && !boxed[row][$0] }.count
        }
        #expect(lost == 0)
    }
}
