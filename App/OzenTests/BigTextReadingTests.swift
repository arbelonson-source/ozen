import SwiftUI
import Testing
import UIKit
@testable import Ozen

@Suite("Reading big letters across a table")
@MainActor
struct BigTextReadingTests {
    private func measure(_ text: String, size: CGFloat, room: CGSize, direction: LayoutDirection = .leftToRight) -> CGSize {
        let message = BigTextMessage(text: text, fontSize: size)
            .environment(\.layoutDirection, direction)
        return UIHostingController(rootView: message).sizeThatFits(in: room)
    }

    @Test("A short reply grows for the other reader when the whole line fits")
    func shortRepliesGrow() {
        let room = CGSize(width: 320, height: 420)
        let replies: [(String, LayoutDirection)] = [("OK", .leftToRight), ("כן", .rightToLeft)]
        for (reply, direction) in replies {
            let line = Text(verbatim: reply).font(.system(size: 52, weight: .bold)).fixedSize()
            let usual = UIHostingController(rootView: line).sizeThatFits(in: room)
            let result = measure(reply, size: 52, room: room, direction: direction)
            #expect(result.height >= 1.8 * usual.height)
            #expect(result.width >= 1.8 * usual.width)
            #expect(result.width <= room.width)
            #expect(result.height <= 3 * usual.height)
        }
    }

    @Test("A reply that just fits stays at the chosen caption size, without an extra line")
    func keepsCaptionSize() {
        let reply = "Room 12"
        let line = Text(verbatim: reply).font(.system(size: 64, weight: .bold)).fixedSize()
        let usual = UIHostingController(rootView: line).sizeThatFits(in: CGSize(width: 400, height: 400))
        let result = measure(reply, size: 64, room: CGSize(width: usual.width + 4, height: 400))
        #expect(abs(result.height - usual.height) <= 1)
        #expect(result.width >= usual.width - 1)
        #expect(result.width <= usual.width + 4)

        let shallow = measure(reply, size: 64, room: CGSize(width: 640, height: usual.height + 4))
        #expect(abs(shallow.height - usual.height) <= 1)
    }

    @Test("A tall message respects both the available height and the reader's line breaks")
    func longRepliesFit() {
        let reply = Array(repeating: "OK", count: 6).joined(separator: "\n")
        let small = measure(reply, size: 64, room: CGSize(width: 260, height: 160))
        let tall = measure(reply, size: 64, room: CGSize(width: 260, height: 540))
        #expect(small.width <= 260)
        #expect(abs(small.height - 160) <= 1)
        #expect(tall.height >= 6 * 64)
        #expect(tall.height <= 540)
    }

    @Test("A long paste wraps within a narrow reading area")
    func pastedParagraphFits() {
        let reply = String(repeating: "The next train arrives at noon. ", count: 20)
        let result = measure(reply, size: 64, room: CGSize(width: 260, height: 180))
        #expect(result.width <= 260)
        #expect(abs(result.height - 180) <= 1)
    }
}
