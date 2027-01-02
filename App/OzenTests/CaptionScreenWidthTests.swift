import Testing
import SwiftUI
import UIKit
@testable import Ozen
@testable import OzenKit
import Foundation

@Suite("Caption screen width")
@MainActor
struct CaptionScreenWidthTests {
    private let pixelRounding = 0.5

    private func widths(proposing size: CGSize) -> [(DynamicTypeSize, CGFloat)] {
        let viewModel = LiveCaptionViewModel(
            settingsStore: SettingsStore(fileURL: FileManager.default.temporaryDirectory
                .appendingPathComponent("ozen-width-test-\(UUID()).json")),
            pipeline: CaptionPipeline(
                audio: FakeAudioCapturer(),
                engineFactory: { settings in FakeEngine(kind: settings.engine) },
                embedder: FakeEmbedder()
            )
        )
        viewModel.pipeline.seedForScreenshots()
        return [DynamicTypeSize.large, .xxxLarge, .accessibility5].map { textSize in
            let screen = UIHostingController(rootView: LiveCaptionView(viewModel: viewModel).environment(\.dynamicTypeSize, textSize))
            return (textSize, screen.sizeThatFits(in: size).width)
        }
    }

    @Test("with lines on screen, the caption screen is no wider than an iPhone 13 mini or SE, at any text size")
    func fitsTheNarrowestPhones() {
        let narrowest = CGSize(width: 375, height: 667)
        for (textSize, width) in widths(proposing: narrowest) {
            #expect(width <= narrowest.width + pixelRounding, "\(textSize): \(width) points wide")
        }
    }

    @Test("with lines on screen, the caption screen is no wider than an iPad's narrowest Split View, at any text size")
    func fitsTheNarrowestSplitView() {
        let narrowest = CGSize(width: 320, height: 700)
        for (textSize, width) in widths(proposing: narrowest) {
            #expect(width <= narrowest.width + pixelRounding, "\(textSize): \(width) points wide")
        }
    }
}

extension CaptionScreenWidthTests {
    @Test("Secure connection, automatic retry, backup and an external mic fit in three lines", arguments: UILanguage.allCases)
    func secureRetry(_ language: UILanguage) {
        Localization.$override.withValue(language) {
            let why = EngineUnavailability(kind: .homeServerUnreachable, detail: HomeServer.secureMismatchPrefix + "connection failed")
            let failure = PipelineFailure(kind: .engineUnavailable, detail: "", engineUnavailability: why)
            let status = PhasePresentation(phase: .failed(failure), engine: .homeServer, interruptedBySystem: false,
                                           scheduledRetry: ScheduledRetry(at: 0, attempt: 1), offerBackup: true)
            #expect(status.title == HomeServer.secureMismatchText())
            #expect(status.action == .openBackupSettings)
            let mic = "External wireless microphone for the meeting room"
            let choices = status.landscapeAlternatives(detail: status.detail, input: mic)
            #expect(choices.count == 3)
            #expect(choices.first?.contains(mic) == true)
            #expect(choices.dropFirst().first == status.landscapeMessage(detail: status.detail, input: nil))
            let retry = status.detail?.components(separatedBy: " · ").first ?? ""
            #expect(choices.last == status.title + " · " + retry)
            let warning = StoppedCaptionsNotice.soundAlertsNotWorkingTitle
            let alerted = status.landscapeAlternatives(detail: warning + " · " + (status.detail ?? ""), input: mic)
            #expect(alerted.last == status.title + " · " + warning + " · " + retry)
            let message = LandscapeStatusMessage(choices: choices)
            for type in [DynamicTypeSize.large, .accessibility5] {
                let width = CGSize(width: 643, height: CGFloat.infinity)
                let compact = message.lines(at: 12, choice: choices.count - 1).environment(\.dynamicTypeSize, type)
                let host = UIHostingController(rootView: compact)
                let line = host.sizeThatFits(in: CGSize(width: 10000, height: CGFloat.infinity))
                let natural = host.sizeThatFits(in: width)
                let rendered = UIHostingController(rootView: message.environment(\.dynamicTypeSize, type)).sizeThatFits(in: width)
                #expect(natural.height <= 3 * line.height + 1)
                #expect(rendered.height + 1 >= natural.height)
                #expect(rendered.height <= 54)
            }
        }
    }

    @Test("Landscape keeps the whole fault above a normal row and leaves a caption", arguments: UILanguage.allCases)
    func landscapeFaults(_ language: UILanguage) {
        Localization.$override.withValue(language) {
            let kinds: [EngineUnavailability.Kind] = [
                .permissionDenied, .speechRecognitionRestricted, .languageNotSupportedOnDevice,
                .modelDownloadFailed, .modelLoadFailed, .waitingForWiFi, .notEnoughStorage,
                .cloudKeyNeeded, .cloudOutOfCredit, .cloudLanguageNotCovered, .noInternet,
                .homeServerUnreachable, .homeServerRejected, .temporarilyUnavailable, .other
            ]
            var statuses = kinds.map { kind in
                let why = EngineUnavailability(kind: kind, detail: "", downloadMegabytes: 1300, missingMegabytes: 1300)
                let fault = PipelineFailure(kind: .engineUnavailable, detail: "", engineUnavailability: why)
                return PhasePresentation(phase: .failed(fault), engine: .whisperKit, interruptedBySystem: false)
            }
            for kind in [PipelineFailure.Kind.microphonePermissionDenied, .audioSessionFailed, .noAudioInputs, .transcriptionStopped] {
                statuses.append(PhasePresentation(phase: .failed(PipelineFailure(kind: kind, detail: "")), engine: .whisperKit, interruptedBySystem: false))
            }
            let wrong = EngineUnavailability(kind: .homeServerUnreachable, detail: HomeServer.answeredWronglyPrefix + "bad_request")
            let failure = PipelineFailure(kind: .engineUnavailable, detail: "", engineUnavailability: wrong)
            for backup in [false, true] {
                statuses.append(PhasePresentation(phase: .failed(failure), engine: .homeServer, interruptedBySystem: false, offerBackup: backup))
            }
            statuses.append(PhasePresentation(phase: .paused, engine: .whisperKit, interruptedBySystem: false, pausedForRecording: true, soundAlertsPaused: true))
            let width: CGFloat = 667 - 24
            for type in [DynamicTypeSize.large, .accessibility5] {
                for status in statuses {
                    let message = status.landscapeMessage(detail: status.detail, input: nil)
                    #expect(message.contains(status.title))
                    if let detail = status.detail { #expect(message.contains(detail)) }
                    let full = LandscapeStatusMessage(text: message)
                    let direction: LayoutDirection = language.isRightToLeft ? .rightToLeft : .leftToRight
                    let notes = full.environment(\.dynamicTypeSize, type).environment(\.layoutDirection, direction)
                    let smallest = full.lines(at: 12).environment(\.dynamicTypeSize, type).environment(\.layoutDirection, direction)
                    let probe = UIHostingController(rootView: smallest)
                    let natural = probe.sizeThatFits(in: CGSize(width: width, height: .infinity))
                    let single = probe.sizeThatFits(in: CGSize(width: 10000, height: CGFloat.infinity))
                    #expect(natural.height <= 3 * single.height + 1, "\(language) \(natural) \(message)")
                    let size = UIHostingController(rootView: notes).sizeThatFits(in: CGSize(width: width, height: .infinity))
                    #expect(size.height + 1 >= natural.height)
                    #expect(size.width <= width + pixelRounding)
                    #expect(size.height <= 3 * 21, "\(language) \(size) \(message)")
                    #expect(status.needsLandscapeMessage)
                    for strong in [false, true] {
                        var display = DisplayPreferences.default
                        display.highContrastButtons = strong
                        let action = LandscapeStatusControl(current: status, message: message) {}
                            .environment(\.dynamicTypeSize, type)
                            .environment(\.ozenDisplay, display)
                        let button = UIHostingController(rootView: action).sizeThatFits(in: CGSize(width: 156, height: CGFloat.infinity))
                        #expect(abs(button.height - 60) <= pixelRounding)
                        #expect(375 - size.height - button.height - 3 - 16 >= DisplayPreferences.maximumFontSize * 1.5)
                    }
                }
            }
        }
    }
}

extension CaptionScreenWidthTests {
    @Test("Resume stays in one piece even in the narrow action column at twice normal text", arguments: UILanguage.allCases)
    func resumeWord(_ language: UILanguage) {
        Localization.$override.withValue(language) {
            let current = PhasePresentation(phase: .listening, engine: .whisperKit, interruptedBySystem: true)
            #expect(current.action == .resume)
            for sideways in [false, true] {
                let label = CaptionActionText(current: current, sideways: sideways)
                    .fontWeight(.bold)
                    .environment(\.dynamicTypeSize, .accessibility3)
                let host = UIHostingController(rootView: label)
                let width: CGFloat = (sideways ? 156 : 320 - 24) - 24
                let fit = host.sizeThatFits(in: CGSize(width: width, height: CGFloat.infinity))
                let line = host.sizeThatFits(in: CGSize(width: 1000, height: CGFloat.infinity))
                #expect(fit.width <= width + pixelRounding)
                #expect(fit.height <= line.height + pixelRounding, "\(language) \(fit) \(current.actionWord)")
            }
        }
    }

    @Test("Jump to latest reserves its own space above the controls")
    func jumpClearOfCaptions() {
        for height in [CGFloat(48), 96] {
            let readback = CaptionReadback {
                Text("Caption").frame(height: 52)
            } jump: {
                Color.gray.frame(height: height).padding(.bottom, 80)
            }
            let host = UIHostingController(rootView: readback)
            let size = host.sizeThatFits(in: CGSize(width: 375, height: CGFloat.infinity))
            #expect(size.height >= 52 + height + 80)
        }
    }
}

extension CaptionScreenWidthTests {
    @Test func jumpYieldsToOneLine() {
        for height in [CGFloat(48), 96] {
            for spare in [CGFloat(0), height - 1, height, height + 30] {
                let jump = CaptionJump(room: spare) { Text("Jump").frame(height: height) }
                let size = UIHostingController(rootView: jump).sizeThatFits(in: CGSize(width: 320, height: 400))
                #expect(size.height == (spare < height ? 0 : height))
            }
        }
    }
}

extension CaptionScreenWidthTests {
    @Test func shortReadback() {
        let strip = BannerStrip.height(banners: 400, screen: 200, controlBar: 116, fontSize: 64, minimumAlarm: 96)
        #expect(strip == 96)
        let bottom = BannerStrip.readbackBottom(remaining: 200 - strip, controls: 116)
        #expect(bottom == 60)
        let readback = CaptionReadback {
            Color.blue.frame(minHeight: 44)
        } jump: {
            CaptionJump(room: 0) { Text("Jump").frame(height: 48) }
                .padding(.bottom, bottom)
        }
        let size = UIHostingController(rootView: readback).sizeThatFits(in: CGSize(width: 375, height: 104))
        #expect(size.height <= 104)
    }
}
