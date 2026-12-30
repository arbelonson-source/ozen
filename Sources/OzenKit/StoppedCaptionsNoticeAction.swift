import Foundation

extension StoppedCaptionsNotice {
    public enum Action: Sendable, Equatable {
        case openToContinue
        case allowMicrophone
        case allowSpeechRecognition
        case askToUnblockSpeechRecognition
        case freeSpace
        case checkMicrophone
        case checkConnection
        case fixCloudService
        case checkComputer
        case pairComputer
        case fixComputerSettings
        case turnSoundAlertsOn
        case nothingToDo
    }

    public static func action(for cause: Cause) -> Action {
        switch cause {
        case .callEnded, .otherAppHasMicrophone, .soundAlertsPausedByAnotherApp, .soundAlertsStoppedAfterCall: return .openToContinue
        case .soundAlertsNotWorking: return .nothingToDo
        case .soundAlertsMicrophoneSilent: return .checkMicrophone
        case .soundAlertsStopped: return .turnSoundAlertsOn
        case .failed(let failure, _): return action(for: failure)
        }
    }

    private static func action(for failure: PipelineFailure) -> Action {
        let unavailability = failure.engineUnavailability
        switch (failure.kind, unavailability?.kind) {
        case (.microphonePermissionDenied, _): return .allowMicrophone
        case (_, .permissionDenied?): return .allowSpeechRecognition
        case (_, .speechRecognitionRestricted?): return .askToUnblockSpeechRecognition
        case (_, .notEnoughStorage?): return .freeSpace
        case (.noAudioInputs, _): return .checkMicrophone
        case (_, .cloudKeyNeeded?), (_, .cloudLanguageNotCovered?), (_, .cloudOutOfCredit?): return .fixCloudService
        case (_, .noInternet?) where unavailability?.cloudTimedOut == true: return .openToContinue
        case (_, .noInternet?): return .checkConnection
        case (_, .homeServerUnreachable?):
            if HomeServer.refusedPlainAddress(unavailability) || HomeServer.languageNotCovered(unavailability) || HomeServer.answeredWrongly(unavailability) { return .fixComputerSettings }
            return HomeServer.missingAddress(unavailability) ? .pairComputer : .checkComputer
        case (_, .homeServerRejected?): return .pairComputer
        default: return .openToContinue
        }
    }
}
