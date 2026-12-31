import SwiftUI
import Testing
import UIKit
@testable import Ozen
@testable import OzenKit

@MainActor
struct ReplyLayoutTests {
    private func makeModel(voice: FakeSynthesizer? = nil) -> LiveCaptionViewModel {
        LiveCaptionViewModel(
            settingsStore: SettingsStore(fileURL: FileManager.default.temporaryDirectory
                .appendingPathComponent("reply-\(UUID()).json")),
            pipeline: CaptionPipeline(
                audio: FakeAudioCapturer(),
                engineFactory: { settings in FakeEngine(kind: settings.engine) },
                embedder: FakeEmbedder()
            ),
            synthesizer: voice
        )
    }

    @Test func buttons() throws {
        let model = makeModel()
        for language in [UILanguage.hebrew, .english, .german, .russian] {
            try Localization.$override.withValue(language) {
                for size in [DynamicTypeSize.large, .xxxLarge, .accessibility5] {
                    for width: CGFloat in [402, 320, 568, 768, 1024] {
                        let view = TypeToSpeakView(viewModel: model)
                            .environment(\.verticalSizeClass, width == 568 ? .compact : .regular)
                            .environment(\.horizontalSizeClass, width >= 768 ? .regular : .compact)
                            .environment(\.dynamicTypeSize, size)
                            .environment(\.layoutDirection, language.isRightToLeft ? .rightToLeft : .leftToRight)
                        let host = UIHostingController(rootView: view)
                        host.overrideUserInterfaceStyle = .dark
                        host.view.frame = CGRect(x: 0, y: 0, width: width, height: 1750)
                        host.view.layoutIfNeeded()
                        let name = "\(language)-\(size)-\(Int(width))"
                        _ = try check(host, size: size, name: name)
                    }
                }
            }
        }
    }

    private func renderedList(_ host: UIViewController) throws -> UICollectionView {
        // SwiftUI creates the list cells during the first draw.
        _ = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1)).image { _ in
            host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
        }
        return try #require(list(in: host.view))
    }

    private func list(in view: UIView) -> UICollectionView? {
        if let collection = view as? UICollectionView { return collection }
        for child in view.subviews {
            if let collection = list(in: child) { return collection }
        }
        return nil
    }

    private func check(_ host: UIViewController, size: DynamicTypeSize, name: String) throws -> [CGRect] {
        let collection = try renderedList(host)
        let row = try #require(collection.cellForItem(at: IndexPath(item: 0, section: 0)))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(bounds: row.bounds, format: format).image { _ in
            row.drawHierarchy(in: row.bounds, afterScreenUpdates: true)
        }
        let line: CGFloat = size == .large ? 21 : size == .xxxLarge ? 29 : 63
        let frames = try checkDrawing(#require(image.cgImage), line: line, name: name)

        // Leave only the area above a keyboard. Scroll the lowest button
        // into view and check that this offset is inside the scroll range.
        host.view.frame.size.height = host.view.bounds.width == 568 ? 215 : 360
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        let edge = collection.bounds.height - collection.adjustedContentInset.bottom
        let bottom = row.frame.minY + (frames.map(\.maxY).max() ?? 0)
        let offset = max(0, bottom - edge)
        collection.setContentOffset(CGPoint(x: 0, y: offset), animated: false)
        collection.layoutIfNeeded()
        #expect(collection.isScrollEnabled)
        #expect(bottom <= collection.contentSize.height, "\(name)")
        #expect(bottom <= collection.bounds.minY + edge + 1, "\(name)")
        return frames
    }

    @Test func speakingAndVoiceWarningsKeepButtonsInPlace() throws {
        try Localization.$override.withValue(.hebrew) {
            var positions = [[CGRect]]()
            for speaking in [false, true] {
                let voice = FakeSynthesizer()
                voice.hasHebrewVoice = speaking
                if speaking {
                    voice.speak("Hi", rate: 0.5, generation: 1)
                    voice.startNext()
                }
                let model = makeModel(voice: voice)
                #expect(model.isSpeaking == speaking)
                let host = UIHostingController(rootView: TypeToSpeakView(viewModel: model)
                    .environment(\.dynamicTypeSize, .large)
                    .environment(\.layoutDirection, .rightToLeft))
                host.overrideUserInterfaceStyle = .dark
                host.view.frame = CGRect(x: 0, y: 0, width: 402, height: 850)
                host.view.layoutIfNeeded()
                positions.append(try check(host, size: .large, name: "speaking \(speaking)"))
            }
            // The fill can round either way at an edge pixel.
            #expect(positions[0].count == 3 && positions[1].count == 3)
            for (idle, active) in zip(positions[0], positions[1]) {
                #expect(abs(idle.midX - active.midX) <= 1)
                #expect(abs(idle.midY - active.midY) <= 1)
                #expect(abs(idle.width - active.width) <= 1)
                #expect(abs(idle.height - active.height) <= 1)
            }
        }
    }

    @Test func alertActionsInAList() throws {
        for title in ["הוספה", "הפעלה", "Add", "Turn on", "Hinzufügen", "Включить"] {
            let view = NavigationStack {
                List {
                    AlertPhraseEntry(title: "Name", text: .constant(""), actionTitle: title, canAdd: false, add: {})
                }
            }
            let host = UIHostingController(rootView: view.environment(\.dynamicTypeSize, .large))
            host.view.frame = CGRect(x: 0, y: 0, width: 320, height: 500)
            host.view.layoutIfNeeded()
            let collection = try renderedList(host)
            let row = try #require(collection.cellForItem(at: IndexPath(item: 0, section: 0)))
            #expect(row.bounds.height < 120, "\(title) \(row.bounds)")
        }
    }

    // Read the drawn row, since the accessibility label still contains the
    // words when SwiftUI draws just the symbol. In dark mode the clear row
    // separates the filled buttons, with lighter lettering inside each.
    private func checkDrawing(_ image: CGImage, line: CGFloat, name: String) throws -> [CGRect] {
        let width = image.width
        let height = image.height
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let data = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        defer { withExtendedLifetime(context) {} }
        func brightness(_ x: Int, _ y: Int) -> UInt8 {
            let index = 4 * (y * width + x)
            return max(data[index], data[index + 1], data[index + 2])
        }

        // The top edge can fall between two pixels. Follow each connected
        // fill instead of relying on its first scanline being wide enough.
        var visited = [Bool](repeating: false, count: width * height)
        var frames = [CGRect]()
        var foundDraft = false
        for y in 0..<height {
            for x in 0..<width {
                let start = y * width + x
                guard !visited[start], brightness(x, y) > 21 else { continue }
                var pending = [start]
                visited[start] = true
                var left = x, right = x + 1, bottom = y + 1
                func visit(_ column: Int, _ row: Int) {
                    let offset = row * width + column
                    if !visited[offset], brightness(column, row) > 21 {
                        visited[offset] = true
                        pending.append(offset)
                    }
                }
                while let offset = pending.popLast() {
                    let column = offset % width, row = offset / width
                    left = min(left, column)
                    right = max(right, column + 1)
                    bottom = max(bottom, row + 1)
                    if column > 0 { visit(column - 1, row) }
                    if column + 1 < width { visit(column + 1, row) }
                    if row > y { visit(column, row - 1) }
                    if row + 1 < height { visit(column, row + 1) }
                }
                guard right - left >= 40 && bottom - y >= 40 else { continue }
                if !foundDraft {
                    #expect(right - left >= width - 2, "Missing full-width draft in \(name)")
                    foundDraft = true
                    continue
                }
                var ink = CGRect.null
                // Only the text and symbols exceed the brightness of the teal fill.
                for row in (y + 8)..<(bottom - 8) {
                    for column in (left + 8)..<(right - 8) where brightness(column, row) > 130 {
                        ink = ink.union(CGRect(x: column, y: row, width: 1, height: 1))
                    }
                }
                let button = CGRect(x: left, y: y, width: right - left, height: bottom - y)
                let description = "\(name) button \(button), visible content \(ink)"
                #expect(button.height >= 57 && button.width >= 44, "\(description)")
                #expect(ink.width > 1.6 * line, "\(description)")
                let lines = max(1, ceil(ink.height / line))
                #expect(button.height <= max(58, 2 * lines * line) + 1, "\(description)")
                frames.append(button)
                if frames.count == 3 { return frames.sorted { $0.minY == $1.minY ? $0.minX < $1.minX : $0.minY < $1.minY } }
            }
        }
        Issue.record("Missing reply buttons in \(name), found \(frames) in \(width) × \(height)")
        return frames
    }
}
