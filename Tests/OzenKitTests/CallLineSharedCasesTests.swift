import Foundation
import Testing
@testable import OzenKit

@Suite("Call line shared cases")
struct CallLineSharedCasesTests {
    private static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/logic/call-line.json")

    private static func table() throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
    }

    private static func list(_ key: String) throws -> [[String: Any]] {
        try #require(try table()[key] as? [[String: Any]])
    }

    private static func said(_ message: CallMessage?) -> String? {
        switch message {
        case nil: nil
        case .ready(let path): ["ready", path].compactMap { $0 }.joined(separator: " ")
        case .refused(let code): "error \(code)"
        case .link(let path): "link \(path)"
        case .ringing(let call): "ringing \(call.id) \(call.source.rawValue) name=\(call.name)" + (call.from.map { " from=\($0)" } ?? "")
        case .connected(let id): "connected \(id)"
        case .ending(let id): "ending \(id)"
        case .ended(let id, let reason): "ended \(id) \(reason.rawValue)"
        case .alive: "alive"
        case .reach(let reach): "reach line=\(reach.line) push=\(reach.push)"
        }
    }

    private static func said(_ phase: CallPhase) -> String {
        switch phase {
        case .idle: "idle"
        case .ringing(let call): "ringing \(call.id)"
        case .connecting(let call): "connecting \(call.id)"
        case .connected(let call, _): "connected \(call.id)"
        case .ended(let call, let reason): "ended \(call.id) \(reason.rawValue)"
        }
    }

    private static func fields(_ frame: String) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: Data(frame.utf8)) as? [String: Any])
    }

    @Test func messagesFromTheComputerAreReadTheSame() throws {
        for item in try Self.list("messages") {
            let frame = try #require(item["frame"] as? String)
            #expect(Self.said(CallMessage(json: frame)) == item["expect"] as? String, "\(item["note"] ?? "")")
        }
    }

    @Test func namesAndNumbersAreCleanedTheSame() throws {
        for pair in try #require(try Self.table()["names"] as? [[String]]) {
            #expect(CallMessage.plain(pair[0]).unicodeScalars.elementsEqual(pair[1].unicodeScalars), "\(pair)")
        }
        for pair in try #require(try Self.table()["numbers"] as? [[Any]]) {
            #expect(CallMessage.phoneNumber(pair[0]) == pair[1] as? String, "\(pair)")
        }
    }

    @Test func onlyAnAddressABrowserCanUseGivesALink() throws {
        let path = try #require(try Self.table()["path"] as? String)
        for item in try Self.list("links") {
            let address = try #require(item["address"] as? String)
            #expect(CallLink.url(address: address, pin: item["pin"] as? String, path: path)?.absoluteString == item["link"] as? String, "\(address)")
        }
    }

    @Test func whatThePhoneTypesAndHearsIsSentWhole() throws {
        for item in try Self.list("say") {
            let text = try #require(item["text"] as? String)
            let sent = try CallMessage.say("a", text).map { try Self.fields($0) }
            #expect(sent.compactMap { $0["text"] as? String } == item["parts"] as? [String])
            #expect(sent.allSatisfy { $0["type"] as? String == "say" && $0["id"] as? String == "a" })
        }
        for item in try Self.list("heard") {
            let sent = try Self.fields(CallMessage.heard("a", try #require(item["text"] as? String)))
            #expect(sent["text"] as? String == item["sent"] as? String && sent["type"] as? String == "heard")
        }
    }

    @Test func soundIsReadAndCutIntoFramesTheSame() throws {
        for item in try Self.list("sound") {
            let hex = Array(try #require(item["hex"] as? String))
            let data = Data(stride(from: 0, to: hex.count, by: 2).map { UInt8(String(hex[$0...($0 + 1)]), radix: 16)! })
            #expect(CallPCM.samples(data) == (item["samples"] as? [Double])?.map { Float($0 / 32_768) }, "\(hex)")
        }
        #expect(CallPCM.samples(Data(count: 32_000))?.count == 16_000)
        #expect(CallPCM.samples(Data(count: 32_002)) == nil)
        for item in try Self.list("frames") {
            var waiting: [Float] = []
            var frames: [Int] = []
            for count in try #require(item["chunks"] as? [Int]) {
                waiting += [Float](repeating: 0.5, count: count)
                frames += CallPCM.frames(from: &waiting).map { $0.count / 2 }
            }
            #expect(frames == item["frames"] as? [Int], "\(item)")
        }
    }

    @Test func everythingThatCanHappenToACallEndsTheSame() async throws {
        for item in try Self.list("calls") {
            await Task.yield()
            let name = try #require(item["name"] as? String)
            var machine = CallLineMachine()
            for (number, step) in try #require(item["steps"] as? [[String: Any]]).enumerated() {
                let sent = try Self.take(step, on: &machine).map { frame in
                    let fields = try Self.fields(frame)
                    return "\(fields["type"] ?? "") \(fields["id"] ?? "")"
                }
                let place = "\(name), step \(number + 1)"
                #expect(machine.takeChanges().map(Self.said) == step["phases"] as? [String], "\(place)")
                #expect(sent == step["send"] as? [String], "\(place)")
                if let quiet = step["quiet"] as? Bool { #expect(machine.isQuiet == quiet, "\(place)") }
                let died = machine.takeLineDied()
                if let expected = step["line_died"] as? Bool { #expect(died == expected, "\(place)") }
                if let soon = step["ends_soon"] as? Bool { #expect(machine.endsSoon == soon, "\(place)") }
            }
        }
    }

    private static func take(_ step: [String: Any], on machine: inout CallLineMachine) throws -> [String] {
        if let frame = step["computer"] {
            let json = String(decoding: try JSONSerialization.data(withJSONObject: frame), as: UTF8.self)
            return machine.received(try #require(CallMessage(json: json)), mayRing: step["may_ring"] as? Bool ?? true, at: 1_000)
        }
        if let call = step["announced"] as? [String: Any] {
            machine.announced(IncomingCall(id: try #require(call["id"] as? String), source: .line, from: call["from"] as? String), mayRing: step["may_ring"] as? Bool ?? true)
            return []
        }
        if let seconds = step["seconds"] as? Int { return (0..<seconds).flatMap { _ in machine.secondPassed() } }
        switch step["do"] as? String {
        case "answer": return machine.answer()
        case "decline": return machine.decline()
        case "hang_up": return machine.hangUp()
        case "clear": machine.clearEnded()
        case "line_up": machine.lineUp()
        case "line_lost": machine.lineLost()
        case "line_lost_for_good": machine.lineLost(forGood: true)
        case "sound": machine.soundArrived()
        default: Issue.record("an unknown step \(step)")
        }
        return []
    }
}
