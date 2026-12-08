import SwiftUI
import OzenKit

extension Text {
    init(caption shown: String, emphasizingNumbers: Bool, languageCode: String, size: Double, numberColor: Color?, uncertainWords: [String] = [], linkingPhoneNumbers: Bool = false, boxingNumbers: Bool = false) {
        let ranges = emphasizingNumbers ? NumberEmphasis.ranges(in: shown, languageCode: languageCode) : []
        let doubtful = UncertainWords.ranges(in: shown, words: uncertainWords)
        let phones = linkingPhoneNumbers ? PhoneNumbers.matches(in: shown) : []
        guard !ranges.isEmpty || !doubtful.isEmpty || !phones.isEmpty else {
            self.init(shown)
            return
        }
        var attributed = AttributedString(shown)
        for range in ranges {
            guard let lower = AttributedString.Index(range.lowerBound, within: attributed),
                  let upper = AttributedString.Index(range.upperBound, within: attributed)
            else { continue }
            attributed[lower..<upper].font = .system(size: size, weight: .heavy)
            if let numberColor {
                attributed[lower..<upper].foregroundColor = numberColor
            }
        }
        for range in doubtful {
            guard let lower = AttributedString.Index(range.lowerBound, within: attributed),
                  let upper = AttributedString.Index(range.upperBound, within: attributed)
            else { continue }
            attributed[lower..<upper].underlineStyle = Text.LineStyle(pattern: .dot)
        }
        for phone in phones {
            guard let url = phone.url,
                  let lower = AttributedString.Index(phone.range.lowerBound, within: attributed),
                  let upper = AttributedString.Index(phone.range.upperBound, within: attributed)
            else { continue }
            attributed[lower..<upper].link = url
            attributed[lower..<upper].underlineStyle = .single
        }
        guard boxingNumbers, numberColor != nil else {
            self.init(attributed)
            return
        }
        var whole = Text(verbatim: "")
        var drawn = attributed.startIndex
        for (index, range) in NumberEmphasis.boxRanges(ranges, in: shown).enumerated() {
            guard let lower = AttributedString.Index(range.lowerBound, within: attributed),
                  let upper = AttributedString.Index(range.upperBound, within: attributed),
                  lower >= drawn
            else { continue }
            let before = Text(AttributedString(attributed[drawn..<lower]))
            let number = Text(AttributedString(attributed[lower..<upper])).customAttribute(NumberBox(index: index))
            whole = Text("\(whole)\(before)\(number)")
            drawn = upper
        }
        let after = Text(AttributedString(attributed[drawn...]))
        self = Text("\(whole)\(after)")
    }
}

nonisolated struct NumberBox: TextAttribute {
    let index: Int
}

nonisolated struct NumberBoxRenderer: TextRenderer {
    let color: Color
    let fontSize: Double

    private var lineWidth: Double { max(2, fontSize / 16) }

    var displayPadding: EdgeInsets {
        let room = lineWidth
        return EdgeInsets(top: room, leading: room, bottom: room, trailing: room)
    }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout {
            var boxes: [Int: CGRect] = [:]
            for run in line {
                guard let number = run[NumberBox.self] else { continue }
                let bounds = run.typographicBounds.rect
                boxes[number.index] = boxes[number.index]?.union(bounds) ?? bounds
            }
            for box in boxes.values {
                let path = Path(roundedRect: box, cornerRadius: 4)
                context.stroke(path, with: .color(color), lineWidth: lineWidth)
            }
            context.draw(line)
        }
    }
}

extension View {
    @ViewBuilder
    func boxingNumbers(_ boxes: Bool, color: Color, fontSize: Double) -> some View {
        if boxes {
            textRenderer(NumberBoxRenderer(color: color, fontSize: fontSize))
        } else {
            self
        }
    }
}
