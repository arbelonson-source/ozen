import SwiftUI
import UIKit
import OzenKit
import OzenPlatform

/// The whole point of the app: a full-screen, large-type, high-contrast
/// scrolling transcript. One persistent control row, no modals
/// interrupting an active conversation, and a status control that always
/// says exactly what the pipeline is doing — including the multi-minute
/// model download on first launch that the first build showed nothing for.
struct LiveCaptionView: View {
    @Bindable var viewModel: LiveCaptionViewModel
    @State private var showingMicPicker = false
    @State private var showingSettings = false
    @State private var settingsFocus: SettingsView.Focus?
    @State private var showingTypeToSpeak = false
    /// The clear question on screen, as it was asked (see `ClearQuestion`).
    @State private var clearQuestion: ClearQuestion?
    /// The better model, tapped while captions listen: switching would stop
    /// them for its download, so it waits for a yes.
    @State private var pendingBetterModel: WhisperModelOption?
    /// The banners' own height, which their strip above the captions is sized to.
    @State private var bannerHeight: CGFloat = 0
    @State private var bannerIndicatorFlash = false
    @State private var namingSegment: TranscriptSegment?
    @State private var fixingWordFromSegment: TranscriptSegment?
    @State private var isPinnedToBottom = true
    @State private var transcriptViewportHeight: CGFloat = 0
    /// Whether her finger is on the captions, or they're still coasting
    /// from a flick, and when that last ended. Only scrolling she does
    /// stops the captions following the newest line.
    @State private var userIsScrolling = false
    @State private var userScrollEndedAt: TimeInterval = 0
    /// The buttons at the bottom slide away while captions run on their
    /// own, so they don't cover the newest line (see `ControlBarAutoHide`).
    @State private var controlsHidden = false
    @State private var lastTouchAt = Date().timeIntervalSince1970
    #if DEBUG
    @State private var delayRehideUntil: Date?
    #endif
    /// A keyboard keeps the bar: Tab walks its buttons, and a bar that
    /// hid mid-walk took the focus with it.
    @State private var hardwareKeyboardConnected = HardwareKeyboard.isConnected
    @State private var controlBarHeight: CGFloat = 96
    @Namespace private var barGlass
    @State private var barWidth: CGFloat = 0
    /// Where the captions and the buttons sit while the phone is half
    /// folded, so no line runs across the fold (see `FoldSplit`).
    @State private var foldSplit: FoldSplit?
    @Environment(\.layoutDirection) private var layoutDirection
    private var captionsPadding: EdgeInsets {
        foldSplit?.captionsPadding(rightToLeft: layoutDirection == .rightToLeft) ?? EdgeInsets()
    }
    private var controlsPadding: EdgeInsets {
        foldSplit?.controlsPadding(rightToLeft: layoutDirection == .rightToLeft) ?? EdgeInsets()
    }
    /// How many lines there were when she scrolled up, so the way back down
    /// can say how many came since.
    @State private var lineCountWhenUnpinned = 0
    /// The line VoiceOver is on (see `CaptionLayout.readsBack`).
    @AccessibilityFocusState private var focusedLine: UUID?
    @State private var readingFocus = CaptionLayout.ReadingFocus()
    @State private var speechResume = SpeechResume()
    /// Advanced every half minute, so a long quiet can let the phone lock
    /// (see `ScreenAwakePolicy`) and the install-expiry warning appears on
    /// time.
    @State private var awakeClock = Date().timeIntervalSince1970
    @State private var visibleSoundAlert: SoundAlert?
    @State private var visibleKeywordHit: KeywordHit?
    @State private var keywordHitShownAt = Date()
    @State private var fontSizeTrigger = 0
    @State private var battery = BatteryMonitor()
    private let installExpiry = InstallExpiryStatus.shared
    @State private var installExpiryDismissed = false
    @State private var installExpiryAnnouncementWaiting = false
    /// What was typed on the big-letters pad opened by a Shortcut.
    @State private var bigText = ""
    @State private var showingBigText = false
    /// The pad is really on the screen, not only asked for.
    @State private var bigTextIsUp = false
    /// When screens over the captions were last closed from outside: the
    /// next one can't open before they are gone.
    @State private var coversClosedAt: TimeInterval = 0
    @State private var outsideRequest = UUID()
    @State private var confirmingCellularDownload = false
    /// For a few seconds after the downloaded model took over from the
    /// phone's built-in recognition.
    @State private var showingModelReady = false
    /// A saved conversation opened from this screen, and the line to open
    /// it at.
    @State private var openedConversation: OpenedConversation?
    @State private var showingNameAlertForm = false
    @State private var askingAboutNewLink = false
    @State private var stopAnnouncer = CaptionsStopAnnouncer()
    /// Live scale while a pinch is in progress; 1 otherwise.
    @GestureState private var pinchScale: Double = 1
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    /// With Reduce Motion on, new lines jump into view instead of sliding.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverRunning
    /// On an iPad, keeps caption lines and the control bar from stretching
    /// edge to edge, which otherwise makes lines too long to track by eye
    /// and pushes the buttons into the screen's far corners.
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// The phone's body text size, which the captions follow until a size
    /// is chosen (see `LiveCaptionViewModel.phoneBodySize`).
    @ScaledMetric(relativeTo: .body) private var phoneBodySize: Double = 17

    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.colorSchemeContrast) private var contrast
    private var theme: CaptionTheme { CaptionTheme(viewModel.display.theme, system: systemScheme, contrast: contrast) }
    private var solidControls: Bool { reduceTransparency || contrast == .increased || theme.boxesNumbers }

    /// The saved display settings with a pinch in progress applied, so the
    /// text grows under the fingers and only the final size is saved.
    private var liveDisplay: DisplayPreferences {
        var display = viewModel.display
        display.fontSize = DisplayPreferences.fontSize(display.fontSize, scaledBy: pinchScale)
        return display
    }

    private var pinchToResize: some Gesture {
        MagnifyGesture()
            .updating($pinchScale) { value, state, _ in
                state = value.magnification
            }
            .onEnded { value in
                revealControls()
                let size = DisplayPreferences.fontSize(viewModel.display.fontSize, scaledBy: value.magnification)
                guard size != viewModel.display.fontSize else { return }
                viewModel.display.fontSize = size
                fontSizeTrigger += 1
            }
    }

    private var watchesBattery: Bool {
        BatteryAdvisor.watches(viewModel.phase, soundsOnly: viewModel.pipeline.soundsOnlyShown)
    }

    private var keepsScreenAwake: Bool {
        // The home computer's backup downloads outside the captions, often
        // while they are stopped or failed, and like any model download it
        // stalls once the phone locks (see `ScreenAwakePolicy`).
        // A call rings or goes on: the words must stay in sight.
        viewModel.backupModelProgress != nil || viewModel.calls.currentCall != nil || viewModel.calls.ringingCall != nil || ScreenAwakePolicy.shouldKeepAwake(
            phase: viewModel.phase,
            keepAwakeWhileListening: viewModel.display.keepScreenAwake,
            lastActivityAt: viewModel.lastCaptionActivityAt,
            now: max(awakeClock, viewModel.lastCaptionActivityAt ?? 0),
            isOnCharger: battery.isOnCharger
        )
    }

    /// When the install stops opening, while the screen should say so.
    private var installExpiryToWarn: Date? {
        guard !installExpiryDismissed, let expiresAt = installExpiry.expiresAt,
              InstallExpiry.shouldWarn(expiresAt: expiresAt, now: Date(timeIntervalSince1970: awakeClock))
        else { return nil }
        return expiresAt
    }

    var presentation: PhasePresentation {
        viewModel.calls.currentCall != nil && viewModel.phase.isListening ? .duringCall : phasePresentation
    }

    private var phasePresentation: PhasePresentation {
        PhasePresentation(
            phase: viewModel.phase,
            engine: viewModel.pipeline.activeEngineKind,
            interruptedBySystem: viewModel.isInterruptedBySystem,
            scheduledRetry: viewModel.pipeline.scheduledRetry,
            downloadSecondsRemaining: viewModel.pipeline.downloadSecondsRemaining,
            pausedForSpeech: viewModel.captionsHeldForSpeech,
            coveringForCloud: viewModel.pipeline.isCoveringForCloud,
            coveredEngine: viewModel.settings.engine,
            coverReason: viewModel.pipeline.coverReason,
            coverDetail: viewModel.pipeline.coverDetail,
            offerBackup: viewModel.phase.failure?.engineUnavailability?.kind == .homeServerUnreachable
                && BackupModel.shouldOffer(after: .homeServerUnreachable, status: viewModel.backupModelStatus, spoken: viewModel.settings.spokenLanguage, variant: viewModel.settings.whisperModelVariant, memoryBytes: DeviceModelTable.memoryBytes),
            spokenLanguage: viewModel.settings.spokenLanguage,
            network: viewModel.pipeline.observedNetwork,
            soundsOnly: viewModel.isListeningForSoundsOnly,
            soundsOnlyRequested: soundsOnlyRequested,
            builtInOffered: builtInOffered,
            modelGettingReady: viewModel.pipeline.waitingModelGettingReady,
            starterCover: viewModel.pipeline.coversWithStarter,
            modelJustReady: showingModelReady,
            pausedForRecording: viewModel.captionsHeldForRecording,
            soundAlertsPaused: viewModel.soundAlertsPausedForRecording
        )
    }

    private var soundsOnlyRequested: Bool {
        viewModel.pipeline.soundsOnlyShown || viewModel.pipeline.soundsOnlyWaitsForCall
    }

    /// Apple's recognizer can caption while the model waits for Wi-Fi.
    private var builtInOffered: Bool {
        viewModel.builtInWhileWaitingOffer == .builtInOrCellularDownload
    }

    /// How far the bottom of the transcript, and the "jump to latest"
    /// pill when it's showing, sit above the screen's bottom edge: the
    /// measured control bar's height while it's visible, or just enough
    /// for the small reveal handle once it's hidden. The two used to
    /// disagree — the pill kept the full control-bar gap even once the
    /// bar itself had slid away, leaving it floating with an empty stretch
    /// of screen under it instead of sitting near the handle.
    private var reservedBottomSpace: CGFloat {
        if foldSplit != nil { return 16 }
        return controlsHidden ? 56 : controlBarHeight + 16
    }

    /// A conversation with more lines than fit on screen, pinned to the
    /// newest one, always has an oldest visible line scrolling out past
    /// the top edge — the same as any chat app with no separate top bar.
    /// At the largest text size that line can reach the status bar before
    /// it's gone, so this fades it out first rather than letting it collide
    /// with the clock and battery icons. Applied to `transcript` as a
    /// `.mask`, not drawn as an overlay tinted like the background: a
    /// keyword highlight or a colored number scrolling through here fades
    /// to true transparency instead of washing out toward the background's
    /// own color.
    ///
    /// On iOS 26 the lines fade out under the control bar too, as the
    /// system's own bars do there: the bar covers them, but around its
    /// rounded ends and under it whole words still stood at the edge of the
    /// screen. The newest line rests above the bar and never fades.
    private func scrollFadeMask(top: Bool) -> some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                .frame(height: top ? (verticalSizeClass == .compact || showsCallStrip ? 16 : 90) : 0)
            Color.black
            if fadesUnderBar {
                let reserved = reservedBottomSpace
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: min(Self.underBarFade, reserved))
                Color.clear
                    .frame(height: max(0, reserved - Self.underBarFade))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea(edges: .top)
    }

    private static let underBarFade: CGFloat = 40

    /// Not where the bar is drawn solid: Increase Contrast and Reduce
    /// Transparency ask for a plain edge. Not while following the newest
    /// line either: a scroll too small to stop following would fade it.
    private var fadesUnderBar: Bool {
        guard #available(iOS 26.0, *) else { return false }
        return !solidControls && foldSplit == nil && !isPinnedToBottom
    }

    /// The banners' strip on a screen `screen` points tall (see `BannerStrip`).
    /// Sized against the bar as it shows, not hidden, so the strip holds
    /// still while the bar slides in and out.
    private func bannerStripHeight(screen: CGFloat) -> CGFloat {
        let bar = foldSplit != nil ? 16 : controlBarHeight + 16
        return BannerStrip.height(banners: bannerHeight, screen: screen, controlBar: bar, fontSize: liveDisplay.fontSize)
    }

    private func bannerStripMask(cutOff: Bool) -> some View {
        VStack(spacing: 0) {
            Color.black
            LinearGradient(colors: [.black, .black.opacity(0.25)], startPoint: .top, endPoint: .bottom)
                .frame(height: cutOff ? 28 : 0)
        }
    }

    /// The screen itself: captions, banners and the control bar.
    private var screen: some View {
        ZStack(alignment: .bottom) {
            // Above the captions, pushing them down, not drawn over them:
            // over the lines, their words showed through a banner and
            // around the yellow pill, letters on letters. A few at once, at
            // large text on a small phone, took all the room on Android and
            // left no line of the captions: past about half they scroll.
            // A ScrollView takes all the room it is offered, so the strip is
            // sized to the banners it holds: ViewThatFits left an empty
            // strip half the screen tall over the captions.
            // The strip also leaves the captions room for two lines above
            // the control bar: capped at 55% of the screen alone, at the
            // largest text on an iPhone SE it and the bar covered every
            // line (run 46272079225). A strip shorter than its banners
            // shows its scroll bar and fades at the bottom, so the rest
            // of the warning reads as there to scroll to.
            VStack(spacing: 0) {
                callStrip
                GeometryReader { space in
                    let strip = bannerStripHeight(screen: space.size.height)
                    let cutOff = BannerStrip.isCutOff(banners: bannerHeight, shown: strip)
                    VStack(spacing: 0) {
                        ScrollViewReader { reader in
                            ScrollView {
                                topBanners
                                    .id("bannerTop")
                                    .background {
                                        GeometryReader { banners in
                                            Color.clear
                                                .onAppear { bannerHeight = banners.size.height }
                                                .onChange(of: banners.size.height) { _, height in bannerHeight = height }
                                        }
                                    }
                            }
                            .scrollBounceBehavior(.basedOnSize)
                            .scrollIndicators(cutOff ? .visible : .automatic)
                            // A change in either direction fires the trigger. Turning
                            // Reduce Motion on while clipped must leave it untouched.
                            .scrollIndicatorsFlash(trigger: bannerIndicatorFlash)
                            .onChange(of: cutOff) { _, clipped in
                                if clipped && !reduceMotion { bannerIndicatorFlash.toggle() }
                            }
                            .onChange(of: visibleSoundAlert?.id) { _, id in
                                if id != nil { reader.scrollTo("bannerTop", anchor: .top) }
                            }
                        }
                        .mask(bannerStripMask(cutOff: cutOff))
                        .frame(height: strip)
                        // The fade keeps the top line clear of the clock; under
                        // a banner the captions start below it, and the fade
                        // only hid the one line there was room for.
                        transcript
                            .simultaneousGesture(pinchToResize)
                            .mask {
                                if viewModel.segments.isEmpty { Color.black } else { scrollFadeMask(top: strip <= 0) }
                            }
                    }
                }
            }
            .padding(captionsPadding)

            if pinchScale != 1 {
                Text(tr("גודל טקסט %1", "Text size %1", args: ["\(Int(liveDisplay.fontSize))"]))
                    .font(.headline.monospacedDigit())
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .modifier(CaptionToolSurface(theme: theme, solid: solidControls, interactive: false))
                    .foregroundStyle(theme.chrome)
                    .frame(maxHeight: .infinity, alignment: .center)
                    .padding(captionsPadding)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }

            if !isPinnedToBottom && !viewModel.segments.isEmpty {
                jumpToLatestPill
                    .padding(.bottom, reservedBottomSpace)
                    .padding(captionsPadding)
                    .transition(.banner(from: .bottom, reduceMotion: reduceMotion))
            }

            bottomPanel
                .padding(controlsPadding)

            if controlsHidden, viewModel.calls.ringingCall == nil {
                showControlsButton
                    .padding(controlsPadding)
                    .transition(.opacity)
            }
        }
        // A modifier, not a ZStack layer: a plain sibling that ignores the
        // safe area expands the whole ZStack's proposed size for every
        // other child too. `.background()` sizes itself to the real
        // content instead, so only this one layer spills past it.
        .background(theme.background.ignoresSafeArea())
        // Without this, the idle clock starts at this view's own init,
        // which can run measurably before she can actually see the
        // screen (permission prompts, a model still loading). If the
        // first caption line only lands after that head start already
        // used up the idle window, the bar could vanish the instant it
        // appears, before she's had any chance to see or use it.
        .onAppear { revealControls() }
        .simultaneousGesture(TapGesture().onEnded { revealControls() })
        .modifier(HardwareKeyboardTracking(connected: $hardwareKeyboardConnected, onConnect: revealControls))
        .task(id: viewModel.isListening) {
            while !Task.isCancelled {
                updateControlsVisibility()
                try? await Task.sleep(for: .seconds(1))
            }
        }
        // Captions reach VoiceOver and braille displays line by line; a
        // reader who can't see these two banners would never learn that
        // saving stopped or that captions now come through another microphone.
        // Also when the screen first appears with one already up: on a full
        // phone saving can fail before the caption screen exists, and
        // settings that can't be read are said from launch on. The saving
        // one is said again whenever its reason changes while it stays up
        // (settings that can't be read, then a full phone): the banner
        // stays, only its words change.
        .announcingEachChange(of: viewModel.savingTrouble.spoken, alsoWhenFirstShown: true)
        .announcing(microphoneDropAnnouncement, whenTurningTrue: viewModel.microphoneDrop.title != nil, alsoWhenFirstShown: true)
        .announcing(routedElsewhereAnnouncement, whenTurningTrue: viewModel.routedElsewhere != nil, alsoWhenFirstShown: true)
        .onChange(of: installExpiryToWarn != nil, initial: true) { _, due in
            guard due else { return }
            if scenePhase == .active {
                Announcement.post(installExpiryAnnouncement)
            } else {
                installExpiryAnnouncementWaiting = true
            }
        }
        .announcing(viewModel.listeningCut?.text() ?? "", whenTurningTrue: viewModel.listeningCut != nil, alsoWhenFirstShown: true)
        .onChange(of: viewModel.repeatNotHeard) { _, text in
            if let text { Announcement.post(text) }
        }
        // Each new battery warning, a critical one after a low one too: the
        // banner only buzzed, and a reader who can't see it missed that the
        // phone may shut down.
        .onChange(of: battery.warningCount) { _, _ in
            guard let warning = battery.notice?.warning else { return }
            let text = NSAttributedString(string: BatteryBanner.spoken(warning), attributes: [.accessibilitySpeechQueueAnnouncement: true])
            UIAccessibility.post(notification: .announcement, argument: text)
        }
        .overlay {
            // Removed rather than fed nil while covered, so closing the
            // covering screen doesn't replay the last flash.
            if !isCoveredByAlertScreen {
                AlertFlashOverlay(alert: viewModel.currentScreenSoundAlert, standIn: viewModel.flashInsteadOfBuzz, ring: viewModel.calls.ringCue)
            }
        }
        .preferredColorScheme(theme.preferredScheme)
    }

    private struct KeywordPillTimer: Hashable {
        let id: UUID
        let seconds: Double
        let voiceOverRunning: Bool
    }

    private struct SoundBannerTimer: Hashable {
        let id: UUID?
        let voiceOverRunning: Bool
    }

    private var keywordPillTimer: KeywordPillTimer? {
        guard let hit = visibleKeywordHit else { return nil }
        let seconds = KeywordPill.visibleSeconds(for: hit, speaker: viewModel.speakerName(for: hit), accessibilitySize: dynamicTypeSize.isAccessibilitySize)
        return KeywordPillTimer(id: hit.id, seconds: seconds, voiceOverRunning: voiceOverRunning)
    }

    /// The banners over the top of the captions: a sound, a word from the
    /// list, and the warnings that stay until tapped.
    private var topBanners: some View {
        VStack(spacing: 8) {
            // A doorbell or smoke alarm lasts seconds; the warnings below
            // stay until tapped and, at large text sizes, can fill the
            // screen, so the sound comes first (as in `alertOverlay`).
            // The same sound once: as heard while away, with its time,
            // rather than as heard just now. An older banner, kept up by
            // VoiceOver, stays beside it.
            if let alert = visibleSoundAlert, !viewModel.awaySoundsShown.contains(where: { $0.alert.id == alert.id }) {
                SoundAlertBanner(alert: alert) {
                    withAnimation(reduceMotion ? nil : .default) { visibleSoundAlert = nil }
                    viewModel.dismissSoundAlert(id: alert.id)
                }
                .transition(.banner(from: .top, reduceMotion: reduceMotion))
            }
            // The one warning that a smoke alarm may go unheard: first after
            // the sound heard just now (which lasts seconds), and before what
            // was heard while away (which stays until closed), so at large
            // text it is never pushed below the visible part.
            if viewModel.pipeline.soundAlertsNotWorking {
                SoundAlertsNotWorkingBanner(microphoneSilent: viewModel.pipeline.soundsOnlyMicrophoneSilent, claim: viewModel.claimSoundAlertsWarningAnnouncement)
                    .transition(.banner(from: .top, reduceMotion: reduceMotion))
            }
            // Each different sound heard while away has its own banner,
            // the most important first, so a baby crying isn't lost behind
            // the doorbell that came after it.
            ForEach(viewModel.awaySoundsShown, id: \.alert.id) { away in
                AwaySoundBanner(heard: away) {
                    withAnimation(reduceMotion ? nil : .default) {
                        // Closing it closes that sound: its own banner, kept
                        // behind it, came back without the time.
                        if visibleSoundAlert?.id == away.alert.id {
                            visibleSoundAlert = nil
                            viewModel.dismissSoundAlert(id: away.alert.id)
                        }
                        viewModel.closeAwaySound(id: away.alert.id)
                    }
                }
                .transition(.banner(from: .top, reduceMotion: reduceMotion))
            }
            if viewModel.showsAwayAlertsWarning, let reach = viewModel.notificationReach {
                AwayAlertsBlockedBanner(reach: reach, claim: viewModel.claimAwayAlertsWarningAnnouncement)
                    .transition(.banner(from: .top, reduceMotion: reduceMotion))
            }
            if let hit = visibleKeywordHit {
                let line = viewModel.segments.first { $0.id == hit.segmentID }
                KeywordHitPill(hit: hit, speakerName: viewModel.speakerName(for: hit), line: line?.text, languageCode: line?.languageCode(orCurrent: viewModel.settings.languageCode) ?? viewModel.settings.languageCode) {
                    withAnimation(reduceMotion ? nil : .default) { visibleKeywordHit = nil }
                }
                    .transition(.banner(from: .top, reduceMotion: reduceMotion))
            }
            if let expiresAt = installExpiryToWarn {
                InstallExpiryBanner(expiresAt: expiresAt, now: Date(timeIntervalSince1970: awakeClock)) {
                    withAnimation(reduceMotion ? nil : .default) { installExpiryDismissed = true }
                }
                .transition(.banner(from: .top, reduceMotion: reduceMotion))
            }
            if let message = viewModel.helperMessageURL {
                HelperMessageButton(message: message)
                    .transition(.banner(from: .top, reduceMotion: reduceMotion))
            }
            if viewModel.showsHomeServerUpdateBanner {
                HomeServerUpdateBanner(claim: viewModel.claimHomeServerUpdateAnnouncement, behindSettings: showingSettings) {
                    withAnimation(reduceMotion ? nil : .default) { viewModel.dismissHomeServerUpdate() }
                }
                .transition(.banner(from: .top, reduceMotion: reduceMotion))
            }
            if viewModel.savingTrouble.shouldShow {
                SavingTroubleBanner(title: viewModel.savingTrouble.shownTitle, detail: viewModel.savingTrouble.shownDetail) {
                    withAnimation(reduceMotion ? nil : .default) { viewModel.dismissSavingTrouble() }
                }
                .transition(.banner(from: .top, reduceMotion: reduceMotion))
            }
            if let title = viewModel.microphoneDrop.title {
                MicrophoneDropBanner(title: title, detail: MicrophoneDropNotice.detail(listening: viewModel.captionsAreRunning)) {
                    withAnimation(reduceMotion ? nil : .default) { viewModel.dismissMicrophoneDrop() }
                    showingMicPicker = true
                } onDismiss: {
                    withAnimation(reduceMotion ? nil : .default) { viewModel.dismissMicrophoneDrop() }
                }
                .transition(.banner(from: .top, reduceMotion: reduceMotion))
            }
            if let routed = viewModel.routedElsewhere {
                MicrophoneDropBanner(title: routed.title, detail: routed.detail) {
                    withAnimation(reduceMotion ? nil : .default) { viewModel.dismissRoutedElsewhere() }
                    showingMicPicker = true
                } onDismiss: {
                    withAnimation(reduceMotion ? nil : .default) { viewModel.dismissRoutedElsewhere() }
                }
                .transition(.banner(from: .top, reduceMotion: reduceMotion))
            }
            if let notHeard = viewModel.repeatNotHeard {
                RepeatNotHeardBanner(text: notHeard) {
                    withAnimation(reduceMotion ? nil : .default) { viewModel.dismissRepeatNotHeard() }
                }
                .transition(.banner(from: .top, reduceMotion: reduceMotion))
            }
            if let cut = viewModel.listeningCut {
                ListeningCutBanner(text: cut.text()) {
                    withAnimation(reduceMotion ? nil : .default) { viewModel.dismissListeningCut() }
                }
                .transition(.banner(from: .top, reduceMotion: reduceMotion))
            }
            if let notice = battery.notice {
                BatteryBanner(notice: notice) {
                    withAnimation(reduceMotion ? nil : .default) { battery.dismiss() }
                }
                .transition(.banner(from: .top, reduceMotion: reduceMotion))
            }
            awayJumpButton
        }
        .padding(.horizontal, 16)
        .padding(.top, hasTopBanner ? 8 : 0)
        .padding(.bottom, hasTopBanner ? 4 : 0)
        .animation(reduceMotion ? nil : .default, value: battery.notice)
    }

    private var hasTopBanner: Bool {
        visibleSoundAlert != nil || !viewModel.awaySoundsShown.isEmpty || visibleKeywordHit != nil || installExpiryToWarn != nil
            || viewModel.savingTrouble.shouldShow || viewModel.microphoneDrop.title != nil || battery.notice != nil
            || viewModel.routedElsewhere != nil
            || viewModel.listeningCut != nil
            || viewModel.repeatNotHeard != nil
            || viewModel.pipeline.soundAlertsNotWorking
            || viewModel.showsAwayAlertsWarning
            || viewModel.showsHomeServerUpdateBanner
            || (awayMark != nil && viewModel.awayCatchUp.offersJump(in: viewModel.segments))
    }

    /// The first half of what reacts to what happens: Siri requests,
    /// alerts and new lines. Split from `reactingScreen` because Swift 6.4
    /// (Xcode 27) gave up type-checking the two as one chain.
    private var earlyReactingScreen: some View {
        screen
        .task(id: PendingAppAction.shared.serial) {
            // One hook for both the first appearance and every later Siri
            // request, so a request that launched the app is handled once
            // and in order. The work runs in its own task: a new request
            // changing `serial` cancels this closure, and that must not
            // cancel a model download that is halfway through.
            let pending = PendingAppAction.shared.takeAll()
            let isFirstAppearance = viewModel.takeFirstAppearance()
            guard isFirstAppearance || !pending.isEmpty else { return }
            Task {
                await viewModel.handle(pending: pending, isFirstAppearance: isFirstAppearance)
            }
        }
        .handsBackSoundBanner(afterCovering: isCoveredByAlertScreen, viewModel: viewModel, banner: $visibleSoundAlert)
        .onChange(of: viewModel.screenSoundAlert?.id) { _, _ in
            // Only an alert still within its banner time: one heard while
            // the app was away reaches this when she comes back to it.
            guard let alert = viewModel.currentScreenSoundAlert else { return }
            if !isCoveredByAlertScreen, alert.takesBanner(from: visibleSoundAlert) {
                withAnimation(reduceMotion ? nil : .default) { visibleSoundAlert = alert }
            }
            cueSoundAlert(alert)
        }
        // A sound heard with a more important one has no banner of its own
        // but still buzzes and is read out.
        .onChange(of: viewModel.pipeline.ownCueSerial) { _, _ in
            let alerts = viewModel.pipeline.takeOwnCueSoundAlerts()
            guard viewModel.isAppActive else { return }
            if let loudest = OwnCueBuzz.pick(from: alerts, mayBuzz: viewModel.pipeline.mayBuzz) {
                vibrate(.pattern(for: loudest.event.importance), importance: loudest.event.importance)
            }
            for alert in alerts { cueSoundAlert(alert, queued: true, buzz: false) }
        }
        // With VoiceOver the banner and pill stay until closed or replaced:
        // see `AlertOverlay`.
        .task(id: SoundBannerTimer(id: visibleSoundAlert?.id, voiceOverRunning: voiceOverRunning)) {
            guard let alert = visibleSoundAlert,
                  let left = AlertBannerTimer.hidesAfter(viewModel.bannerSecondsLeft(for: alert), voiceOverRunning: voiceOverRunning)
            else { return }
            try? await Task.sleep(for: .seconds(left))
            if Task.isCancelled { return }
            if visibleSoundAlert?.id == alert.id {
                withAnimation(reduceMotion ? nil : .default) { visibleSoundAlert = nil }
            }
        }
        .onChange(of: viewModel.keywordHits.last?.id) { _, _ in
            // Every line with the word keeps its highlight; the buzz, pill
            // and announcement don't repeat for each mention at the table.
            guard let hit = viewModel.claimAttentionForNewKeywordHits() else { return }
            if !isCoveredByAlertScreen {
                keywordHitShownAt = Date()
                withAnimation(reduceMotion ? nil : .default) { visibleKeywordHit = hit }
            }
            vibrate(.keyword)
            announceHeardWord(hit)
        }
        .task(id: keywordPillTimer) {
            guard let timer = keywordPillTimer,
                  let left = AlertBannerTimer.hidesAfter(KeywordPill.secondsLeft(total: timer.seconds, elapsed: Date().timeIntervalSince(keywordHitShownAt)), voiceOverRunning: timer.voiceOverRunning)
            else { return }
            try? await Task.sleep(for: .seconds(left))
            if Task.isCancelled { return }
            if visibleKeywordHit?.id == timer.id {
                withAnimation(reduceMotion ? nil : .default) { visibleKeywordHit = nil }
            }
        }
        .modifier(PhaseNews(
            step: viewModel.phase.step,
            stepsReached: viewModel.stepsReachedCount,
            stepChanged: { updateControlsVisibility() },
            discardSteps: { _ = viewModel.takeStepsReached() },
            announceSteps: { announceStepsReached() }
        ))
        .modifier(ModelReadyNotice(handOvers: viewModel.pipeline.builtInHandOvers, showing: $showingModelReady) {
            announceAlert(tr("המודל מוכן, הכתוביות ממשיכות איתו", "The model is ready, captions continue with it"))
        })
        .onChange(of: isPinnedToBottom) { _, _ in
            updateControlsVisibility()
        }
        // The spacer under the lines changes size with the bar; the newest
        // line is brought back above it once that layout has happened.
        .onChange(of: controlsHidden) { _, _ in
            scrollToLatestAfterLayout()
        }
        .onChange(of: controlBarHeight) { _, _ in
            scrollToLatestAfterLayout()
        }
        .onChange(of: isCoveredBySheet) { _, covered in
            if !covered { revealControls() }
        }
        .onChange(of: viewModel.segments.count) { _, _ in
            noteSpeechActivity()
            // A new line whose text happens to equal the previous one ("yes",
            // then "yes" again) doesn't change the last line's text, so it
            // has to scroll here too or it lands below the fold.
            scrollToLatestIfPinned()
        }
        .onChange(of: viewModel.segments.last?.text) { _, _ in
            noteSpeechActivity()
            scrollToLatestIfPinned()
        }
        .onChange(of: viewModel.committedLineCount) { _, _ in
            announceNewLines()
        }
        // Bigger text or a turned phone reflows every line; following the
        // newest one, it has to be brought back into view without waiting
        // for the next word.
        .modifier(OnReflow(
            fontSize: viewModel.display.fontSize,
            horizontal: horizontalSizeClass,
            vertical: verticalSizeClass,
            typeSize: dynamicTypeSize,
            action: scrollToLatestIfPinned
        ))
        .onChange(of: viewModel.segments.isEmpty) { _, empty in
            if empty {
                isPinnedToBottom = true
                userIsScrolling = false
                userScrollEndedAt = 0
                scrollProxy?.scrollTo("caption-welcome", anchor: .top)
            }
            announceNewLines()
        }
    }

    /// Everything that reacts to what happens: the first half above, then
    /// the battery, the screen lock, the phase and the app coming and going.
    private var reactingScreen: some View {
        earlyReactingScreen
        // Also while captions fail and retry, or wait to come back with the
        // microphone on for sound alerts alone: a night of that runs the
        // battery down too (see `BatteryAdvisor.watches`).
        .onChange(of: watchesBattery, initial: true) { _, watching in
            battery.onWarning = { [viewModel] warning in
                viewModel.batteryWarningRaised(warning)
            }
            battery.onCleared = { [viewModel] in
                viewModel.batteryCleared()
            }
            battery.setActive(watching)
        }
        .onChange(of: keepsScreenAwake, initial: true) { _, keep in
            UIApplication.shared.isIdleTimerDisabled = keep
        }
        .modifier(ClosesSettings(trigger: viewModel.soundsOnlyStarts, isShowing: $showingSettings))
        .task(id: viewModel.isListening) { await tickAwakeClock() }
        // Only a warning arriving: plugging in, closing the banner or
        // stopping captions took it away with the same buzz, read as
        // something new gone wrong.
        .sensoryFeedback(.warning, trigger: battery.warningCount) { _, _ in battery.notice != nil }
        .sensoryFeedback(.selection, trigger: fontSizeTrigger)
        .onChange(of: scenePhase, initial: true) { _, phase in
            // Inactive is Control Center pulled down, a call banner, or the
            // moment on the way to locking: the captions are still on
            // screen, or about to be put away, which background will say.
            // Counting it as away posted phone notifications over an app
            // she was looking at.
            guard phase != .inactive else { return }
            viewModel.sceneActivityChanged(isActive: phase == .active)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                // The clock may have slept with the app; and a dismissed
                // expiry warning comes back each time the app is opened.
                awakeClock = Date().timeIntervalSince1970
                installExpiryDismissed = false
                if installExpiryAnnouncementWaiting {
                    installExpiryAnnouncementWaiting = false
                    if installExpiryToWarn != nil { Announcement.post(installExpiryAnnouncement) }
                }
                // Before the retry below changes the phase: a stop seen
                // on the way back is said as it was. Steps reached while
                // away count as away, even when the screen hears of them
                // only now.
                _ = stopAnnouncer.stepsReached(viewModel.takeStepsReached(), active: false)
                sayStopOrReturn(stopAnnouncer.comingBack(to: viewModel.phase.step))
            }
            if phase == .active, case .failed(let failure) = viewModel.phase,
               failure.engineUnavailability?.kind != .notEnoughStorage {
                // Coming back from the system Settings app after granting
                // a permission: try again without making them tap. A full
                // phone is rechecked by the view model, which only retries
                // once there is room. Not the person's start, so it leaves a
                // pause by hand alone.
                Task { await viewModel.retryComingBack() }
            }
            if phase == .background {
                viewModel.persistHistory(ended: false)
            }
        }
    }

    /// Ticks whether or not captions run: the screen lock needs it while
    /// listening, and the install-expiry warning must still appear on a
    /// screen left paused or failed for a day.
    private func tickAwakeClock() async {
        while !Task.isCancelled {
            awakeClock = Date().timeIntervalSince1970
            try? await Task.sleep(for: .seconds(30))
        }
    }

    /// The screen, told the phone's body text size as it changes. Its own
    /// property: one more step on `reactingScreen` was more than the
    /// compiler could type-check in time.
    private var followingScreen: some View {
        reactingScreen
            .modifier(FoldSplitReader(split: $foldSplit))
            .onChange(of: phoneBodySize, initial: true) { _, size in
                viewModel.phoneBodySize = size
            }
    }

    var body: some View {
        followingScreen
        .modifier(MeasuresLowScreen())
        .sheet(item: $openedConversation) { opened in
            NavigationStack {
                HistoryDetailView(viewModel: viewModel, sessionID: opened.id, initialLineID: opened.lineID) {
                    // Renamed or deleted from inside: the card follows.
                    Task { await viewModel.loadRecentConversation() }
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(tr("סגירה", "Close")) { openedConversation = nil }
                            .keyboardShortcut(.cancelAction)
                    }
                }
            }
            .alertOverlay(for: viewModel)
            .pageSized()
        }
        .sheet(isPresented: $showingMicPicker) {
            MicPickerView(viewModel: viewModel)
                .alertOverlay(for: viewModel)
                .pageSized()
        }
        .sheet(isPresented: $showingSettings, onDismiss: { settingsFocus = nil }) {
            SettingsView(viewModel: viewModel, focus: settingsFocus)
                .alertOverlay(for: viewModel)
                .pageSized()
        }
        .sheet(isPresented: $showingTypeToSpeak) {
            TypeToSpeakView(viewModel: viewModel)
                .alertOverlay(for: viewModel)
                .pageSized()
        }
        .modifier(OutsideRequests(viewModel: viewModel, showBigText: presentBigText, showCaptions: bringCaptionsToFront))
        .fullScreenCover(isPresented: $showingBigText) {
            BigTextView(
                text: $bigText,
                display: viewModel.display,
                canSpeak: viewModel.canSay(bigText),
                onSpeak: { viewModel.speak($0) }
            )
            .onAppear { bigTextIsUp = true }
            .onDisappear { bigTextIsUp = false }
            .alertOverlay(for: viewModel)
        }
        .sheet(item: $namingSegment) { segment in
            NameSpeakerSheet(segment: segment, viewModel: viewModel)
                .alertOverlay(for: viewModel)
                .pageSized()
        }
        .sheet(item: $fixingWordFromSegment) { segment in
            FixWordSheet(text: segment.text, languageCode: segment.languageCode(orCurrent: viewModel.settings.languageCode), fixes: viewModel.wordFixes) { fix, always in
                return viewModel.applyWordFix(fix, always: always, toLine: segment) ? .saved : .lineChanged
            }
                .alertOverlay(for: viewModel)
                .pageSized()
        }
        .confirmationDialog(
            cellularDownloadTitle,
            isPresented: $confirmingCellularDownload,
            titleVisibility: .visible
        ) {
            if builtInOffered {
                Button(tr("כתוביות עכשיו, בזיהוי הדיבור המובנה בטלפון", "Captions now, with the phone’s built-in recognition")) {
                    Task { await viewModel.captionWithBuiltInWhileWaiting() }
                }
            }
            Button(cellularDownloadButton) {
                Task { await viewModel.approveCellularDownload() }
            }
            Button(tr("לחכות ל־Wi‑Fi", "Wait for Wi‑Fi"), role: .cancel) {}
        } message: {
            Text(cellularDownloadMessage)
        }
        .asksBeforeSwitchingModel($pendingBetterModel, viewModel: viewModel)
        .confirmationDialog(
            tr("למחוק את כל הכתוביות מהמסך?", "Delete all captions from the screen?"),
            isPresented: Binding(get: { clearQuestion != nil }, set: { if !$0 { clearQuestion = nil } }),
            titleVisibility: .visible,
            presenting: clearQuestion
        ) { question in
            Button(tr("מחיקה", "Delete"), role: .destructive) { clearAfterAsking(question) }
            Button(tr("ביטול", "Cancel"), role: .cancel) {}
        } message: { question in
            Text(question.text)
        }
    }

    /// Delete keeps to what the question said when it opened. When it said
    /// the lines stay saved, they are saved first and cleared only if that
    /// worked; a save failing brings the question back, now saying saving
    /// isn't working.
    private func clearAfterAsking(_ question: ClearQuestion) {
        guard !viewModel.clear(after: question) else { return }
        let request = outsideRequest
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            guard request == outsideRequest else { return }
            clearQuestion = viewModel.clearQuestion
        }
    }

    // MARK: - Transcript

    @State private var scrollProxy: ScrollViewProxy?
    @State private var showingProblemMarked = false

    private var transcript: some View {
        transcriptScroll
            .modifier(OfferCardNews(card: offerCard))
            // Here rather than on the offer card: the card goes as soon as
            // the first caption line arrives, and would take the sheet
            // with it. Its own expression: the list is already near what
            // the type checker manages in one.
            .sheet(isPresented: $showingNameAlertForm) {
                NameAlertSheet(viewModel: viewModel)
                    .alertOverlay(for: viewModel)
                    .pageSized()
            }
            // A sheet rather than an alert: an alert can't hold the share
            // button that sends the report to whoever helps her.
            .sheet(isPresented: $showingProblemMarked) {
                ProblemMarkedSheet(viewModel: viewModel)
                    .alertOverlay(for: viewModel)
                    .pageSized()
            }
    }

    /// Stops following the newest line once the person has scrolled away
    /// from it. A line growing, or the scroll animation itself, also moves
    /// the end out of view for a moment; that used to stop the captions
    /// following part way.
    private func unpinIfReadingBack() {
        guard isPinnedToBottom, !viewModel.segments.isEmpty, scrolledByTheReaderJustNow else { return }
        lineCountWhenUnpinned = viewModel.segments.count
        withAnimation(reduceMotion ? nil : .default) { isPinnedToBottom = false }
    }

    private var scrolledByTheReaderJustNow: Bool {
        userIsScrolling || Date().timeIntervalSince1970 - userScrollEndedAt < 1
    }

    private var transcriptLineSpacing: CGFloat {
        viewModel.segments.isEmpty ? 0 : max(12, liveDisplay.fontSize * 0.6)
    }

    private struct TranscriptMeasurement: Equatable {
        let newestID: UUID
        let words: String
        let size: CGSize
        let bottomSpace: CGFloat
        let fontSize: Double
        let typeSize: DynamicTypeSize
    }

    // A late speaker heading or a mark can wrap the same words onto
    // another row. Measure once for the stack, including earlier speakers.
    private var followCaptionGrowth: some View {
        GeometryReader { stack in
            if isPinnedToBottom, pinchScale == 1, let newest = viewModel.segments.last {
                let measurement = TranscriptMeasurement(
                    newestID: newest.id, words: newest.text, size: stack.size,
                    bottomSpace: reservedBottomSpace, fontSize: viewModel.display.fontSize, typeSize: dynamicTypeSize
                )
                Color.clear.onChange(of: measurement) { old, new in
                    // Word, bar and viewport changes already follow separately.
                    guard new.size.height > old.size.height + 1,
                          new.newestID == old.newestID, new.words == old.words,
                          new.size.width == old.size.width, new.bottomSpace == old.bottomSpace,
                          new.fontSize == old.fontSize, new.typeSize == old.typeSize,
                          readingFocus.followsGrowth(
                              pinned: isPinnedToBottom, readerScrolled: scrolledByTheReaderJustNow,
                              focusedLineID: focusedLine, newestLineID: new.newestID
                          ),
                          stack.frame(in: .named(transcriptViewportSpace)).maxY > transcriptViewportHeight + 2 else { return }
                    scrollToLatestIfPinned()
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private static let sentinelHeight: CGFloat = 1

    private var transcriptScroll: some View {
        ScrollViewReader { proxy in
            ScrollView {
                TranscriptStack(lineCount: viewModel.segments.count, spacing: transcriptLineSpacing) {
                    if viewModel.segments.isEmpty {
                        emptyState
                            .id("caption-welcome")
                    } else {
                        // Captions start by themselves at launch, so the
                        // card went with the empty screen at the first
                        // line, a few seconds in, before she had read it.
                        // Above the first line it stays until its X, until
                        // it is opened or the captions are cleared.
                        if let recent = viewModel.recentConversation {
                            recentConversationCard(recent)
                        }
                        if firstDrawnIndex > 0 {
                            earlierLinesNote
                        }
                    }
                    let mark = awayMark
                    let slots = speakerSlots
                    ForEach(onScreenLines, id: \.segment.id) { index, segment in
                        transcriptRow(index: index, segment: segment, awayMark: mark, slots: slots)
                    }
                    if !viewModel.segments.isEmpty, let crashOffer = modelLoadCrashOption {
                        modelLoadCrashCard(running: crashOffer.running, lighter: crashOffer.lighter)
                    } else if !viewModel.segments.isEmpty, let fitOffer = modelFitOption {
                        modelFitOfferCard(fitOffer)
                    }
                    // A sentinel at the very end: while it's on screen the
                    // reader is at the bottom and auto-scroll stays on;
                    // once they scroll up to re-read, it leaves and we
                    // stop yanking the view away from them.
                    // Room for the buttons above it, so following the
                    // newest line keeps that line clear of them.
                    // Less one of the two line gaps, before this and before
                    // the sentinel: at the largest text the two spent 77
                    // points above the bar. Without either, the newest line
                    // ended under the bar, which sits above the screen's
                    // bottom edge.
                    Color.clear
                        .frame(height: max(0, reservedBottomSpace - transcriptLineSpacing))
                    Color.clear
                        .frame(height: Self.sentinelHeight)
                        .id("bottom-sentinel")
                        // The stack is rebuilt when the transcript grows past
                        // the whole-list limit, and the new sentinel appears
                        // by itself: only her own scroll back to the end
                        // pins again then, not that.
                        .onAppear {
                            guard isPinnedToBottom || scrolledByTheReaderJustNow else { return }
                            withAnimation(reduceMotion ? nil : .default) { isPinnedToBottom = true }
                        }
                        .onDisappear { unpinIfReadingBack() }
                        // A short transcript is built whole, so the sentinel
                        // never leaves and onDisappear never comes; before
                        // iOS 18 nothing else says she scrolled up.
                        .onEndEdgeInViewport(height: transcriptViewportHeight) { distance, movedUp in
                            if movedUp, distance > 40 {
                                unpinIfReadingBack()
                            } else if distance <= 2, !isPinnedToBottom {
                                withAnimation(reduceMotion ? nil : .default) { isPinnedToBottom = true }
                            }
                        }
                }
                .background { followCaptionGrowth }
                .padding(.horizontal, 20)
                .padding(.top, viewModel.segments.isEmpty ? 0 : 24)
                // VoiceOver moved back to an earlier line: stop following, as
                // a finger's scroll up does; the jump-to-newest button brings
                // it back. Here rather than on the screen's long chain, which
                // the compiler could no longer type-check.
                .onChange(of: focusedLine) { _, line in
                    let newest = viewModel.segments.last?.id
                    readingFocus.moved(to: line, newestLineID: newest)
                    guard isPinnedToBottom, CaptionLayout.readsBack(focusedLineID: line, newestLineID: newest) else { return }
                    lineCountWhenUnpinned = viewModel.segments.count
                    withAnimation(reduceMotion ? nil : .default) { isPinnedToBottom = false }
                }
                .frame(maxWidth: horizontalSizeClass == .regular ? CaptionLayout.tabletMaxWidth : .infinity)
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("transcriptScroll")
                .modifier(captionRotors)
            }
            .scrollIndicators(viewModel.segments.isEmpty ? .automatic : .hidden)
            .coordinateSpace(name: transcriptViewportSpace)
            .background(
                GeometryReader { geometry in
                    Color.clear
                        .onAppear { transcriptViewportHeight = geometry.size.height }
                        .onChange(of: geometry.size) { _, size in
                            transcriptViewportHeight = size.height
                            followNewestAfterResize()
                        }
                }
            )
            // The sentinel alone stopped telling: on iOS 26 and 27 the
            // lazy list kept it alive past the screen's edge, its
            // onDisappear never came, and each new line pulled a person
            // reading back down to the newest (iPhone SE and Duo, runs
            // 46292911718, 46292905767). How far the view is from the end
            // says it directly. Only a move up counts: a new line, or the
            // bar coming back, grows the room below without moving the view.
            .onScrollUpFromBottom { distance, movedUp in
                if movedUp, distance > 40 {
                    unpinIfReadingBack()
                } else if distance <= 2, !isPinnedToBottom {
                    withAnimation(reduceMotion ? nil : .default) { isPinnedToBottom = true }
                }
            }
            .onUserScroll { scrolling in
                if scrolling { revealControls() }
                // A swipe through the tips must not unpin the first caption.
                guard !viewModel.segments.isEmpty else { return }
                if !scrolling && userIsScrolling {
                    userScrollEndedAt = Date().timeIntervalSince1970
                }
                userIsScrolling = scrolling
            }
            .onAppear { scrollProxy = proxy }
        }
    }

    /// One caption line with everything a hold or a tap on it can do.
    private func captionLine(index: Int, segment: TranscriptSegment, slots: SpeakerColorSlots) -> some View {
        let name = viewModel.display.showSpeakerNames && segment.speakerClusterID != nil
            ? viewModel.displayName(for: segment) : nil
        return CaptionRow(
            segment: segment,
            speakerName: name,
            speakerSlots: slots,
            // Like a chat: the name heads a run of lines by
            // one person instead of repeating on each.
            showsSpeakerLabel: name != nil && CaptionLayout.showsSpeakerLabel(
                for: segment,
                after: index > 0 ? viewModel.segments[index - 1] : nil,
                name: viewModel.displayName(for:)
            ),
            display: liveDisplay,
            theme: theme,
            isKeywordHit: viewModel.keywordHitSegmentIDs.contains(segment.id),
            isStarred: viewModel.starredSegmentIDs.contains(segment.id),
            isUncertain: viewModel.display.markUncertainLines && CaptionConfidence.isUncertain(segment, engine: viewModel.transcribingSettings.engine, model: viewModel.transcribingSettings.whisperModelVariant),
            marksUncertainWords: viewModel.display.markUncertainLines,
            languageCode: segment.languageCode(orCurrent: viewModel.settings.languageCode),
            onAskToRepeat: viewModel.canSay(LiveCaptionViewModel.repeatRequest) ? { viewModel.askToRepeat() } : nil
        )
        .id(segment.id)
        .accessibilityFocused($focusedLine, equals: segment.id)
        // No plain-tap action on the words: a finger brushing the text while reading, or
        // handing the phone over, used to open the naming sheet and its
        // keyboard mid-conversation. Naming lives in the hold menu below.
        .contextMenu {
            let starred = viewModel.starredSegmentIDs.contains(segment.id)
            Button {
                viewModel.toggleStar(segment)
            } label: {
                Label(starred ? tr("ביטול הסימון", "Remove mark") : tr("סימון כחשובה", "Mark as important"), systemImage: starred ? "star.slash" : "star")
            }
            if viewModel.canSay(LiveCaptionViewModel.repeatRequest) {
                Button {
                    viewModel.askToRepeat()
                } label: {
                    Label(tr("לבקש שיחזרו על זה", "Ask them to repeat that"), systemImage: "arrow.counterclockwise.circle")
                }
            }
            Button {
                namingSegment = segment
            } label: {
                Label(tr("מי מדבר?", "Who is speaking?"), systemImage: "person.crop.circle.badge.questionmark")
            }
            if segment.isCommitted {
                Button {
                    fixingWordFromSegment = segment
                } label: {
                    Label(tr("תיקון מילה", "Fix a word"), systemImage: "text.badge.checkmark")
                }
            }
            Button {
                PrivateClipboard.copy(CaptionLayout.copiedText(segment.text))
            } label: {
                Label(tr("העתקה", "Copy"), systemImage: "doc.on.doc")
            }
            if let saved = viewModel.savedConversationID(holdingLineAt: index) {
                Button {
                    viewModel.persistHistory(ended: false)
                    openedConversation = OpenedConversation(id: saved, lineID: segment.id)
                } label: {
                    Label(tr("פתיחת השיחה כולה, לשיתוף או לחיפוש", "Open the whole conversation, to share or search"), systemImage: "square.and.arrow.up")
                }
            }
            Button {
                viewModel.markProblem(heldLine: segment)
                showingProblemMarked = true
            } label: {
                Label(tr("הכתוביות לא טובות? לסמן בעיה", "Captions not good? Mark a problem"), systemImage: "exclamationmark.bubble")
            }
        }
        .accessibilityActions {
            Button(viewModel.starredSegmentIDs.contains(segment.id) ? tr("ביטול הסימון", "Remove mark") : tr("סימון כחשובה", "Mark as important")) {
                viewModel.toggleStar(segment)
            }
            if viewModel.canSay(LiveCaptionViewModel.repeatRequest) {
                Button(tr("לבקש שיחזרו על זה", "Ask them to repeat that")) {
                    viewModel.askToRepeat()
                }
            }
            Button(tr("מי מדבר?", "Who is speaking?")) {
                namingSegment = segment
            }
            if segment.isCommitted {
                Button(tr("תיקון מילה", "Fix a word")) {
                    fixingWordFromSegment = segment
                }
            }
            Button(tr("העתקה", "Copy")) {
                PrivateClipboard.copy(CaptionLayout.copiedText(segment.text))
            }
            if let saved = viewModel.savedConversationID(holdingLineAt: index) {
                Button(tr("פתיחת השיחה כולה, לשיתוף או לחיפוש", "Open the whole conversation, to share or search")) {
                    viewModel.persistHistory(ended: false)
                    openedConversation = OpenedConversation(id: saved, lineID: segment.id)
                }
            }
            Button(tr("הכתוביות לא טובות? לסמן בעיה", "Captions not good? Mark a problem")) {
                viewModel.markProblem(heldLine: segment)
                showingProblemMarked = true
            }
        }
    }

    /// One slot per speaker on screen, read once per update like `awayMark`;
    /// each voice's name is looked up once, not once per line.
    private var speakerSlots: SpeakerColorSlots {
        SpeakerColorSlots(segments: viewModel.segments) { viewModel.displayName(for: $0) }
    }

    /// Where the lines said while the screen was away begin, as drawn (see
    /// `AwayCatchUp.drawnMarkIndex`). It scans the whole transcript, so the
    /// list reads it once per update rather than once per line.
    private var awayMark: (index: Int, segmentID: UUID, count: Int)? {
        let segments = viewModel.segments
        guard let index = viewModel.awayCatchUp.drawnMarkIndex(
            in: segments,
            firstDrawnIndex: firstDrawnIndex
        ) else { return nil }
        return (index, segments[index].id, viewModel.awayCatchUp.missedLineCount(in: segments))
    }

    /// A caption line, with what goes above it: the mark where the lines
    /// said while she was away begin, or the time after a quiet stretch.
    @ViewBuilder
    private func transcriptRow(index: Int, segment: TranscriptSegment, awayMark: (index: Int, segmentID: UUID, count: Int)?, slots: SpeakerColorSlots) -> some View {
        let previous = index > 0 ? viewModel.segments[index - 1] : nil
        if let awayMark, index == awayMark.index {
            awayDivider(lineCount: awayMark.count)
        } else if let previous, CaptionLayout.startsAfterQuiet(segment, previous: previous) {
            quietGapDivider(from: previous, to: segment)
        }
        captionLine(index: index, segment: segment, slots: slots)
    }

    /// The clock time the conversation picked up again, with the day when
    /// it isn't the same one.
    private func quietGapDivider(from previous: TranscriptSegment, to segment: TranscriptSegment) -> some View {
        let start = Date(timeIntervalSince1970: segment.startTimestamp)
        let sameDay = Calendar.current.isDate(start, inSameDayAs: Date(timeIntervalSince1970: previous.lastUpdateTimestamp))
        let time = start.formatted(inAppLanguage: sameDay ? .omitted : .abbreviated, time: .shortened)
        return HStack(spacing: 10) {
            Rectangle()
                .fill(theme.pendingText.opacity(0.5))
                .frame(height: 1)
            Text(time)
                .font(.system(size: max(15, liveDisplay.fontSize * 0.45), weight: .medium))
                .monospacedDigit()
                .foregroundStyle(theme.pendingText)
                .fixedSize(horizontal: true, vertical: true)
            Rectangle()
                .fill(theme.pendingText.opacity(0.5))
                .frame(height: 1)
        }
        .padding(.top, 8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tr("אחרי הפסקה, מהשעה %1", "After a break, from %1", args: ["\(time)"]))
    }

    private func awayDivider(lineCount: Int) -> some View {
        HStack(spacing: 10) {
            Text(tr("נאמר כשהאפליקציה לא הייתה על המסך · %1", "Said while the app wasn’t on the screen · %1", args: ["\(ConversationStats.linesText(lineCount))"]))
                .font(.system(size: max(15, liveDisplay.fontSize * 0.5), weight: .semibold))
                .foregroundStyle(theme.pendingText)
                .fixedSize(horizontal: false, vertical: true)
            Rectangle()
                .fill(theme.pendingText)
                .frame(height: 2)
        }
        .padding(.top, 8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tr("מכאן, מה שנאמר כשהאפליקציה לא הייתה על המסך: %1", "From here, what was said while the app wasn’t on the screen: %1", args: ["\(ConversationStats.linesText(lineCount))"]))
        // Seen only once it is inside the view: the list builds it
        // before it is, and the jump must stay until she reaches it.
        .onShownInViewport(height: max(0, transcriptViewportHeight - reservedBottomSpace)) { viewModel.acknowledgeAwayLines() }
    }

    /// Back at the newest line after a while away, a way up to where the
    /// lines she missed begin. Shown until she goes there or sees the mark.
    @ViewBuilder
    private var awayJumpButton: some View {
        if let mark = awayMark, viewModel.awayCatchUp.offersJump(in: viewModel.segments) {
            Button {
                viewModel.acknowledgeAwayLines()
                lineCountWhenUnpinned = viewModel.segments.count
                isPinnedToBottom = false
                guard let proxy = scrollProxy else { return }
                // The mark sits just above its first line: leave room for it.
                let anchor = UnitPoint(x: 0.5, y: 0.12)
                if reduceMotion {
                    proxy.scrollTo(mark.segmentID, anchor: anchor)
                } else {
                    withAnimation(.easeOut(duration: 0.25)) {
                        proxy.scrollTo(mark.segmentID, anchor: anchor)
                    }
                }
            } label: {
                Label(tr("מה שנאמר בינתיים · %1", "What was said meanwhile · %1", args: ["\(ConversationStats.linesText(mark.count))"]), systemImage: "arrow.up.to.line")
                    .font(.headline)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    // A target a shaky finger finds at any text size.
                    .frame(minHeight: 48)
                    .modifier(CaptionToolSurface(theme: theme, solid: solidControls, interactive: true))
            }
            .buttonStyle(.plain)
            .foregroundStyle(theme.chrome)
            .transition(.banner(from: .top, reduceMotion: reduceMotion))
        }
    }

    private var captionRotors: CaptionRotors {
        guard voiceOverRunning else { return CaptionRotors(starred: [], turns: []) }
        let segments = viewModel.segments
        let first = firstDrawnIndex
        let lines = segments[first...]
        let previous = first > 0 ? segments[first - 1] : nil
        return CaptionRotors(
            starred: CaptionRotor.starredLines(lines, starred: viewModel.starredSegmentIDs),
            turns: viewModel.display.showSpeakerNames ? CaptionRotor.speakerTurns(lines, after: previous, name: viewModel.displayName(for:)) : []
        )
    }

    /// The newest lines (see `CaptionLayout.onScreenLineLimit`), each with
    /// its place in the whole transcript: the speaker label looks at the
    /// line before it, even the first one drawn.
    private var onScreenLines: [(index: Int, segment: TranscriptSegment)] {
        let segments = viewModel.segments
        return segments.indices.dropFirst(firstDrawnIndex).map { ($0, segments[$0]) }
    }

    /// Where the drawn lines start. Scrolled up to re-read, they stay where
    /// they started then, so a new line doesn't take the top one away and
    /// move what she reads up a row (`CaptionLayout.firstOnScreenIndex`).
    private var firstDrawnIndex: Int {
        CaptionLayout.firstOnScreenIndex(
            lineCount: viewModel.segments.count,
            heldAt: isPinnedToBottom ? nil : CaptionLayout.firstOnScreenIndex(lineCount: lineCountWhenUnpinned)
        )
    }

    /// Above the first line drawn, once the oldest ones are no longer:
    /// one tap opens the saved conversation at the last line that went.
    @ViewBuilder
    private var earlierLinesNote: some View {
        let lastHidden = firstDrawnIndex - 1
        if let saved = viewModel.savedConversationID(holdingLineAt: lastHidden) {
            let lineID = viewModel.segments[lastHidden].id
            Button {
                viewModel.persistHistory(ended: false)
                openedConversation = OpenedConversation(id: saved, lineID: lineID)
            } label: {
                Label(tr("שורות מוקדמות יותר נשמרו. הקישו כדי לקרוא אותן", "Earlier lines were saved. Tap to read them"), systemImage: "text.bubble")
                    .font(.system(size: max(15, liveDisplay.fontSize * 0.5), weight: .semibold))
                    .foregroundStyle(theme.chrome)
                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else {
            Text(tr("שורות מוקדמות יותר כבר לא מוצגות", "Earlier lines are no longer shown"))
                .font(.system(size: max(15, liveDisplay.fontSize * 0.5)))
                .foregroundStyle(theme.pendingText)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// The lighter model to offer, when the phone has room for it (or has
    /// it already).
    private var modelFitOption: WhisperModelOption? {
        guard let option = viewModel.modelFitOfferVariant.flatMap({ WhisperModelCatalog.option(for: $0) }) else { return nil }
        let fits = WhisperModelStore().isInstalled(option.variant)
            || StorageSpaceGate.shortfallMegabytes(downloadMegabytes: option.remainingInstallMegabytes(onDiskBytes: WhisperModelStore().sizeOnDisk(of: option.variant)), availableBytes: DeviceStorage.availableBytes()) == nil
        return fits ? option : nil
    }

    var welcomeMode: CaptionWelcome {
        // A call can leave the phase on listening while the microphone is unavailable.
        CaptionWelcome(
            phase: viewModel.phase,
            interrupted: viewModel.isInterruptedBySystem,
            heldForSpeech: viewModel.captionsHeldForSpeech,
            heldForRecording: viewModel.captionsHeldForRecording,
            soundsOnly: soundsOnlyRequested || viewModel.isListeningForSoundsOnly
        )
    }

    private var emptyState: some View {
        let mode = welcomeMode
        let room = max(0, transcriptViewportHeight - reservedBottomSpace - Self.sentinelHeight)
        return VStack(alignment: .leading, spacing: 12) {
            // Model download progress stays on the status control.
            CaptionWelcomeHeader(mode: mode, statusSymbol: presentation.systemImage, theme: theme,
                                 captionSize: liveDisplay.fontSize, limitedHeight: transcriptViewportHeight > 0 && room < 360)
            // Set up weeks ago, or by a helper, Amharic is otherwise never warned about.
            if let note = SpokenLanguageNote.text(for: viewModel.settings.spokenLanguage) {
                Text(note)
                    .font(.system(size: max(17, liveDisplay.fontSize * 0.6)))
                    .foregroundStyle(theme.pendingText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("spokenLanguageNote")
            }
            // Ahead of the recent conversation: a phone that always has one
            // would otherwise never be told its model is the weak one.
            let crashOffer = modelLoadCrashOption
            let fitOffer = crashOffer == nil ? modelFitOption : nil
            let better = crashOffer == nil && fitOffer == nil && viewModel.settings.offersBetterModel() ? betterModelOption : nil
            // Each card is said once, as it appears, for a reader who can't
            // see it; the first two by `offerCard`, since they also show
            // over the lines.
            if let crashOffer {
                modelLoadCrashCard(running: crashOffer.running, lighter: crashOffer.lighter)
                    .padding(.top, 8)
            } else if let fitOffer {
                modelFitOfferCard(fitOffer)
                    .padding(.top, 8)
            } else if let better {
                betterModelOfferCard(better)
                    .padding(.top, 8)
                    .announcing(betterModelTitle, whenTurningTrue: true, alsoWhenFirstShown: true)
            }
            if let recent = viewModel.recentConversation {
                recentConversationCard(recent)
                    .padding(.top, 8)
                    .announcing(tr("השיחה מ%1 נשמרה", "The conversation from %1 was saved", args: ["\(Self.minutesAgoText(RecentConversation.minutesAgo(recent, now: Date().timeIntervalSince1970)))"]), whenTurningTrue: true, alsoWhenFirstShown: true)
            } else if mode.allowsNameOffer, crashOffer == nil, better == nil, fitOffer == nil, viewModel.listeningCut == nil, viewModel.settings.offersNameAlert {
                nameAlertOfferCard
                    .padding(.top, 8)
                    .announcing(tr("שהטלפון ירטוט כשקוראים לכם?", "Have the phone buzz when someone calls your name?"), whenTurningTrue: true, alsoWhenFirstShown: true)
            }
        }
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, minHeight: room)
    }

    /// The recommended model, when it is worth offering here: a phone too
    /// full for the download would only be sent to a status line saying so,
    /// and the model list already says how much room it needs.
    private var betterModelOption: WhisperModelOption? {
        guard let option = WhisperModelCatalog.option(for: viewModel.settings.recommendedWhisperVariant) else { return nil }
        let fits = StorageSpaceGate.shortfallMegabytes(downloadMegabytes: option.installMegabytes, availableBytes: DeviceStorage.availableBytes()) == nil
        return fits ? option : nil
    }

    /// For a phone set up when Small was the default model: most Hebrew
    /// words came out wrong, and the fix is one download away.
    private var betterModelTitle: String {
        viewModel.settings.spokenLanguage == .hebrew
            ? tr("עברית מדויקת בהרבה עם מודל אחר", "Much more accurate Hebrew with a different model")
            : tr("כתוביות מדויקות בהרבה עם מודל אחר", "Much more accurate captions with a different model")
    }

    private func betterModelOfferCard(_ option: WhisperModelOption) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Button {
                Task {
                    if await viewModel.acceptBetterModelOffer() { pendingBetterModel = option }
                }
            } label: {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "sparkles")
                        .font(.title2)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(betterModelTitle)
                            .font(.headline)
                        Text(tr("הקישו כדי להוריד את המודל ״\u{2068}%1\u{2069}״, %2, פעם אחת ב־Wi‑Fi", "Tap to download %1, %2, once over Wi‑Fi", args: ["\(option.displayName)", "\(option.sizeLabel)"]))
                            .font(.subheadline.weight(.semibold))
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button {
                withAnimation(reduceMotion ? nil : .default) { viewModel.dismissBetterModelOffer() }
            } label: {
                Image(systemName: "xmark")
                    .font(.body.weight(.semibold))
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(tr("לא עכשיו", "Not now"))
        }
        .foregroundStyle(theme.chrome)
        .padding(14)
        .background(theme.chrome.opacity(theme.cardFill), in: RoundedRectangle(cornerRadius: 14))
    }

    private var modelLoadCrashOption: (running: WhisperModelOption, lighter: WhisperModelOption?)? {
        guard let running = viewModel.visibleModelLoadCrash.flatMap({ WhisperModelCatalog.option(for: $0) }) else { return nil }
        return (running, viewModel.modelLoadCrashOffer.flatMap { WhisperModelCatalog.option(for: $0) })
    }

    private var modelFitTitle: String {
        tr("הכתוביות התעכבו בטלפון הזה", "Captions ran late on this phone")
    }

    /// The offer card on the screen, above the first line or under the
    /// newest, for the screen reader: said from here, because the card
    /// moves when the first line comes and a long list builds it anew.
    private var offerCard: OfferCardAnnouncer.Card? {
        if let crash = modelLoadCrashOption { return .init(id: "crash \(crash.lighter?.variant ?? crash.running.variant)", title: modelLoadCrashTitle) }
        return modelFitOption.map { .init(id: "late \($0.variant)", title: modelFitTitle) }
    }

    private var modelLoadCrashTitle: String {
        tr("אוזן נסגרה בזמן שהכינה את מודל הדיבור", "Ozen closed while setting up the speech model")
    }

    /// iOS ended the app last time while it set up the model in use, most
    /// likely for lack of memory: captions wait here instead of loading it
    /// again by themselves.
    private func modelLoadCrashCard(running: WhisperModelOption, lighter: WhisperModelOption?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "memorychip")
                    .font(.title2)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(modelLoadCrashTitle)
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                    if let lighter {
                        Text(tr("ייתכן שאין בטלפון הזה מספיק זיכרון בשביל המודל ״\u{2068}%1\u{2069}״. המודל ״\u{2068}%2\u{2069}״ (%3) קל יותר.", "This phone may not have enough memory for %1. %2 (%3) is lighter.", args: ["\(running.displayName)", "\(lighter.displayName)", "\(lighter.sizeLabel)"]))
                            .font(.subheadline)
                    }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            HStack(spacing: 12) {
                if lighter != nil {
                    Button {
                        Task { await viewModel.acceptModelLoadCrashOffer() }
                    } label: {
                        Text(tr("החלפה", "Switch"))
                            .font(.body.weight(.semibold))
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .accessibilityIdentifier("modelLoadCrashSwitch")
                }
                Button {
                    Task { await viewModel.retryCrashedModel(running.variant) }
                } label: {
                    Text(tr("נסו שוב", "Try again"))
                        .font(.body)
                        .frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityIdentifier("modelLoadCrashRetry")
            }
            .buttonStyle(.plain)
        }
        .foregroundStyle(theme.chrome)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.chrome.opacity(theme.cardFill), in: RoundedRectangle(cornerRadius: 14))
    }

    /// After the model kept falling behind the speech on this phone: a
    /// lighter one that keeps up better, one tap away.
    private func modelFitOfferCard(_ option: WhisperModelOption) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "tortoise")
                    .font(.title2)
                VStack(alignment: .leading, spacing: 4) {
                    Text(modelFitTitle)
                        .font(.headline)
                    Text(tr("המודל ״\u{2068}%1\u{2069}״ (%2) קל יותר ועומד בקצב טוב יותר בטלפון הזה.", "%1 (%2) is lighter and keeps up better here.", args: ["\(option.displayName)", "\(option.sizeLabel)"]))
                        .font(.subheadline)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            HStack(spacing: 12) {
                Button {
                    Task { await viewModel.acceptModelFitOffer() }
                } label: {
                    Text(tr("החלפה", "Switch"))
                        .font(.body.weight(.semibold))
                        .frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityIdentifier("modelFitOfferSwitch")
                Button {
                    withAnimation(reduceMotion ? nil : .default) { viewModel.dismissModelFitOffer() }
                } label: {
                    Text(tr("לא עכשיו", "Not now"))
                        .font(.body)
                        .frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityIdentifier("modelFitOfferNotNow")
            }
            .buttonStyle(.plain)
        }
        .foregroundStyle(theme.chrome)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.chrome.opacity(theme.cardFill), in: RoundedRectangle(cornerRadius: 14))
    }

    /// For a phone set up before the walkthrough asked for her name: the
    /// buzz for her name only works once the name is in.
    private var nameAlertOfferCard: some View {
        HStack(alignment: .top, spacing: 12) {
            Button {
                showingNameAlertForm = true
            } label: {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "bell.and.waves.left.and.right")
                        .font(.title2)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(tr("שהטלפון ירטוט כשקוראים לכם?", "Have the phone buzz when someone calls your name?"))
                            .font(.headline)
                        Text(tr("הקישו כדי לכתוב את השם שלכם", "Tap to write your name"))
                            .font(.subheadline.weight(.semibold))
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button {
                withAnimation(reduceMotion ? nil : .default) { viewModel.dismissNameAlertOffer() }
            } label: {
                Image(systemName: "xmark")
                    .font(.body.weight(.semibold))
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(tr("לא עכשיו", "Not now"))
        }
        .foregroundStyle(theme.chrome)
        .padding(14)
        .background(theme.chrome.opacity(theme.cardFill), in: RoundedRectangle(cornerRadius: 14))
    }

    /// After iOS closed the app in the middle of a conversation: what was
    /// said before is one tap away instead of gone from view.
    private func recentConversationCard(_ recent: TranscriptSessionSummary) -> some View {
        let minutes = RecentConversation.minutesAgo(recent, now: Date().timeIntervalSince1970)
        return HStack(alignment: .top, spacing: 12) {
            Button {
                openedConversation = OpenedConversation(id: recent.id)
            } label: {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "text.bubble")
                        .font(.title2)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(tr("השיחה מ%1 נשמרה", "The conversation from %1 was saved", args: ["\(Self.minutesAgoText(minutes))"]))
                            .font(.headline)
                        Text(CaptionLayout.directed(recent.title ?? recent.preview, languageCode: recent.languageCode(orCurrent: viewModel.settings.languageCode)))
                            .font(.subheadline)
                            .lineLimit(2)
                            .opacity(0.8)
                        Text(tr("הקישו כדי לקרוא אותה", "Tap to read it"))
                            .font(.subheadline.weight(.semibold))
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button {
                withAnimation(reduceMotion ? nil : .default) { viewModel.dismissRecentConversation() }
            } label: {
                Image(systemName: "xmark")
                    .font(.body.weight(.semibold))
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(tr("סגירה", "Close"))
        }
        .foregroundStyle(theme.chrome)
        .padding(14)
        .background(theme.chrome.opacity(theme.cardFill), in: RoundedRectangle(cornerRadius: 14))
    }

    /// Finished lines reach VoiceOver (speech or a braille display) by
    /// themselves. Each announcement waits for VoiceOver to finish the one
    /// before, so a line that finishes while the last is still being read
    /// doesn't cut it off mid-sentence.
    private func announceNewLines() {
        guard let pieces = viewModel.captionAnnouncementPieces(voiceOverRunning: UIAccessibility.isVoiceOverRunning) else { return }
        let announcement = NSMutableAttributedString()
        for piece in pieces {
            announcement.append(piece.isCaption
                ? CaptionSpeechText.announcement(caption: piece.text, languageCode: piece.languageCode ?? viewModel.settings.languageCode)
                : NSAttributedString(string: piece.text))
        }
        announcement.addAttribute(.accessibilitySpeechQueueAnnouncement, value: true, range: NSRange(location: 0, length: announcement.length))
        UIAccessibility.post(notification: .announcement, argument: announcement)
    }

    private func cueSoundAlert(_ alert: SoundAlert, queued: Bool = false, buzz: Bool = true) {
        if buzz {
            vibrate(.pattern(for: alert.event.importance), importance: alert.event.importance)
        }
        let critical = SoundAlertSpeech.isUrgent(alert.event)
        announceAlert(
            SoundAlertBanner.spoken(alert),
            critical: critical,
            queued: queued
        )
    }

    private func announceHeardWord(_ hit: KeywordHit) {
        guard UIAccessibility.isVoiceOverRunning else {
            #if DEBUG
            VoiceOverWalkFixtures.logAnnouncement(KeywordPill.text(for: hit, speaker: viewModel.speakerName(for: hit)), posted: false)
            #endif
            return
        }
        let line = viewModel.segments.first { $0.id == hit.segmentID }
        let languageCode = line?.languageCode(orCurrent: viewModel.settings.languageCode) ?? viewModel.settings.languageCode
        let announcement = CaptionSpeechText.heardWord(hit.match, speaker: viewModel.speakerName(for: hit), line: line?.text, languageCode: languageCode)
        UIAccessibility.post(notification: .announcement, argument: announcement)
        #if DEBUG
        VoiceOverWalkFixtures.logAnnouncement(announcement.string, posted: true)
        #endif
    }

    /// A doorbell, an alarm or her name, read out by VoiceOver as soon as
    /// it happens. The banner and the buzz can't be seen or felt by
    /// everyone who needs them, so alerts are spoken whatever the setting
    /// for reading caption lines says. A smoke alarm or a siren is said in
    /// full: any announcement cuts off the one being spoken, and her name
    /// or "Captions stopped" a moment later left "Attention! Smoke alarm"
    /// unheard.
    private func announceAlert(_ text: String, critical: Bool = false, queued: Bool = false) {
        let voiceOverRunning = UIAccessibility.isVoiceOverRunning
        #if DEBUG
        VoiceOverWalkFixtures.logAnnouncement(text, posted: voiceOverRunning)
        #endif
        guard voiceOverRunning else { return }
        guard critical || queued else {
            UIAccessibility.post(notification: .announcement, argument: text)
            return
        }
        var attributes: [NSAttributedString.Key: Any] = [:]
        if critical { attributes[.accessibilitySpeechAnnouncementPriority] = UIAccessibilityPriority.high }
        if queued { attributes[.accessibilitySpeechQueueAnnouncement] = true }
        let announcement = NSAttributedString(string: text, attributes: attributes)
        UIAccessibility.post(notification: .announcement, argument: announcement)
    }

    /// Captions that stopped by themselves, their return, and the end of a
    /// long preparation, spoken the same way (see `CaptionsStopAnnouncer`).
    /// VoiceOver reads only the app in front: posted while Ozen was in the
    /// background, "Captions are ready" after a first download of several
    /// minutes was never heard, and she came back to silence. A stop or a
    /// "ready" that happens away is said when Ozen comes back instead.
    ///
    /// Read from the steps the view model recorded as they happened, not
    /// from the phase when the screen next draws: captions that came on
    /// during a quick phrase were already paused again by then, and
    /// "Captions are ready" was never said. Several steps at once say only
    /// the last news.
    private func announceStepsReached() {
        let active = scenePhase == .active
        let event = stopAnnouncer.stepsReached(viewModel.takeStepsReached(), active: active)
        if active { sayStopOrReturn(event) }
    }

    private func sayStopOrReturn(_ event: CaptionsStopAnnouncer.Event?) {
        switch event {
        case .stopped?:
            announceAlert(CaptionsStopAnnouncer.stoppedText(title: presentation.title, detail: presentation.detail))
        case .back?:
            announceAlert(tr("הכתוביות חזרו", "Captions are back"))
        case .ready?:
            announceAlert(tr("הכתוביות מוכנות", "Captions are ready"))
        case nil:
            break
        }
    }

    /// "a minute ago", "two minutes ago" (Hebrew's own dual form), "7 minutes ago".
    static func minutesAgoText(_ minutes: Int) -> String {
        HebrewTime.minutesAgo(minutes)
    }

    private var jumpToLatestPill: some View {
        Button {
            isPinnedToBottom = true
            scrollToLatest(animated: true)
        } label: {
            Label(jumpToLatestTitle, systemImage: "arrow.down.to.line")
                .font(.headline)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                // A target a shaky finger finds at any text size.
                .frame(minHeight: 48)
                .modifier(CaptionToolSurface(theme: theme, solid: solidControls, interactive: true))
        }
        .buttonStyle(.plain)
        .foregroundStyle(theme.chrome)
        .accessibilityHint(tr("מעבר לשורה האחרונה", "Jump to the last line"))
    }

    private var jumpToLatestTitle: String {
        let newLines = viewModel.segments.count - lineCountWhenUnpinned
        guard newLines > 0 else { return tr("לשורה האחרונה", "To the last line") }
        return ConversationStats.linesText(newLines, adjective: (singular: "חדשה", plural: "חדשות"), englishAdjective: "new")
    }

    // MARK: - Calls

    private var showsCallStrip: Bool {
        !viewModel.calls.showsSimpleScreen && (viewModel.calls.currentCall != nil || viewModel.calls.endedCard != nil)
    }

    /// Above the banners and the captions: the call going on, or how the
    /// last one ended.
    private var callStrip: some View {
        let calls = viewModel.calls
        return ZStack(alignment: .top) {
            if calls.showsSimpleScreen {
                EmptyView()
            } else if let call = calls.currentCall {
                CallBar(viewModel: viewModel, call: call, theme: theme)
                .transition(.banner(from: .top, reduceMotion: reduceMotion))
            } else if let ended = calls.endedCard {
                CallEndedCard(
                    ended: ended, newLink: calls.newLink, link: calls.line.link,
                    offersMicrophone: ended.microphoneWasRefused && viewModel.microphoneAccess == .refused,
                    onNewLink: { askingAboutNewLink = true }, onClose: { calls.closeEnded() }
                )
                .transition(.banner(from: .top, reduceMotion: reduceMotion))
            }
        }
        .padding(.bottom, showsCallStrip ? 10 : 0)
        .frame(maxWidth: .infinity)
        .animation(reduceMotion ? nil : .snappy(duration: 0.35), value: calls.currentCall?.id)
        .animation(reduceMotion ? nil : .snappy(duration: 0.35), value: calls.endedCard)
        .asksBeforeNewCallLink($askingAboutNewLink, calls: calls)
    }

    /// The buttons, or, while a call rings, its card in their place: where a
    /// thumb is, with the newest words still above it.
    private var bottomPanel: some View {
        ZStack(alignment: .bottom) {
            if let call = viewModel.calls.ringingCall {
                CallRingingCard(call: call, onAnswer: { viewModel.calls.answer() }, onDecline: { viewModel.calls.decline() })
                    .onGeometryChange(for: CGFloat.self) { proxy in proxy.size.height } action: { height in controlBarHeight = height }
                    .transition(.banner(from: .bottom, reduceMotion: reduceMotion))
            } else {
                hidingControlBar
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .spring(duration: 0.45, bounce: 0.25), value: viewModel.calls.ringingCall?.id)
        .modifier(CallCues(
            calls: viewModel.calls,
            ring: { vibrateForCall(.keyword) },
            ended: { vibrateForCall(.speechResumed) },
            announce: { announceAlert($0, critical: true) },
            reveal: revealControls,
            toFront: bringCallToFront
        ))
        .onChange(of: viewModel.calls.showsSimpleScreen, initial: true) { _, _ in
            SimpleCallWindow.shared.update(for: viewModel)
        }
    }

    /// As for a word from the list, without its yellow flash: a ring has
    /// its own on every phone.
    private func vibrateForCall(_ vibration: AlertVibration) {
        let mayLight = vibration == .keyword && viewModel.pipeline.mayLight(.low)
        let buzzes = viewModel.pipeline.startBuzz(vibration)
        if mayLight { viewModel.flashCameraLight(for: vibration, importance: .low) }
        if buzzes { AlertHapticPlayer.shared.play(vibration) }
    }

    private var hidingControlBar: some View {
        controlBar
            .onGeometryChange(for: CGFloat.self) { proxy in proxy.size.height } action: { height in controlBarHeight = height }
            .offset(y: controlsHidden ? controlBarHeight + 40 : 0)
            .opacity(controlsHidden ? 0 : 1)
            .allowsHitTesting(!controlsHidden)
            .accessibilityHidden(controlsHidden)
    }

    private var showControlsButton: some View {
        Button {
            revealControls()
            #if DEBUG
            // A single simulator query can outlast the five idle seconds.
            // Only extend the window after the real hide and chevron tap.
            let arguments = ProcessInfo.processInfo.arguments
            if arguments.contains("-uiTestScreenshots"), arguments.contains("-uiTestDelayBarRehide") {
                delayRehideUntil = Date().addingTimeInterval(120)
            }
            #endif
        } label: {
            Image(systemName: "chevron.up")
                .font(.title3.weight(.semibold))
                // The one control left once the bar hides: at least the
                // 44-point target a shaky finger needs.
                .frame(width: 64, height: 48)
                .modifier(CaptionToolSurface(theme: theme, solid: solidControls, interactive: true))
        }
        .buttonStyle(.plain)
        .foregroundStyle(theme.chrome)
        .padding(.bottom, 8)
        .accessibilityLabel(tr("הצגת הכפתורים", "Show the buttons"))
        .accessibilityIdentifier("showControlsButton")
    }

    private func revealControls() {
        lastTouchAt = Date().timeIntervalSince1970
        updateControlsVisibility()
    }

    private func updateControlsVisibility() {
        let hide = ControlBarAutoHide.hides(
            enabled: viewModel.display.autoHideControls,
            isListening: viewModel.isListening,
            followingLatest: isPinnedToBottom,
            hasLines: !viewModel.segments.isEmpty,
            voiceOverRunning: UIAccessibility.isVoiceOverRunning,
            switchControlRunning: UIAccessibility.isSwitchControlRunning,
            hardwareKeyboardConnected: hardwareKeyboardConnected,
            pausedForCall: viewModel.isInterruptedBySystem || viewModel.calls.ringingCall != nil,
            covered: isCoveredBySheet,
            lastTouchAt: lastTouchAt,
            now: Date().timeIntervalSince1970
        )
        guard hide != controlsHidden else { return }
        #if DEBUG
        if hide, let delayRehideUntil, Date() < delayRehideUntil { return }
        #endif
        if reduceMotion {
            controlsHidden = hide
        } else {
            withAnimation(.easeInOut(duration: 0.3)) { controlsHidden = hide }
        }
        scrollToLatestAfterLayout()
    }

    private var isCoveredBySheet: Bool {
        !openCovers.isEmpty
    }

    /// Once as the bar starts to move, and again when it has stopped: the
    /// first scroll ran against the sizes of the screen still changing, and
    /// on the iPhone Duo at the largest text it left an empty stretch
    /// between the warning and the bar, no line on the screen (run
    /// 46317911936).
    private func scrollToLatestAfterLayout() {
        DispatchQueue.main.async { scrollToLatestIfPinned() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
            if !userIsScrolling { scrollToLatestIfPinned() }
        }
    }

    /// A turned iPad, a window made narrower, or a banner above the captions
    /// changes the room for them without changing the size class: the newest
    /// line was left below the edge until the next word.
    private func followNewestAfterResize() {
        guard !viewModel.segments.isEmpty else { return }
        scrollToLatestAfterLayout()
    }

    private func scrollToLatestIfPinned() {
        // While the screen is empty, leave the heading and tips where the
        // reader put them. Following resumes with the first line.
        guard isPinnedToBottom, !viewModel.segments.isEmpty else { return }
        scrollToLatest(animated: true)
    }

    private func scrollToLatest(animated: Bool) {
        guard let proxy = scrollProxy else { return }
        if animated && !reduceMotion {
            withAnimation(.easeOut(duration: 0.2)) {
                proxy.scrollTo("bottom-sentinel", anchor: .bottom)
            }
        } else {
            proxy.scrollTo("bottom-sentinel", anchor: .bottom)
        }
    }

    /// A gentle buzz when speech starts again after a long quiet stretch —
    /// the reader may have looked away from the screen. Clearing the
    /// captions is her own doing and never counts as talk.
    private func noteSpeechActivity() {
        guard speechResume.noteCaptions(viewModel.segments, now: Date().timeIntervalSince1970),
              viewModel.hapticOnSpeechResume else { return }
        vibrate(.speechResumed)
    }

    // MARK: - Control bar

    /// One glass group: the bar and its buttons are drawn together, so the
    /// buttons' glass takes its look from the bar under it.
    private var controlBar: some View {
        OzenGlassGroup(spacing: 8) {
            controlBarContent
        }
    }

    private var controlBarContent: some View {
        VStack(spacing: 6) {
            // Never its icon alone: where the bar can't give the status
            // button room for its words beside the others, it takes a row.
            if statusOwnRow {
                statusControl
                    .dynamicTypeSize(...primaryStatusMaximumSize)
                    .accessibilitySortPriority(1)
            }
            // At large text "Einstellungen", or "Microphone", is wider
            // than a button's usual room. Where the four don't fit side by
            // side with their words whole, they take two rows.
            Group {
                if statusOwnRow && showsWholeBarWords {
                    ViewThatFits(in: .horizontal) {
                        barButtonRow
                        barButtonGrid
                    }
                } else {
                    barButtonRow
                }
            }
            // Keep the fixed-width controls within the viewport at large sizes.
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
        // VoiceOver reaches the pause button first, then the others in
        // their order on screen.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("controlBar")
        .onGeometryChange(for: CGFloat.self) { proxy in proxy.size.width } action: { width in barWidth = width }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .frame(maxWidth: horizontalSizeClass == .regular ? 720 : .infinity)
        // Captions scroll on under the bar: glass alone let their words
        // show through, blurred, behind the buttons' names. The theme's own
        // colour over it, as on the jump-to-latest pill, keeps them back.
        .ozenGlassBar(tint: theme.background, solid: solidControls, sheen: theme.controlSheen)
        .foregroundStyle(theme.chrome)
    }

    private var showsWholeBarWords: Bool {
        dynamicTypeSize >= .xLarge
    }

    private var barButtonRow: some View {
        // Share the space left by the primary button across all four controls.
        // At large sizes use the whole words to decide between a row and the grid.
        let width: CGFloat? = showsWholeBarWords ? nil : (statusOwnRow ? .infinity : Self.barButtonMaximumWidth)
        return HStack(alignment: .center, spacing: 8) {
            micButton(maxWidth: width)
            if !statusOwnRow {
                statusControl
                    .frame(maxWidth: .infinity)
                    .layoutPriority(-1)
                    .accessibilitySortPriority(1)
            }
            typeToSpeakButton(maxWidth: width)
            clearButton(maxWidth: width)
            settingsButton(maxWidth: width)
        }
    }

    private var barButtonGrid: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                micButton(maxWidth: .infinity)
                typeToSpeakButton(maxWidth: .infinity)
            }
            HStack(spacing: 8) {
                clearButton(maxWidth: .infinity)
                settingsButton(maxWidth: .infinity)
            }
        }
    }

    private func barSymbol(_ name: String) -> some View {
        Image(systemName: name)
            .font(.title2)
            .frame(minHeight: 24)
            .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: name)
            .accessibilityHidden(true)
    }

    private func micButton(maxWidth: CGFloat?) -> some View {
        Button {
            showingMicPicker = true
        } label: {
            VStack(spacing: 4) {
                barSymbol(MicPickerView.icon(for: viewModel.selectedInput?.portType ?? .other))
                Text(viewModel.selectedInput.map(MicPickerView.shortName) ?? tr("מיקרופון", "Microphone"))
                    .font(.caption)
                    .lineLimit(1)
                    .minimumScaleFactor(showsWholeBarWords ? 1 : 0.6)
            }
            .frame(minWidth: Self.buttonMinimumWidth, maxWidth: maxWidth, minHeight: Self.buttonMinimumHeight)
        }
        .ozenGlassButton()
        .accessibilityLabel(tr("בחירת מיקרופון", "Choose microphone"))
        .accessibilityValue(viewModel.selectedInput?.portName ?? "")
        .accessibilityShowsLargeContentViewer()
        .accessibilityIdentifier("micPickerButton")
    }

    /// While the phone is speaking a typed reply, this same button stops it
    /// at once instead of opening the sheet: captions stay paused for as
    /// long as it talks (see `TypeToSpeakView`), so cutting it off here,
    /// without first reopening the sheet and finding its own Stop button,
    /// gets real conversation moving again as soon as possible.
    private func typeToSpeakButton(maxWidth: CGFloat?) -> some View {
        let say = tr("להגיד", "Say")
        let stop = tr("עצירה", "Stop")
        return Button {
            if viewModel.isSpeaking {
                viewModel.stopSpeaking()
            } else {
                showingTypeToSpeak = true
            }
        } label: {
            VStack(spacing: 4) {
                // Reserve both icon and label sizes. Clear must never move
                // under a finger when the phone starts or finishes speaking.
                ZStack {
                    Image(systemName: viewModel.isSpeaking ? "keyboard" : "stop.fill")
                        .hidden()
                    barSymbol(viewModel.isSpeaking ? "stop.fill" : "keyboard")
                }
                .font(.title2)
                .accessibilityHidden(true)
                ZStack {
                    Text(viewModel.isSpeaking ? say : stop)
                        .hidden()
                        .accessibilityHidden(true)
                    Text(viewModel.isSpeaking ? stop : say)
                }
                .font(.caption)
                .lineLimit(1)
                .minimumScaleFactor(showsWholeBarWords ? 1 : 0.6)
            }
            .frame(minWidth: Self.buttonMinimumWidth, maxWidth: maxWidth, minHeight: Self.buttonMinimumHeight)
        }
        .ozenGlassButton()
        .accessibilityLabel(viewModel.isSpeaking ? tr("עצירת הדיבור", "Stop speaking") : tr("להגיד משהו בקול", "Say something out loud"))
        .accessibilityShowsLargeContentViewer()
        .accessibilityIdentifier("typeToSpeakButton")
    }

    /// Wipes the captions off the screen and starts fresh, after asking;
    /// what was said is kept in History first when saving is on, and the
    /// question says where. It used to appear only once there were lines,
    /// between Say and Settings, so the first words moved Say inward and
    /// put the trash exactly where Say had been, and with History on one
    /// tap there wiped the screen without a word. Now it stays put, greyed
    /// while there is nothing to clear, and always asks, as on Android.
    private func clearButton(maxWidth: CGFloat?) -> some View {
        Button {
            clearQuestion = viewModel.clearQuestion
        } label: {
            VStack(spacing: 4) {
                barSymbol("trash")
                Text(tr("ניקוי", "Clear"))
                    .font(.caption)
                    .lineLimit(1)
                    .minimumScaleFactor(showsWholeBarWords ? 1 : 0.6)
            }
            .frame(minWidth: Self.buttonMinimumWidth, maxWidth: maxWidth, minHeight: Self.buttonMinimumHeight)
        }
        .ozenGlassButton()
        .accessibilityLabel(tr("ניקוי הכתוביות מהמסך", "Clear the captions from the screen"))
        .accessibilityShowsLargeContentViewer()
        .disabled(viewModel.segments.isEmpty)
        .accessibilityIdentifier("clearButton")
    }

    private func settingsButton(maxWidth: CGFloat?) -> some View {
        Button {
            showingSettings = true
        } label: {
            VStack(spacing: 4) {
                barSymbol("gearshape")
                Text(tr("הגדרות", "Settings"))
                    .font(.caption)
                    .lineLimit(1)
                    .minimumScaleFactor(showsWholeBarWords ? 1 : 0.6)
            }
            .frame(minWidth: Self.buttonMinimumWidth, maxWidth: maxWidth, minHeight: Self.buttonMinimumHeight)
        }
        .ozenGlassButton()
        .accessibilityLabel(tr("הגדרות", "Settings"))
        .accessibilityShowsLargeContentViewer()
        .accessibilityIdentifier("settingsButton")
    }

    /// The one filled button in the bar, saying what a tap does ("Pause
    /// captions", "Continue captions", "Start captions"), with the state on
    /// a small line under it beside a dot of its colour. It used to be
    /// coloured words and an icon with no button shape between four glass
    /// buttons, the state ("Listening") as its big words and the action
    /// only in small type that dropped off at large text (#275).
    private var statusControl: some View {
        let current = presentation
        let colors = theme.controlColors(for: welcomeMode, solid: solidControls)
        return VStack(spacing: 4) {
            if current.action == .none {
                // Starting the microphone or loading the model: nothing to
                // press, so no button shape, and none of a disabled
                // button's faded grey on words she has to read.
                statusButtonLabel(current, color: current.tint.readable(on: theme.colorScheme))
                    .frame(maxWidth: .infinity, minHeight: Self.statusButtonHeight)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(current.title)
                    .accessibilityHint(current.stateDetail ?? "")
            } else {
                Button {
                    perform(current.action)
                } label: {
                    statusButtonLabel(current, color: colors?.label ?? .white)
                        .frame(maxWidth: .infinity, minHeight: Self.statusButtonHeight - 14)
                }
                .ozenGlassButton(prominent: true)
                .tint(colors?.fill ?? statusButtonFill(current))
                .ozenGlassFlows("status", in: barGlass)
                .accessibilityLabel(current.actionLabel ?? current.title)
                .accessibilityValue(current.actionLabel == nil ? failureReason(current) : current.title)
                .accessibilityHint(failureReason(current).isEmpty ? current.stateDetail ?? "" : "")
                .accessibilityShowsLargeContentViewer()
            }
            statusStateLine(current, color: colors?.accent ?? current.tint.readable(on: theme.colorScheme))
                .accessibilityHidden(true)
            if let progress = current.progress {
                ProgressView(value: progress)
                    .tint(current.tint.readable(on: theme.colorScheme))
                    .frame(maxWidth: 260)
                    .accessibilityHidden(true)
            }
        }
        // Without its own container, the sort priority given where this
        // view is placed merged the column into the button, and the button's
        // frame (the tap point of a standard tap) took in the explanation.
        .accessibilityElement(children: .contain)
        .frame(maxWidth: .infinity)
        // Only when the button comes or goes. Its words change at once.
        .animation(statusButtonMotion, value: current.action == .none)
    }

    /// Moves only where the glass itself flows (see `ozenGlassFlows`).
    private var statusButtonMotion: Animation? {
        guard #available(iOS 26.0, *), !solidControls, !reduceMotion else { return nil }
        return .snappy(duration: 0.3)
    }

    private func failureReason(_ current: PhasePresentation) -> String {
        guard viewModel.phase.failure != nil, current.actionLabel == nil else { return "" }
        return statusDetail(current) ?? ""
    }

    private func statusDetail(_ current: PhasePresentation) -> String? {
        guard viewModel.phase.failure != nil, let detail = current.stateDetail else { return current.stateDetail }
        return viewModel.stoppedCaptionCause?.includingSoundWarning(detail) ?? detail
    }

    /// Room for two lines of the button's words at the bar's largest text
    /// size; the glass style adds about 7 points above and below.
    private static let statusButtonHeight: CGFloat = 58

    /// The deep shades stay at least 5:1 under white words on every theme.
    /// The grey of "Captions are off" gives way to blue, which reads as
    /// something to press.
    private func statusButtonFill(_ current: PhasePresentation) -> Color {
        current.tint == .secondary ? Color.blue.deepShade : current.tint.deepShade
    }

    @ViewBuilder
    private func statusButtonLabel(_ current: PhasePresentation, color: Color) -> some View {
        HStack(spacing: 8) {
            if current.isBusy && current.progress == nil && !reduceMotion {
                ProgressView()
                    .controlSize(.small)
                    .tint(color)
                    .accessibilityHidden(true)
            } else if reduceMotion || current.isBusy {
                Image(systemName: current.actionImage)
                    .contentTransition(.identity)
                    .accessibilityHidden(true)
            } else {
                Image(systemName: current.actionImage)
                    .contentTransition(.symbolEffect(.replace))
                    .symbolEffect(.bounce, value: current.actionImage)
            }
            Text(current.actionLabel ?? current.title)
                .lineLimit(usesAccessibilityStatusText ? nil : 2)
                .minimumScaleFactor(usesAccessibilityStatusText ? 1 : 0.8)
                .multilineTextAlignment(.center)
        }
        .font(.headline)
        .foregroundStyle(color)
    }

    /// "● Listening", and what else the state has to say, in the state's
    /// colour; under a retry or a setting the title is on the button and
    /// this holds only the detail.
    @ViewBuilder
    private func statusStateLine(_ current: PhasePresentation, color: Color) -> some View {
        let detail = statusDetail(current)
        if current.actionLabel != nil || detail != nil {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if current.actionLabel != nil {
                    Circle()
                        .fill(color)
                        .frame(width: 8, height: 8)
                }
                statusStateText(current, detail: detail, color: color)
                    .font(.footnote)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func statusStateText(_ current: PhasePresentation, detail: String?, color: Color) -> Text {
        let dim = Text(detail ?? "").foregroundStyle(theme.pendingText)
        guard current.actionLabel != nil else { return dim }
        let state = Text(current.title).fontWeight(.semibold).foregroundStyle(color)
        return detail == nil ? state : state + Text(" · ").foregroundStyle(theme.pendingText) + dim
    }

    /// Wherever the bar is narrower than a wide iPhone held sideways, the
    /// status button takes a row of its own above the others: between four
    /// glass buttons on a 402-point iPhone it was left about 40 points, its
    /// icon alone. Measured on the whole bar, which doesn't change with
    /// where the button goes.
    ///
    /// The larger text sizes need more room beside the others, but not a
    /// row everywhere: held sideways, a second row took half the height of
    /// the screen from the captions while the bar was wide enough for the
    /// button's words beside the other four.
    private var usesAccessibilityStatusText: Bool {
        dynamicTypeSize.isAccessibilitySize && verticalSizeClass != .compact
    }

    private var primaryStatusMaximumSize: DynamicTypeSize {
        guard usesAccessibilityStatusText else { return .xxxLarge }
        // Preserve room for the newest caption beneath warnings on narrow phones.
        return horizontalSizeClass == .compact ? .accessibility1 : .accessibility5
    }

    private var statusOwnRow: Bool {
        usesAccessibilityStatusText ||
            barWidth < (dynamicTypeSize >= .xxLarge ? Self.statusInlineMinimumBarWidthLargeText : Self.statusInlineMinimumBarWidth)
    }

    /// Room for the four other buttons and a status button wide enough for
    /// "Continue captions" beside them.
    private static let statusInlineMinimumBarWidth: CGFloat = 600
    /// The same from the larger text sizes up, where the bar's own text
    /// stops growing (`.xxxLarge`): an iPhone Pro held sideways (about
    /// 720 points of bar) keeps one row, an iPad's 688 and a mini's take two.
    private static let statusInlineMinimumBarWidthLargeText: CGFloat = 700

    /// How narrow a bar button's icon and name may get, before the glass
    /// style's padding: room for the widest icon, the keyboard, at the
    /// default text size. Four of them and the gaps then fit a 375-point
    /// phone with room to spare.
    private static let buttonMinimumWidth: CGFloat = 32
    private static let barButtonMaximumWidth: CGFloat = 56
    /// With the glass style's own padding, a target of at least 52 points.
    private static let buttonMinimumHeight: CGFloat = 44

    private var microphoneDropAnnouncement: String {
        (viewModel.microphoneDrop.title ?? "") + ". " + MicrophoneDropNotice.detail(listening: viewModel.captionsAreRunning)
    }

    private var installExpiryAnnouncement: String {
        installExpiryToWarn.map { InstallExpiryBanner.spoken(expiresAt: $0, now: Date(timeIntervalSince1970: awakeClock)) } ?? ""
    }

    private var routedElsewhereAnnouncement: String {
        viewModel.routedElsewhere.map { $0.title + ". " + $0.detail } ?? ""
    }

    /// A screen with its own `alertOverlay` is over the captions. The
    /// caption screen then leaves the banner, pill and flash to it: behind a
    /// half-height sheet both would show, twice, for one doorbell. The
    /// vibration and the VoiceOver announcement still come from here, once.
    private var isCoveredByAlertScreen: Bool { !openCovers.subtracting([.confirmation]).isEmpty || viewModel.calls.showsSimpleScreen }

    private var openCovers: Set<CaptionCover> {
        var open: Set<CaptionCover> = []
        if clearQuestion != nil || confirmingCellularDownload || pendingBetterModel != nil { open.insert(.confirmation) }
        if showingMicPicker { open.insert(.microphonePicker) }
        if showingSettings { open.insert(.settings) }
        if showingTypeToSpeak { open.insert(.say) }
        if showingBigText { open.insert(.bigLetters) }
        if showingNameAlertForm { open.insert(.nameAlert) }
        if showingProblemMarked { open.insert(.problemMarked) }
        if openedConversation != nil { open.insert(.savedConversation) }
        if namingSegment != nil { open.insert(.namingSpeaker) }
        if fixingWordFromSegment != nil { open.insert(.fixingWord) }
        if viewModel.backupOfferedAfterPairing { open.insert(.backupQuestion) }
        if RecordingOnScreen.shared.isOpen { open.insert(.recording) }
        return open
    }

    private func close(_ covers: Set<CaptionCover>) {
        guard !covers.isEmpty else { return }
        coversClosedAt = Date().timeIntervalSince1970
        if covers.contains(.confirmation) {
            clearQuestion = nil
            confirmingCellularDownload = false
            pendingBetterModel = nil
        }
        if covers.contains(.microphonePicker) { showingMicPicker = false }
        if covers.contains(.settings) { showingSettings = false }
        if covers.contains(.say) { showingTypeToSpeak = false }
        if covers.contains(.bigLetters) { showingBigText = false }
        if covers.contains(.nameAlert) { showingNameAlertForm = false }
        if covers.contains(.problemMarked) { showingProblemMarked = false }
        if covers.contains(.savedConversation) { openedConversation = nil }
        if covers.contains(.namingSpeaker) { namingSegment = nil }
        if covers.contains(.fixingWord) { fixingWordFromSegment = nil }
        RecordingOnScreen.shared.close(in: covers)
    }

    /// Not for the simple screen, which opens over everything by itself.
    private func bringCallToFront() {
        guard !viewModel.calls.showsSimpleScreen else { return }
        outsideRequest = UUID()
        KeptTyping.shared.closingForCall()
        // What stood on a pad that was closed by hand stays private.
        if bigTextIsUp { KeptTyping.shared.left(bigText, in: Self.bigLettersForm) }
        close(CaptionCover.closingForCall(openCovers, recordingKeepsItsScreen: RecordingOnScreen.shared.keepsItsScreen))
    }

    private static let bigLettersForm = "bigLetters"

    /// "Start captions" from the lock screen, Control Center or Siri, with
    /// Ozen left on Settings or another screen: the captions started behind
    /// it, with nothing on screen to say so. The same as on Android.
    private func bringCaptionsToFront() {
        outsideRequest = UUID()
        viewModel.captionsAskedToFront = false
        close(CaptionCover.closingForCaptions(
            openCovers,
            recordingKeepsItsScreen: RecordingOnScreen.shared.keepsItsScreen,
            bigLettersWritten: !bigText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        ))
    }

    /// Vibrates for an alert while the sound classifier looks away, so the
    /// buzz on the table isn't taken for a phone ringing.
    private func vibrate(_ vibration: AlertVibration, importance: SoundEvent.Importance = .low) {
        let mayLight = viewModel.pipeline.mayLight(importance)
        let buzzes = viewModel.pipeline.startBuzz(vibration, importance: importance)
        if mayLight { viewModel.flashCameraLight(for: vibration, importance: importance) }
        guard buzzes else { return }
        AlertHapticPlayer.shared.play(vibration)
        viewModel.buzzed(vibration, deviceVibrates: AlertHapticPlayer.shared.supportsHaptics)
    }

    /// Opens the big-letters pad a Shortcut asked for. Only one sheet can
    /// be up at a time: with Settings or the typing sheet already open, the
    /// pad would silently fail to appear, so whatever is open closes first.
    private func presentBigText() {
        viewModel.isShowingBigText = false
        // Already open: someone is writing on it, and a second press of the
        // Action button mustn't wipe what they have written so far. Seen on
        // the screen, not only asked for: a pad that could not open would
        // make every later press do nothing.
        guard !bigTextIsUp else { return }
        let request = UUID()
        outsideRequest = request
        // Over a recording whose text would be lost, or the question after
        // pairing, nothing closes and the pad stays shut: said in writing,
        // since whoever pressed the button may not hear an announcement.
        guard let closing = CaptionCover.closingForBigLetters(openCovers, recordingKeepsItsScreen: RecordingOnScreen.shared.keepsItsScreen) else {
            showingBigText = false
            RecordingScreenPresenter.alert(tr(
                "אי אפשר לפתוח אותיות גדולות מעל המסך הזה. סיימו קודם כאן ונסו שוב.",
                "Big letters can’t open over this screen. Finish here first, then try again."
            ))
            return
        }
        // Opened from Siri or the Action button, the pad is for someone new;
        // what the last person wrote on it is not theirs to read. Unless a
        // call closed it: then someone was in the middle of writing.
        bigText = KeptTyping.shared.take(from: Self.bigLettersForm) ?? ""
        // Every sheet the screen can show: the name alert's was missed, and
        // under it the pad never opened.
        close(closing)
        let sheetIsClosing = Date().timeIntervalSince1970 - coversClosedAt < 0.7
        Task {
            // Give the closing sheet its animation before the next one.
            if sheetIsClosing { try? await Task.sleep(for: .milliseconds(700)) }
            guard request == outsideRequest else { return }
            showingBigText = true
        }
    }

    private var cellularDownloadMessage: String {
        let megabytes = viewModel.phase.failure?.engineUnavailability?.downloadMegabytes ?? 0
        let size = megabytes > 0 ? ByteSize.megabytes(megabytes) : tr("כמה מאות MB", "A few hundred MB")
        let cost = tr("גודל המודל הוא בערך %1. הורדה בחבילת הגלישה עלולה לעלות כסף או לגמור את נפח הגלישה. ב־Wi‑Fi ההורדה תתחיל מעצמה.", "The model is about %1. Over cellular data this can cost money or use up your data plan. On Wi‑Fi the download will start on its own.", args: ["\(size)"])
        guard builtInOffered else { return cost }
        return cost + "\n\n" + tr("עד אז, זיהוי הדיבור המובנה בטלפון יכול לכתוב כתוביות. בדרך כלל הוא פחות מדויק, והכול נשאר בטלפון. כשהמודל יסיים לרדת, הכתוביות יעברו אליו מעצמן.", "Until then, the phone’s built-in recognition can write captions. It’s usually less accurate, and everything stays on the phone. Once the model has downloaded, captions switch to it on their own.")
    }

    /// With Apple's recognizer on offer the question is no longer only
    /// about cellular data.
    private var cellularDownloadTitle: String {
        builtInOffered
            ? tr("ממתינים ל־Wi‑Fi כדי להוריד את מודל הדיבור", "Waiting for Wi‑Fi to download the language model")
            : tr("להוריד את המודל בחבילת הגלישה?", "Download the model over cellular data?")
    }

    private var cellularDownloadButton: String {
        builtInOffered
            ? tr("להוריד עכשיו בחבילת הגלישה", "Download now over cellular data")
            : tr("להוריד עכשיו", "Download now")
    }

    func perform(_ action: PhasePresentation.Action) {
        switch action {
        case .none:
            break
        case .start, .pause, .resume:
            // A ghost interruption (iOS never said the call ended) shows
            // this same action; the tap tries to take the microphone back
            // instead of the ordinary pause/resume toggle.
            if viewModel.isInterruptedBySystem {
                viewModel.reclaimMicrophoneAfterCall()
            } else {
                Task {
                    // Capture may have stopped between the tap and this task.
                    guard !soundsOnlyRequested || viewModel.isListeningForSoundsOnly else { return }
                    await viewModel.togglePause()
                }
            }
        case .stopSpeaking:
            viewModel.stopSpeaking()
        case .retrySounds:
            Task {
                guard soundsOnlyRequested, !viewModel.isListeningForSoundsOnly,
                      !viewModel.captionsHeldForSpeech, !viewModel.captionsHeldForRecording,
                      !viewModel.pipeline.isRecordingVoice else { return }
                if viewModel.isInterruptedBySystem {
                    await viewModel.retryInterruptedSounds()
                } else if viewModel.pipeline.soundsOnlyShown {
                    // A temporary refusal must keep the night and its retries.
                    await viewModel.listenForSoundsOnly(broughtBack: true)
                }
            }
        case .retry:
            Task { await viewModel.retry() }
        case .openSystemSettings:
            if let url = URL(string: UIApplication.openSettingsURLString) {
                openURL(url)
            }
        case .openEngineSettings:
            showingSettings = true
        case .openBackupSettings:
            settingsFocus = .homeServerBackup
            showingSettings = true
        case .confirmCellularDownload:
            confirmingCellularDownload = true
        }
    }
}

/// A caption or a highlighted number can pass directly under each of these
/// controls. Keep the same contrast floor as the jump-to-latest button.
struct CaptionToolSurface: ViewModifier {
    static let backingOpacity = 0.75
    let theme: CaptionTheme
    let solid: Bool
    let interactive: Bool

    func body(content: Content) -> some View {
        if solid {
            content
                .background(theme.background, in: Capsule())
                .overlay {
                    Capsule().strokeBorder(theme.chrome, lineWidth: 1.5)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
        } else {
            content
                .background(theme.background.opacity(Self.backingOpacity), in: Capsule())
                .ozenGlass(in: Capsule(), interactive: interactive, fallback: .thinMaterial, sheen: theme.controlSheen)
        }
    }
}

/// What a call does besides showing: the ring's buzz, one soft buzz when it
/// ends by itself, and what VoiceOver says.
private struct CallCues: ViewModifier {
    let calls: CallsModel
    let ring: () -> Void
    let ended: () -> Void
    let announce: (String) -> Void
    let reveal: () -> Void
    let toFront: () -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: calls.ringCue) { _, _ in ring() }
            .onChange(of: calls.endCue) { _, _ in ended() }
            .onChange(of: calls.ringingCall?.id, initial: true) { _, id in
                reveal()
                if id != nil, let call = calls.ringingCall { announce(CallRingingCard.spoken(call)) }
            }
            .onChange(of: calls.currentCall?.id) { _, id in if id != nil { toFront() } }
            .onChange(of: calls.openCue) { _, _ in toFront() }
    }
}

private struct ClosesSettings: ViewModifier {
    let trigger: Int
    @Binding var isShowing: Bool

    func body(content: Content) -> some View {
        content.onChange(of: trigger) { _, _ in isShowing = false }
    }
}

private struct OpenedConversation: Identifiable {
    let id: UUID
    var lineID: UUID? = nil
}

/// The model that was downloading took over from the phone's built-in
/// recognition: the screen reader says so, as it says captions are back,
/// and the status line says it for a few seconds. Its own modifier, like
/// `OnReflow`, so the long chain still type-checks in time.
private struct ModelReadyNotice: ViewModifier {
    let handOvers: Int
    @Binding var showing: Bool
    let announce: () -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: handOvers) { _, _ in
                announce()
                showing = true
            }
            .task(id: showing) {
                guard showing else { return }
                try? await Task.sleep(for: .seconds(8))
                if !Task.isCancelled { showing = false }
            }
    }
}

/// The phase moving on and the steps captions reached, in a modifier of
/// its own so the caption screen's long chain stays within what the
/// compiler can type-check in time.
private struct PhaseNews: ViewModifier {
    let step: PipelinePhase
    let stepsReached: Int
    let stepChanged: () -> Void
    let discardSteps: () -> Void
    let announceSteps: () -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: step) { _, _ in stepChanged() }
            // Steps from before the screen was there are not news to say now.
            .onAppear { discardSteps() }
            .onChange(of: stepsReached) { _, _ in announceSteps() }
    }
}

/// Its own modifier so the caption screen's long chain stays within what
/// the compiler can type-check in time.
private struct OnReflow: ViewModifier {
    let fontSize: Double
    let horizontal: UserInterfaceSizeClass?
    let vertical: UserInterfaceSizeClass?
    let typeSize: DynamicTypeSize
    let action: () -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: fontSize) { _, _ in action() }
            .onChange(of: horizontal) { _, _ in action() }
            .onChange(of: vertical) { _, _ in action() }
            .onChange(of: typeSize) { _, _ in action() }
    }
}
