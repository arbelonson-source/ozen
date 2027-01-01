import Foundation
import Testing
@testable import OzenKit

@Suite("Captions stopped notice shared cases")
struct StoppedCaptionsNoticeSharedCasesTests {
    private static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/logic/stopped-captions-notice.json")
    private static let utc = TimeZone(identifier: "UTC")!

    private static func table() throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any]
    }

    private static func failure(_ name: String) -> PipelineFailure {
        func engine(_ kind: EngineUnavailability.Kind) -> PipelineFailure {
            PipelineFailure(kind: .engineUnavailable, detail: "", engineUnavailability: EngineUnavailability(kind: kind, detail: ""))
        }
        switch name {
        case "noMic": return PipelineFailure(kind: .noAudioInputs, detail: "none")
        case "permission": return PipelineFailure(kind: .microphonePermissionDenied, detail: "denied")
        case "storage": return engine(.notEnoughStorage)
        case "waitingForWiFi": return engine(.waitingForWiFi)
        case "homeServerUnreachable": return engine(.homeServerUnreachable)
        default: return PipelineFailure(kind: .transcriptionStopped, detail: "stream ended")
        }
    }

    private static func cause(_ name: String) -> StoppedCaptionsNotice.Cause {
        switch name {
        case "callEnded": return .callEnded
        case "otherApp": return .otherAppHasMicrophone
        case "otherAppSoundsOnly": return .soundAlertsPausedByAnotherApp
        case "callEndedSoundsOnly": return .soundAlertsStoppedAfterCall
        case "soundAlertsNotWorking": return .soundAlertsNotWorking
        case "silent": return .soundAlertsMicrophoneSilent
        case "soundAlertsStopped": return .soundAlertsStopped
        default: return .failed(failure(name))
        }
    }

    private static func token(_ update: StoppedCaptionsNotice.Update?) -> String {
        switch update {
        case nil: return "none"
        case .post(let content)?: return "post:" + content.title
        case .withdraw?: return "withdraw"
        case .schedule(let content, let after)?: return "schedule(\(Int(after))):" + content.title
        case .cancelScheduled?: return "cancel"
        case .revise(let content)?: return "revise:" + content.title
        case .realert(let content)?: return "realert:" + content.title
        case .replace(let old, let new)?: return "replace(\(token(old)),\(token(new)))"
        }
    }

    private static func run(_ steps: [[String: Any]], on notice: inout StoppedCaptionsNotice) -> [String] {
        steps.map { step in
            let name = step["cause"] as? String
            let update = notice.update(
                for: name.map(cause),
                appIsActive: step["active"] as? Bool ?? false,
                isEnabled: step["enabled"] as? Bool ?? true,
                soundAlertsMeantToRun: step["meant"] as? Bool ?? true,
                now: (step["now"] as! NSNumber).doubleValue,
                wallClock: Date(timeIntervalSince1970: 1_700_000_000 + (step["now"] as! NSNumber).doubleValue)
            )
            return token(update)
        }
    }

    @Test("what stops captions, and the carried address, is the same as in the shared table")
    func causes() throws {
        let cases = try Self.table()["causes"] as! [[String: Any]]
        for item in cases {
            let note = item["note"] as! String
            let phase: PipelinePhase
            switch item["phase"] as! String {
            case "idle": phase = .idle
            case "startingAudio": phase = .startingAudio
            case "listening": phase = .listening
            case "paused": phase = .paused
            default: phase = .failed(Self.failure(item["failure"] as! String))
            }
            func flag(_ name: String) -> Bool { item[name] as? Bool ?? false }
            let actual = StoppedCaptionsNotice.cause(
                phase: phase,
                retryScheduled: flag("retryScheduled"),
                systemInterrupted: flag("interrupted"),
                interruptedByCall: flag("byCall"),
                callEndedDuringInterruption: flag("callEnded"),
                soundsOnlyChosen: flag("soundsOnly"),
                soundAlertsNotWorking: flag("soundAlertsNotWorking"),
                soundsOnlyStopped: flag("soundsOnlyStopped"),
                homeServerAddress: item["address"] as? String
            )
            let wanted = item["expect"] as? String
            switch actual {
            case nil: #expect(wanted == nil, "\(note)")
            case .failed(let failure, let context)?:
                #expect(wanted == "failed", "\(note)")
                #expect(failure == Self.failure(item["failure"] as! String), "\(note): failure")
                #expect(context.homeServerAddress == item["expectAddress"] as? String, "\(note): address")
            case .callEnded?: #expect(wanted == "callEnded", "\(note)")
            case .otherAppHasMicrophone?: #expect(wanted == "otherApp", "\(note)")
            case .soundAlertsPausedByAnotherApp?: #expect(wanted == "otherAppSoundsOnly", "\(note)")
            case .soundAlertsStoppedAfterCall?: #expect(wanted == "callEndedSoundsOnly", "\(note)")
            case .soundAlertsNotWorking?: #expect(wanted == "soundAlertsNotWorking", "\(note)")
            case .soundAlertsMicrophoneSilent?: Issue.record("Unexpected silent microphone warning")
            case .soundAlertsStopped?: #expect(wanted == "soundAlertsStopped", "\(note)")
            }
        }
        #expect(cases.count >= 30)
    }

    @Test("a stop is posted, revised, scheduled and withdrawn the same way as in the shared table")
    func updates() throws {
        let cases = try Self.table()["updates"] as! [[String: Any]]
        for item in cases {
            var notice = StoppedCaptionsNotice()
            let actual = Localization.$override.withValue(.english) { Self.run(item["steps"] as! [[String: Any]], on: &notice) }
            #expect(actual == item["expect"] as! [String], "\(item["note"] as! String)")
        }
        #expect(cases.count >= 15)
    }

    @Test("the words of each stop, in English, are the same as in the shared table")
    func words() throws {
        let cases = try Self.table()["content"] as! [[String: Any]]
        for item in cases {
            let content = Localization.$override.withValue(.english) { StoppedCaptionsNotice.content(for: Self.cause(item["cause"] as! String)) }
            let name = item["cause"] as! String
            #expect(content.title == item["title"] as! String, "\(name): title")
            let body = item["body"] as! String
            if !body.isEmpty { #expect(content.body == body, "\(name): body") }
            #expect(!content.body.isEmpty && content.isUrgent && content.identifier == "captions-stopped", "\(name)")
        }
        #expect(cases.count >= 8)
    }

    @Test("the time of the first stop is kept through revisions and told in the revised words (iPhone only)")
    func stopTime() throws {
        let cases = try Self.table()["stop"] as! [[String: Any]]
        for item in cases {
            var notice = StoppedCaptionsNotice()
            let steps = item["steps"] as! [[String: Any]]
            let minutes = item["minutes"] as! [NSNumber]
            let wanted = item["expect"] as! [Any]
            for (index, step) in steps.enumerated() {
                let now = (step["now"] as! NSNumber).doubleValue
                _ = notice.update(
                    for: (step["cause"] as? String).map(Self.cause),
                    appIsActive: step["active"] as? Bool ?? false,
                    isEnabled: true,
                    now: now,
                    wallClock: Date(timeIntervalSince1970: 1_700_000_000 + minutes[index].doubleValue * 60)
                )
                let expected = (wanted[index] as? NSNumber).map { Date(timeIntervalSince1970: 1_700_000_000 + $0.doubleValue * 60) }
                #expect(notice.stoppedAt == expected, "\(item["note"] as! String): step \(index + 1)")
            }
        }
        let content = Localization.$override.withValue(.english) { StoppedCaptionsNotice.content(for: .callEnded) }
        let since = Date(timeIntervalSince1970: 1_700_000_000)
        let (revised, clock) = Localization.$override.withValue(.english) {
            (StoppedCaptionsNotice.revised(content, since: since, timeZone: Self.utc),
             since.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: Localization.locale, timeZone: Self.utc)))
        }
        #expect(revised.body.hasPrefix(content.body + " The first stop was at " + clock))
        for (region, expected) in [("US", "10:13"), ("GB", "22:13")] {
            let local = Localization.$localeOverride.withValue(Locale(identifier: "en_" + region)) {
                Localization.$override.withValue(.english) { StoppedCaptionsNotice.revised(content, since: since, timeZone: Self.utc) }
            }
            #expect(local.body.hasPrefix(content.body + " The first stop was at " + expected), "region \(region)")
        }
        #expect(StoppedCaptionsNotice.revised(content, since: nil, timeZone: Self.utc) == content)
        #expect(cases.count >= 5)
    }
}
