import Testing
@testable import OzenKit

@Suite("Number boxes")
struct NumberBoxRangesTests {
    private func boxes(_ text: String, language: String = "en") -> [String] {
        NumberEmphasis.boxRanges(NumberEmphasis.ranges(in: text, languageCode: language), in: text).map { String(text[$0]) }
    }

    @Test("a phone number written in groups gets one box")
    func phoneNumber() {
        #expect(boxes("Call 050 123 4567 now") == ["050 123 4567"])
        #expect(boxes("Call 050\u{00A0}123\u{00A0}4567 now") == ["050\u{00A0}123\u{00A0}4567"])
    }

    @Test("numbers with words or punctuation between them keep their own boxes")
    func apart() {
        #expect(boxes("Rooms 3, 4 and 5") == ["3", "4", "5"])
    }

    @Test("numbers found over each other get one box around all of them")
    func overlapping() {
        #expect(boxes("一小时3次", language: "zh") == ["一小时3次"])
    }
}
