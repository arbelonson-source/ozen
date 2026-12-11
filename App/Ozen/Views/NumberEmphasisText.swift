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

extension View {
    func boxingNumbers(_ boxes: Bool, color: Color, fontSize: Double) -> some View {
        backgroundPreferenceValue(Text.LayoutKey.self) { texts in
            if boxes {
                GeometryReader { proxy in
                    Path { path in
                        for text in texts {
                            let origin = proxy[text.origin]
                            for line in text.layout {
                                for box in numberBoxes(in: line) {
                                    path.addRoundedRect(in: box.offsetBy(dx: origin.x, dy: origin.y), cornerSize: CGSize(width: 4, height: 4))
                                }
                            }
                        }
                    }
                    .stroke(color, lineWidth: max(2, fontSize / 16))
                }
                .environment(\.layoutDirection, .leftToRight)
                .accessibilityHidden(true)
            }
        }
    }
}

private func numberBoxes(in line: Text.Layout.Line) -> [CGRect] {
    var boxes: [Int: CGRect] = [:]
    for run in line {
        guard let number = run[NumberBox.self] else { continue }
        let bounds = run.typographicBounds.rect
        boxes[number.index] = boxes[number.index]?.union(bounds) ?? bounds
    }
    return Array(boxes.values)
}
