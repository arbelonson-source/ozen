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
        for language in [UILanguage.hebrew, .english, .german, .french, .russian, .arabic] {
            try Localization.$override.withValue(language) {
                for size in [DynamicTypeSize.large, .xxxLarge, .accessibility1, .accessibility5] {
                    for width: CGFloat in [1032, 1376, 320, 375, 440, 402, 568, 768, 1024] {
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
                        try checkBar(width: width, size: size, name: name)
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
        let line: CGFloat = size == .large ? 21 : size == .xxxLarge ? 29 : size == .accessibility1 ? 34 : 63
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
            // A coloured border can light up one extra edge pixel.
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

        // Find the flat top edge of each rounded rectangle, then its bottom
        // and sides through the centre. The first rectangle is the draft.
        var count = 0
        var frames = [CGRect]()
        for y in 1..<height {
            var x = 0
            while x < width {
                let start = x
                while x < width && brightness(x, y) > 15 { x += 1 }
                defer { x += 1 }
                guard x - start >= 40 else { continue }
                let middle = (start + x) / 2
                guard brightness(middle, y - 1) <= 15 else { continue }
                var bottom = y
                while bottom < height && brightness(middle, bottom) > 15 { bottom += 1 }
                guard bottom - y >= 40 else { continue }
                count += 1
                if count == 1 { continue }
                // Measure at the end of the top corner, above the lettering.
                // Overflowing words can join two fills at their centre.
                let edgeY = y + 11
                var left = middle
                var right = middle
                while left > 0 && brightness(left - 1, edgeY) > 15 { left -= 1 }
                while right < width && brightness(right, edgeY) > 15 { right += 1 }

                try #require(right - left > 16)
                // Ten points of padding, allowing one pixel for rounding.
                let background = brightness(left + 5, y + 12)
                var touchesMargin = false
                // Only the straight sides have the fill color all the way to the edge.
                let radius = 12
                for row in (y + radius)..<(bottom - radius) {
                    for edge in 1...9 {
                        for column in [left + edge, right - 1 - edge] {
                            if abs(Int(brightness(column, row)) - Int(background)) > 18 { touchesMargin = true }
                        }
                    }
                }
                #expect(!touchesMargin, "\(name) button \(count - 1) missing side padding, width \(right - left)")
                var ink = CGRect.null
                // Exclude the red outline on the active Stop button.
                for row in (y + 8)..<(bottom - 8) {
                    for column in (left + 8)..<(right - 8) where brightness(column, row) > 60 {
                        ink = ink.union(CGRect(x: column, y: row, width: 1, height: 1))
                    }
                }
                let button = CGRect(x: left, y: y, width: right - left, height: bottom - y)
                let description = "\(name) button \(button), visible content \(ink)"
                #expect(ink.width > 1.6 * line, "\(description)")
                let lines = max(1, ceil(ink.height / line))
                #expect(button.height <= max(52, 2 * lines * line), "\(description)")
                frames.append(button)
                if count == 4 { return frames }
            }
        }
        Issue.record("Missing reply buttons in \(name)")
        return frames
    }

    private func checkBar(width: CGFloat, size: DynamicTypeSize, name: String) throws {
        let sideways = width == 1376 || width == 568
        let pad = width == 320 || width >= 768
        let guide: DynamicTypeSize = sideways ? .large : .xxxLarge
        let words = [tr("הגדרות", "Settings"), tr("להגיד", "Say"), tr("היסטוריה", "History"), tr("ניקוי", "Clear")]
        let buttons = words.map { word in
            Button(word) {}
                .buttonStyle(OzenButtonStyle(barGuide: pad ? guide : nil, kind: .bar, wide: true, height: 60))
                .dynamicTypeSize(pad ? size : min(size, guide))
        }
        let ideal = buttons.map { UIHostingController(rootView: $0.fixedSize()).sizeThatFits(in: CGSize(width: 2000, height: 500)).width }
        let columns = CaptionBarLayout(sideways: sideways).widths(ideal, in: width - 24 - (sideways ? 164 : 0))
        for (i, button) in buttons.enumerated() {
            try checkColumn(button, width: columns[i % columns.count], name: "\(name) \(words[i])")
        }
        if sideways {
            let pause = PhasePresentation(phase: .listening, engine: .whisperKit, interruptedBySystem: false)
            let label = Button {} label: {
                if pad {
                    Text(pause.actionWord).font(.body).dynamicTypeSize(...DynamicTypeSize.large).hidden()
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .overlay { CaptionBarWords(label: Text(pause.actionWord)) }
                } else {
                    CaptionActionText(current: pause, sideways: true)
                }
            }
            .buttonStyle(OzenButtonStyle(kind: .primaryAction, wide: true, height: 60))
            .dynamicTypeSize(pad ? size : min(size, .large))
            try checkColumn(label, width: 156, name: "\(name) pause")
            let paused = PhasePresentation(phase: .paused, engine: .whisperKit, interruptedBySystem: false)
            let resume = LandscapeStatusControl(current: paused, message: "", perform: {}).dynamicTypeSize(min(size, .large))
            try checkColumn(resume, width: 156, name: "\(name) resume")
        }
    }

    private func checkColumn(_ button: some View, width: CGFloat, name: String) throws {
        let view = button.frame(width: width).padding(.horizontal, 16).background(Color.black).environment(\.colorScheme, .dark)
        let image = try #require(ImageRenderer(content: view).cgImage)
        let context = try #require(CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
            bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let data = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        defer { withExtendedLifetime(context) {} }
        var ink = CGRect.null
        for y in 0..<image.height {
            for x in 0..<image.width where data[4 * (y * image.width + x)] > 100 {
                ink = ink.union(CGRect(x: x, y: y, width: 1, height: 1))
            }
        }
        #expect(!ink.isNull && ink.minX >= 25 && ink.maxX <= width + 7, "\(name) ink \(ink), width \(width)")
    }
}
