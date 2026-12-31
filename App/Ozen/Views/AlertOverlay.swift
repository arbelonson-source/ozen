import SwiftUI
import OzenKit

extension AnyTransition {
    static func banner(from edge: Edge, reduceMotion: Bool) -> AnyTransition {
        reduceMotion ? .opacity : .move(edge: edge).combined(with: .opacity)
    }
}

struct PresentedAlertStack<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let soundID: UUID?
    var keywordID: UUID? = nil
    @ViewBuilder let content: Content

    var body: some View {
        let stack = VStack(spacing: 8) { content }
        ViewThatFits(in: .vertical) {
            stack.fixedSize(horizontal: false, vertical: true)
            ScrollView { stack }
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicators(.visible)
                .scrollIndicatorsFlash(onAppear: !reduceMotion)
                // A new word starts at its beginning, but never scroll a
                // reader away from a sound they are still reading.
                .id(soundID ?? keywordID)
        }
    }
}

private struct AlertOverlay: ViewModifier {
    let viewModel: LiveCaptionViewModel
    /// The simple call screen lets nothing else in.
    var urgentOnly = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown: SoundAlert?
    @State private var shownHit: KeywordHit?
    @State private var shownHitAt = Date()
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.colorSchemeContrast) private var contrast
    /// A banner or pill that hid itself on its timer left a VoiceOver or
    /// braille user, who heard only the buzz, no way to find which sound or
    /// word it was; while VoiceOver runs it stays until closed or replaced
    /// (see `AlertBannerTimer`), as the control bar does.
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverRunning

    private struct PillTimer: Hashable {
        let id: UUID
        let seconds: Double
        let voiceOverRunning: Bool
    }

    private struct BannerTimer: Hashable {
        let id: UUID?
        let voiceOverRunning: Bool
    }

    private var pillTimer: PillTimer? {
        guard let hit = shownHit else { return nil }
        let seconds = KeywordPill.visibleSeconds(for: hit, speaker: viewModel.speakerName(for: hit), accessibilitySize: dynamicTypeSize.isAccessibilitySize)
        return PillTimer(id: hit.id, seconds: seconds, voiceOverRunning: voiceOverRunning)
    }

    /// Sideways with the keyboard up there is no height for more than what
    /// is being typed. All of it is back when the keyboard goes.
    @State private var keyboardIsUp = false
    private var isTight: Bool { keyboardIsUp && verticalSizeClass == .compact && viewModel.calls.takesRoom }

    private var callInTheWay: IncomingCall? {
        urgentOnly || viewModel.calls.showsSimpleScreen ? nil : viewModel.calls.currentCall
    }

    private func lets(_ alert: SoundAlert) -> Bool { !urgentOnly || alert.event.importance == .critical }

    /// Answered, and over: said here too, or a call that ends while an
    /// answer is typed would only make its bar go away.
    private var endedInTheWay: CallsModel.Ended? {
        urgentOnly ? nil : viewModel.calls.endedCard.flatMap { $0.wasAnswered ? $0 : nil }
    }

    /// A place of its own above the screen: laid over it, the call covered
    /// what the screen has at its top, such as Close. Whatever stays open
    /// over a call, or is opened during one, never covers muting and
    /// hanging up either.
    @ViewBuilder
    private var callAbove: some View {
        let calls = viewModel.calls
        if calls.ringingCall != nil || callInTheWay != nil || endedInTheWay != nil {
            VStack(spacing: 0) {
                if let call = calls.ringingCall {
                    CallRingingCard(call: call, onAnswer: { calls.answer() }, onDecline: { calls.decline() })
                } else if let call = callInTheWay {
                    CallBar(viewModel: viewModel, call: call, theme: CaptionTheme(viewModel.display.theme, system: systemScheme, contrast: contrast), isCompact: true, isSlim: isTight)
                } else if let ended = endedInTheWay {
                    CallEndedCard(ended: ended, newLink: .idle, link: nil, onNewLink: {}, onClose: { calls.closeEnded() }, isSlim: isTight)
                }
            }
            // Sideways, with the keyboard up, every point counts.
            .padding(.top, verticalSizeClass == .compact ? 0 : 8)
            .padding(.bottom, verticalSizeClass == .compact ? 2 : 6)
            .frame(maxWidth: .infinity)
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .transition(.banner(from: .top, reduceMotion: reduceMotion))
        }
    }

    /// Under the call, an alert takes a place of its own too: over the
    /// screen it hid where typed words go. Not where there is no height for
    /// both, sideways and at the largest text.
    private var alertsHaveAPlace: Bool {
        callInTheWay != nil && verticalSizeClass != .compact && !dynamicTypeSize.isAccessibilitySize
    }

    @ViewBuilder
    private var alertStack: some View {
        if isTight ? shown?.event.importance == .critical : shown != nil || shownHit != nil {
            PresentedAlertStack(soundID: shown?.id, keywordID: shownHit?.id) {
                if let shown, !isTight || shown.event.importance == .critical {
                    let close: () -> Void = {
                        guard self.shown?.id == shown.id else { return }
                        withAnimation(reduceMotion ? nil : .default) { self.shown = nil }
                        viewModel.dismissSoundAlert(id: shown.id)
                    }
                    SoundAlertBanner(alert: shown, onDismiss: close)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityAction(.escape) { close() }
                        .transition(.banner(from: .top, reduceMotion: reduceMotion))
                }
                if let shownHit, !isTight {
                    let line = viewModel.segments.first { $0.id == shownHit.segmentID }
                    let close: () -> Void = {
                        guard self.shownHit?.id == shownHit.id else { return }
                        withAnimation(reduceMotion ? nil : .default) { self.shownHit = nil }
                    }
                    KeywordHitPill(
                        hit: shownHit, speakerName: viewModel.speakerName(for: shownHit),
                        line: line?.text,
                        languageCode: line?.languageCode(orCurrent: viewModel.settings.languageCode) ?? viewModel.settings.languageCode,
                        onDismiss: close
                    )
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityAction(.escape) { close() }
                    .transition(.banner(from: .top, reduceMotion: reduceMotion))
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilitySortPriority(1)
            .padding(.horizontal, 16)
            .padding(.top, 8)
        }
    }

    func body(content: Content) -> some View {
        VStack(spacing: 0) {
            callAbove
            if alertsHaveAPlace {
                alertStack
                    .padding(.bottom, 8)
                    .background(Color(.systemGroupedBackground))
                    .layoutPriority(1)
            }
            alerts(over: content)
        }
        .modifier(MeasuresLowScreen())
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboardIsUp = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboardIsUp = false }
        .overlay {
            AlertFlashOverlay(
                alert: viewModel.currentScreenSoundAlert.flatMap { lets($0) ? $0 : nil },
                standIn: urgentOnly ? nil : viewModel.flashInsteadOfBuzz, ring: viewModel.calls.ringCue
            )
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.35), value: viewModel.calls.ringingCall?.id)
        .animation(reduceMotion ? nil : .snappy(duration: 0.35), value: callInTheWay?.id)
        .animation(reduceMotion ? nil : .snappy(duration: 0.35), value: endedInTheWay?.id)
    }

    private func alerts(over content: Content) -> some View {
        content
            .overlay(alignment: .top) { if !alertsHaveAPlace { alertStack } }
            .onAppear {
                // Answered while an alarm was on the screen: this one opens
                // over it, and must not start out empty.
                guard urgentOnly, shown == nil else { return }
                shown = [viewModel.pipeline.currentBannerSoundAlert, viewModel.currentScreenSoundAlert].compactMap { $0 }.first(where: lets)
            }
            .onChange(of: viewModel.screenSoundAlert?.id) { _, _ in
                guard let alert = viewModel.currentScreenSoundAlert, lets(alert), alert.takesBanner(from: shown) else { return }
                withAnimation(reduceMotion ? nil : .default) { shown = alert }
            }
            .onChange(of: viewModel.attentionKeywordHit?.id) { _, _ in
                guard !urgentOnly, let hit = viewModel.attentionKeywordHit else { return }
                shownHitAt = Date()
                withAnimation(reduceMotion ? nil : .default) { shownHit = hit }
            }
            .task(id: BannerTimer(id: shown?.id, voiceOverRunning: voiceOverRunning)) {
                guard let current = shown,
                      let left = AlertBannerTimer.hidesAfter(viewModel.bannerSecondsLeft(for: current), voiceOverRunning: voiceOverRunning)
                else { return }
                try? await Task.sleep(for: .seconds(left))
                if Task.isCancelled { return }
                if shown?.id == current.id {
                    withAnimation(reduceMotion ? nil : .default) { shown = nil }
                }
            }
            .task(id: pillTimer) {
                guard let timer = pillTimer,
                      let left = AlertBannerTimer.hidesAfter(KeywordPill.secondsLeft(total: timer.seconds, elapsed: Date().timeIntervalSince(shownHitAt)), voiceOverRunning: timer.voiceOverRunning)
                else { return }
                try? await Task.sleep(for: .seconds(left))
                if Task.isCancelled { return }
                if shownHit?.id == timer.id {
                    withAnimation(reduceMotion ? nil : .default) { shownHit = nil }
                }
            }
    }
}

extension View {
    func alertOverlay(for viewModel: LiveCaptionViewModel, urgentOnly: Bool = false) -> some View {
        modifier(AlertOverlay(viewModel: viewModel, urgentOnly: urgentOnly))
            .readingDirection(of: viewModel.uiLanguage)
    }
}
