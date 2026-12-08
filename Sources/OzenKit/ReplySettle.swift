import Foundation

public enum ReplySettle {
    public static let maxSeconds: Double = 2
    private static let slowRouteExtraSeconds: Double = 0.5
    private static let slowRoutes: Set<SpeakingOutput.Kind> = [.bluetooth, .hearingAid, .car]

    public static func routeKind(of playing: [SpeakingOutput.Kind]) -> SpeakingOutput.Kind {
        playing.first { slowRoutes.contains($0) } ?? playing.first ?? .phoneSpeaker
    }

    public static func seconds(spoken: Bool, kind: SpeakingOutput.Kind, latencyMillis: Int? = nil) -> Double {
        guard spoken else { return 0 }
        let route = slowRoutes.contains(kind) ? slowRouteExtraSeconds : 0
        let reported = Double(max(latencyMillis ?? 0, 0)) / 1_000
        return min(SpeechPauseCoordinator.settleSeconds + route + reported, maxSeconds)
    }
}
