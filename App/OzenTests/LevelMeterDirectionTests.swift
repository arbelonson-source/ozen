import Testing
import SwiftUI
@testable import Ozen

@Suite("The level meter's peak tick follows the reading direction")
@MainActor
struct LevelMeterDirectionTests {
    @Test func tickSitsAtThePeakFromTheLeftEdgeInEnglish() {
        #expect(LevelMeter.peakTickOffset(width: 200, peak: 0.5, rightToLeft: false) == 99)
    }

    @Test func tickSitsAtThePeakFromTheRightEdgeInHebrewAndArabic() {
        #expect(LevelMeter.peakTickOffset(width: 200, peak: 0.5, rightToLeft: true) == -99)
    }

    @Test func tickStaysInsideTheBarAtEveryPeakInBothDirections() {
        for peak in stride(from: Float(0.05), through: 1, by: 0.05) {
            for rightToLeft in [false, true] {
                let offset = LevelMeter.peakTickOffset(width: 300, peak: peak, rightToLeft: rightToLeft)
                #expect(abs(offset) <= 300, "peak \(peak), rightToLeft \(rightToLeft): offset \(offset)")
                #expect((offset >= 0) == !rightToLeft)
            }
        }
    }
}
