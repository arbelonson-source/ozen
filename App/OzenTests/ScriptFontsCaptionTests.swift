import Testing
import UIKit
import CoreText
@testable import Ozen

nonisolated struct ScriptCaptionSample: Sendable, CustomTestStringConvertible {
    let name: String
    let text: String
    var testDescription: String { name }
}

nonisolated private let scriptSamples = [
    ScriptCaptionSample(name: "Amharic", text: ScriptCaptionSamples.amharic),
    ScriptCaptionSample(name: "Hindi", text: ScriptCaptionSamples.hindi),
]

@Suite("Amharic and Hindi captions at the largest caption size")
struct ScriptFontsCaptionTests {
    private let size: CGFloat = 64
    private let width: CGFloat = 393 - 32

    private func lines(of text: String, weight: UIFont.Weight) -> [CTLine] {
        let font = UIFont.systemFont(ofSize: size, weight: weight)
        let string = NSAttributedString(string: text, attributes: [.font: font])
        let typesetter = CTTypesetterCreateWithAttributedString(string)
        var found: [CTLine] = []
        var start = 0
        while start < string.length {
            let count = CTTypesetterSuggestLineBreak(typesetter, start, Double(width))
            found.append(CTTypesetterCreateLine(typesetter, CFRange(location: start, length: count)))
            start += count
        }
        return found
    }

    @Test("every letter has a shape of its own in the phone's fonts, in medium and bold", arguments: scriptSamples, [UIFont.Weight.medium, .bold])
    func noEmptyBoxes(sample: ScriptCaptionSample, weight: UIFont.Weight) {
        for line in lines(of: sample.text, weight: weight) {
            for run in CTLineGetGlyphRuns(line) as! [CTRun] {
                let attributes = CTRunGetAttributes(run) as NSDictionary
                let font = attributes[kCTFontAttributeName as String] as! CTFont
                let name = CTFontCopyPostScriptName(font) as String
                #expect(!name.contains("LastResort"), "\(sample.name): \(name) is the last-resort font")
                var glyphs = [CGGlyph](repeating: 0, count: CTRunGetGlyphCount(run))
                CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &glyphs)
                #expect(!glyphs.contains(0), "\(sample.name): a letter has no glyph in \(name)")
            }
        }
    }

    @Test("the letters of each line stay inside its box, so stacked lines never touch and nothing is cut at the top", arguments: scriptSamples, [UIFont.Weight.medium, .bold])
    func linesHaveRoomForTheirLetters(sample: ScriptCaptionSample, weight: UIFont.Weight) {
        let spacing = size * 0.15
        let all = lines(of: sample.text, weight: weight)
        #expect(all.count > 3, "\(sample.name): the sample is too short to wrap at this size")
        for (index, line) in all.enumerated() {
            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            var leading: CGFloat = 0
            _ = CTLineGetTypographicBounds(line, &ascent, &descent, &leading)
            let ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
            let words = "line \(index + 1) of \(sample.name)"
            #expect(ink.maxY <= ascent + 1, "\(words): letters rise \(ink.maxY) above the baseline, past its box's \(ascent)")
            #expect(-ink.minY <= descent + leading + spacing + 1, "\(words): letters drop \(-ink.minY) below the baseline, past its box's \(descent + leading + spacing)")
        }
    }
}
