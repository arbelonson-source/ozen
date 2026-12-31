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

    private var callInTheWay: IncomingCall? {
        urgentOnly || viewModel.calls.showsSimpleScreen ? nil : viewModel.calls.currentCall
    }

    private func lets(_ alert: SoundAlert) -> Bool { !urgentOnly || alert.event.importance == .critical }

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                if shown != nil || shownHit != nil {
                    PresentedAlertStack(soundID: shown?.id, keywordID: shownHit?.id) {
                        if let shown {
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
                        if let shownHit {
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
            .safeAreaInset(edge: .top, spacing: 0) {
                if let call = viewModel.calls.ringingCall {
                    CallRingingCard(call: call, onAnswer: { viewModel.calls.answer() }, onDecline: { viewModel.calls.decline() })
                        .padding(.top, 8)
                        .transition(.banner(from: .top, reduceMotion: reduceMotion))
                } else if let call = callInTheWay {
                    // Whatever stays open over a call, or is opened during
                    // one, never covers muting and hanging up.
                    CallBar(viewModel: viewModel, call: call, theme: CaptionTheme(viewModel.display.theme, system: systemScheme, contrast: contrast), isCompact: true)
                        .padding(.bottom, 6)
                        .transition(.banner(from: .top, reduceMotion: reduceMotion))
                }
            }
            .animation(reduceMotion ? nil : .snappy(duration: 0.35), value: viewModel.calls.ringingCall?.id)
            .animation(reduceMotion ? nil : .snappy(duration: 0.35), value: callInTheWay?.id)
            .overlay {
                AlertFlashOverlay(
                    alert: viewModel.currentScreenSoundAlert.flatMap { lets($0) ? $0 : nil },
                    standIn: urgentOnly ? nil : viewModel.flashInsteadOfBuzz, ring: viewModel.calls.ringCue
                )
            }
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
