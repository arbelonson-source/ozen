import OzenKit
import SwiftUI
import UIKit

/// Shows `SimpleCallScreen` in a window of its own over everything: Settings
/// with half a word typed, a question, a recording. None of it is closed for
/// the call, so all of it is there again when the call is over.
@MainActor
final class SimpleCallWindow {
    static let shared = SimpleCallWindow()
    private(set) var window: UIWindow?
    private weak var windowBefore: UIWindow?

    func update(for viewModel: LiveCaptionViewModel) {
        viewModel.calls.showsSimpleScreen ? show(viewModel) : hide()
    }

    private func show(_ viewModel: LiveCaptionViewModel) {
        guard window == nil else { return }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first else { return }
        windowBefore = scene.keyWindow
        windowBefore?.endEditing(true)
        let new = UIWindow(windowScene: scene)
        new.windowLevel = .alert + 1
        new.rootViewController = UIHostingController(rootView: SimpleCallHost(viewModel: viewModel))
        new.accessibilityViewIsModal = true
        new.makeKeyAndVisible()
        window = new
        fade(new, from: 0, to: 1)
        UIAccessibility.post(notification: .screenChanged, argument: nil)
    }

    private func hide() {
        guard let old = window else { return }
        window = nil
        windowBefore?.makeKey()
        fade(old, from: 1, to: 0) {
            old.isHidden = true
            old.rootViewController = nil
            old.windowScene = nil
        }
        UIAccessibility.post(notification: .screenChanged, argument: nil)
    }

    #if DEBUG
    func closeForTests() {
        window?.isHidden = true
        window?.rootViewController = nil
        window = nil
    }
    #endif

    private func fade(_ window: UIWindow, from: CGFloat, to: CGFloat, then: (@MainActor () -> Void)? = nil) {
        guard !UIAccessibility.isReduceMotionEnabled else {
            window.alpha = to
            then?()
            return
        }
        window.alpha = from
        UIView.animate(withDuration: 0.3) { window.alpha = to } completion: { _ in then?() }
    }
}

struct SimpleCallHost: View {
    let viewModel: LiveCaptionViewModel
    /// Kept here: captions that stop for a moment take the words away, and
    /// back again they stand as they did.
    var layout = CallWordsLayout()
    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.colorSchemeContrast) private var contrast

    /// The call is gone from the model a moment before the window has faded:
    /// until then it goes on saying that the call is over.
    @State private var last: CallsModel.Ended?

    private var calls: CallsModel { viewModel.calls }
    private var theme: CaptionTheme { CaptionTheme(viewModel.display.theme, system: systemScheme, contrast: contrast) }

    var body: some View {
        content
            .onChange(of: calls.ended) { _, ended in if let ended { last = ended } }
    }

    @ViewBuilder
    private var content: some View {
        let lines = viewModel.callLines
        let ended = calls.ended ?? (calls.currentCall == nil ? last : nil)
        if let call = calls.currentCall ?? ended?.call {
            SimpleCallScreen(
                title: CallPresentation.title(call),
                moment: .now(
                    isConnected: calls.isConnected, captionsRun: viewModel.captionsAreRunning,
                    failure: viewModel.phase.failure, hasWords: !lines.isEmpty, ended: ended
                ),
                nobodySpeaks: calls.nobodySpeaks,
                callerUnheard: viewModel.callerCannotHear,
                endsSoon: calls.line.endsSoon,
                lines: lines,
                display: viewModel.display,
                theme: theme,
                languageCode: viewModel.settings.languageCode,
                layout: layout,
                onHangUp: { calls.hangUp() }
            )
            .preferredColorScheme(theme.preferredScheme)
            // A smoke alarm in the room still shows over the call. A door or
            // a word from the list waits for the call to end.
            .alertOverlay(for: viewModel, urgentOnly: true)
        } else {
            theme.background.ignoresSafeArea()
        }
    }
}
