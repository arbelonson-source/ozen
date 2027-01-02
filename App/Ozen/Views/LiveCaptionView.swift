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
    @State private var alarmHeader: CGFloat = 0
    @State private var flashing = false
    @State private var alarmSize = DynamicTypeSize.accessibility5
    @State private var currentAlarmBottom: CGFloat = 0
    @State private var firstPastSoundBottom: CGFloat = 0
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
    @State private var wideLandscape = false
    @State private var revealHeight: CGFloat = 84
    @State private var controlBarHeight: CGFloat = 96
    @State private var showingHistory = false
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
    @State private var stopAnnouncer = CaptionsStopAnnouncer()
    /// Live scale while a pinch is in progress; 1 otherwise.
    @GestureState private var pinchScale: Double = 1
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    /// With Reduce Motion on, new lines jump into view instead of sliding.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
        (viewModel.backupModelProgress != nil && !viewModel.backupWaiting) || ScreenAwakePolicy.shouldKeepAwake(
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
        PhasePresentation(
            phase: viewModel.phase,
            engine: viewModel.pipeline.activeEngineKind,
            interruptedBySystem: viewModel.isInterruptedBySystem,
            microphoneReply: viewModel.microphoneIsStuck ? .stuck : viewModel.microphoneReply,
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
        return controlsHidden ? revealHeight + 8 : controlBarHeight + 16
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
    private func scrollFadeMask(top: Bool) -> some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                .frame(height: top ? (verticalSizeClass == .compact ? 16 : 90) : 0)
            Color.black
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea(edges: .top)
    }

    // When reading back, the jump row already reserves space for the controls.
    private var transcriptBottomSpace: CGFloat {
        isPinnedToBottom || viewModel.segments.isEmpty ? reservedBottomSpace : 0
    }

    private var flashInset: CGFloat {
        guard flashing else { return 0 }
        return currentSound?.event.importance == .critical || viewModel.pipeline.soundAlertsNotWorking ||
            viewModel.awaySoundsShown.contains { $0.alert.event.importance == .critical } ? 22 : 0
    }

    private var readingBack: Bool {
        !isPinnedToBottom && !viewModel.segments.isEmpty
    }

    // The measured header already overrides the caption limit. Keep the
    // same proposal even while the controls slide out from under it.
    private var bannerBar: CGFloat {
        foldSplit != nil ? 16 : controlBarHeight + 16
    }

    private func bannerStripHeight(screen: CGFloat) -> CGFloat {
        return BannerStrip.height(banners: bannerHeight + flashInset, screen: screen, controlBar: bannerBar,
                                  fontSize: liveDisplay.fontSize,
                                  firstPastSoundBottom: pastSoundFirst ? firstPastSoundBottom + flashInset : nil,
                                  currentAlarmBottom: currentSound != nil || viewModel.pipeline.soundAlertsNotWorking ? currentAlarmBottom + flashInset : nil,
                                  minimumAlarm: alarmHeader > 0 ? alarmHeader + flashInset : 0)
    }

    private var currentSound: SoundAlert? {
        guard let alert = visibleSoundAlert, !viewModel.awaySoundsShown.contains(where: { $0.alert.id == alert.id }) else { return nil }
        return alert
    }

    private var pastSoundFirst: Bool {
        currentSound == nil && !viewModel.pipeline.soundAlertsNotWorking && !viewModel.awaySoundsShown.isEmpty
    }

    private func bannerStripMask(cutOff: Bool) -> some View {
        VStack(spacing: 0) {
            Color.black
            LinearGradient(colors: [.black, .black.opacity(0.25)], startPoint: .top, endPoint: .bottom)
                .frame(height: cutOff ? (pastSoundFirst || viewModel.awaySoundsShown.isEmpty ? 28 : 8) : 0)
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
            GeometryReader { space in
                let available = BannerStrip.maximum(screen: space.size.height, controlBar: bannerBar,
                                                    fontSize: liveDisplay.fontSize)
                let strip = bannerStripHeight(screen: space.size.height)
                let cutOff = BannerStrip.isCutOff(banners: bannerHeight + flashInset, shown: strip)
                let jumpRoom = BannerStrip.maximum(screen: space.size.height - strip, controlBar: reservedBottomSpace,
                                                   fontSize: liveDisplay.fontSize)
                VStack(spacing: 0) {
                    ScrollViewReader { reader in
                        ScrollView {
                            topBanners
                                .padding(.horizontal, flashInset > 0 ? 8 : 0)
                                .environment(\.soundBannerRoom, max(0, available - 16 - flashInset))
                                .onPreferenceChange(AlarmHeaderHeight.self) { alarmHeader = $0 }
                                .onPreferenceChange(AlarmSizeKey.self) { alarmSize = $0 }
                                .coordinateSpace(name: "bannerStack")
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
                        .onChange(of: viewModel.awaySoundsShown.first?.alert.id) { _, id in
                            if id != nil && pastSoundFirst { reader.scrollTo("bannerTop", anchor: .top) }
                        }
                        .onChange(of: viewModel.pipeline.soundAlertsNotWorking) { _, shown in
                            if shown { reader.scrollTo("bannerTop", anchor: .top) }
                        }
                        .onChange(of: visibleSoundAlert?.id) { _, id in
                            if id != nil { reader.scrollTo("bannerTop", anchor: .top) }
                        }
                    }
                    .mask(bannerStripMask(cutOff: cutOff && (alarmHeader == 0 || strip >= alarmHeader + flashInset + 28)))
                    .padding(.top, flashInset)
                    .frame(height: strip)
                    // The fade keeps the top line clear of the clock; under
                    // a banner the captions start below it, and the fade
                    // only hid the one line there was room for.
                    CaptionReadback {
                        transcript
                            .simultaneousGesture(pinchToResize)
                            .mask {
                                if viewModel.segments.isEmpty { Color.black } else { scrollFadeMask(top: strip <= 0) }
                            }
                    } jump: {
                        if readingBack {
                            // Scrolling to the end still resumes live captions when
                            // the button would take the last readable line.
                            CaptionJump(room: jumpRoom) { jumpToLatestPill }
                                .padding(.bottom, BannerStrip.readbackBottom(remaining: space.size.height - strip, controls: reservedBottomSpace))
                        }
                    }
                }
            }
            .onGeometryChange(for: Bool.self) { proxy in
                proxy.size.width >= 600 && proxy.size.width > proxy.size.height
            } action: { wideLandscape = $0 }
            .padding(captionsPadding)

            if pinchScale != 1 {
                Text(tr("גודל טקסט %1", "Text size %1", args: ["\(Int(liveDisplay.fontSize))"]))
                    .font(.headline.monospacedDigit())
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(theme.background)
                    .foregroundStyle(theme.chrome)
                    .frame(maxHeight: .infinity, alignment: .center)
                    .padding(captionsPadding)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }

            ViewThatFits(in: .vertical) {
                hidingControlBar.fixedSize(horizontal: false, vertical: true)
                ScrollView { hidingControlBar }
            }
            .padding(.top, foldSplit == nil ? alarmHeader + flashInset + (readingBack ? BannerStrip.minimumReadback : 0) : 0)
            .allowsHitTesting(!controlsHidden)
            .padding(controlsPadding)

            if controlsHidden {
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
                AlertFlashOverlay(alert: viewModel.currentScreenSoundAlert, standIn: viewModel.flashInsteadOfBuzz,
                                  onFlash: { flashing = $0 })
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
            if let alert = currentSound {
                SoundAlertBanner(alert: alert) {
                    withAnimation(reduceMotion ? nil : .default) { visibleSoundAlert = nil }
                    viewModel.dismissSoundAlert(id: alert.id)
                }
                .onGeometryChange(for: CGFloat.self) { geometry in
                    geometry.frame(in: .named("bannerStack")).maxY
                } action: { bottom in
                    currentAlarmBottom = bottom
                }
                .padding(.horizontal, alert.event.importance == .critical ? -16 : 0)
                .transition(.banner(from: .top, reduceMotion: reduceMotion))
            }
            // The one warning that a smoke alarm may go unheard: first after
            // the sound heard just now (which lasts seconds), and before what
            // was heard while away (which stays until closed), so at large
            // text it is never pushed below the visible part.
            if viewModel.pipeline.soundAlertsNotWorking {
                SoundAlertsNotWorkingBanner(microphoneSilent: viewModel.pipeline.soundsOnlyMicrophoneSilent,
                                            claim: viewModel.claimSoundAlertsWarningAnnouncement)
                    .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("bannerStack")).maxY } action: { bottom in
                        if currentSound == nil { currentAlarmBottom = bottom }
                    }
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
                .onGeometryChange(for: CGFloat.self) { geometry in
                    geometry.frame(in: .named("bannerStack")).maxY
                } action: { bottom in
                    if away.alert.id == viewModel.awaySoundsShown.first?.alert.id {
                        firstPastSoundBottom = bottom
                    }
                }
                .environment(\.currentAlarmSize, currentSound == nil ? .accessibility5 : alarmSize)
                .padding(.horizontal, away.alert.event.importance == .critical ? -16 : 0)
                .transition(.banner(from: .top, reduceMotion: reduceMotion))
            }
            if viewModel.showsAwayAlertsWarning, let reach = viewModel.notificationReach {
                AwayAlertsBlockedBanner(reach: reach, claim: viewModel.claimAwayAlertsWarningAnnouncement, dismiss: viewModel.dismissAwayAlertsWarning)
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
        .onChange(of: viewModel.bannerSoundAlert) { _, updated in
            if let updated, updated.id == visibleSoundAlert?.id { visibleSoundAlert = updated }
        }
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
        .onChange(of: reservedBottomSpace) { _, _ in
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
        .sheet(item: $openedConversation) { opened in
            NavigationStack {
                HistoryDetailView(viewModel: viewModel, sessionID: opened.id, initialLineID: opened.lineID) {
                    // Renamed or deleted from inside: the card follows.
                    Task { await viewModel.loadRecentConversation() }
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(tr("סגירה", "Close")) { openedConversation = nil }
                            .buttonStyle(OzenButtonStyle(kind: .toolbar))
                            .fixedSize()
                            .keyboardShortcut(.cancelAction)
                    }
                }
            }
            .alertOverlay(for: viewModel)
            .pageSized()
        }
        .sheet(isPresented: $showingHistory) {
            NavigationStack {
                HistoryView(viewModel: viewModel)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(tr("סגירה", "Close")) { showingHistory = false }
                                .buttonStyle(OzenButtonStyle(kind: .toolbar))
                                .fixedSize()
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
                        .frame(height: max(0, transcriptBottomSpace - transcriptLineSpacing))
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
        let row = CaptionRow(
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
        return row
        .padding(.top, index == firstDrawnIndex ? row.headingInset : 0)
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
                Text(starred ? tr("ביטול הסימון", "Remove mark") : tr("סימון כחשובה", "Mark as important"))
            }
            if viewModel.canSay(LiveCaptionViewModel.repeatRequest) {
                Button {
                    viewModel.askToRepeat()
                } label: {
                    Text(tr("לבקש שיחזרו על זה", "Ask them to repeat that"))
                }
            }
            Button {
                namingSegment = segment
            } label: {
                Text(tr("מי מדבר?", "Who is speaking?"))
            }
            if segment.isCommitted {
                Button {
                    // The system menu is still dismissing when its action runs.
                    let request = outsideRequest
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(450))
                        guard request == outsideRequest, !isCoveredBySheet else { return }
                        fixingWordFromSegment = segment
                    }
                } label: {
                    Text(tr("תיקון מילה", "Fix a word"))
                }
            }
            Button {
                PrivateClipboard.copy(CaptionLayout.copiedText(segment.text))
            } label: {
                Text(tr("העתקה", "Copy"))
            }
            if let saved = viewModel.savedConversationID(holdingLineAt: index) {
                Button {
                    viewModel.persistHistory(ended: false)
                    openedConversation = OpenedConversation(id: saved, lineID: segment.id)
                } label: {
                    Text(tr("פתיחת השיחה כולה, לשיתוף או לחיפוש", "Open the whole conversation, to share or search"))
                }
            }
            Button {
                viewModel.markProblem(heldLine: segment)
                showingProblemMarked = true
            } label: {
                Text(tr("הכתוביות לא טובות? לסמן בעיה", "Captions not good? Mark a problem"))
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
        .onShownInViewport(height: max(0, transcriptViewportHeight - transcriptBottomSpace)) { viewModel.acknowledgeAwayLines() }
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
                Text(tr("מה שנאמר בינתיים · %1", "What was said meanwhile · %1", args: ["\(ConversationStats.linesText(mark.count))"]))
                    .font(.headline)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    // A target a shaky finger finds at any text size.
                    .frame(minHeight: 48)
                    .background(theme.background)
            }
            .buttonStyle(OzenButtonStyle())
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
                Text(tr("שורות מוקדמות יותר נשמרו. הקישו כדי לקרוא אותן", "Earlier lines were saved. Tap to read them"))
                    .font(.system(size: max(15, liveDisplay.fontSize * 0.5), weight: .semibold))
                    .foregroundStyle(theme.chrome)
                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(OzenButtonStyle())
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
        let room = max(0, transcriptViewportHeight - transcriptBottomSpace - Self.sentinelHeight)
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
            .buttonStyle(OzenButtonStyle())
            Button {
                withAnimation(reduceMotion ? nil : .default) { viewModel.dismissBetterModelOffer() }
            } label: {
                Text(tr("לא עכשיו", "Not now"))
            }
            .buttonStyle(OzenButtonStyle())
            .accessibilityLabel(tr("לא עכשיו", "Not now"))
        }
        .foregroundStyle(theme.chrome)
        .padding(14)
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
            .buttonStyle(OzenButtonStyle())
        }
        .foregroundStyle(theme.chrome)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// After the model kept falling behind the speech on this phone: a
    /// lighter one that keeps up better, one tap away.
    private func modelFitOfferCard(_ option: WhisperModelOption) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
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
            .buttonStyle(OzenButtonStyle())
        }
        .foregroundStyle(theme.chrome)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// For a phone set up before the walkthrough asked for her name: the
    /// buzz for her name only works once the name is in.
    private var nameAlertOfferCard: some View {
        HStack(alignment: .top, spacing: 12) {
            Button {
                showingNameAlertForm = true
            } label: {
                HStack(alignment: .top, spacing: 12) {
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
            .buttonStyle(OzenButtonStyle())
            Button {
                withAnimation(reduceMotion ? nil : .default) { viewModel.dismissNameAlertOffer() }
            } label: {
                Text(tr("לא עכשיו", "Not now"))
            }
            .buttonStyle(OzenButtonStyle())
            .accessibilityLabel(tr("לא עכשיו", "Not now"))
        }
        .foregroundStyle(theme.chrome)
        .padding(14)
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
            .buttonStyle(OzenButtonStyle())
            Button {
                withAnimation(reduceMotion ? nil : .default) { viewModel.dismissRecentConversation() }
            } label: {
                Text(tr("סגירה", "Close"))
            }
            .buttonStyle(OzenButtonStyle())
            .accessibilityLabel(tr("סגירה", "Close"))
        }
        .foregroundStyle(theme.chrome)
        .padding(14)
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
        case .downloadStarted?:
            announceAlert(tr("מורידים את מודל הדיבור", "Downloading the language model"))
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
            Text(jumpToLatestTitle)
                .font(.headline)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                // A target a shaky finger finds at any text size.
                .frame(minHeight: 48)
                .background(theme.background)
        }
        .buttonStyle(OzenButtonStyle())
        .foregroundStyle(theme.chrome)
        .accessibilityHint(tr("מעבר לשורה האחרונה", "Jump to the last line"))
    }

    private var jumpToLatestTitle: String {
        let newLines = viewModel.segments.count - lineCountWhenUnpinned
        guard newLines > 0 else { return tr("לשורה האחרונה", "To the last line") }
        return ConversationStats.linesText(newLines, adjective: (singular: "חדשה", plural: "חדשות"), englishAdjective: "new")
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
            Text(tr("הצגת הכפתורים", "Show the buttons"))
                .font(.headline)
                .padding(.horizontal, 14)
                .frame(minHeight: 60)
        }
        .buttonStyle(OzenButtonStyle(kind: .grey))
        .padding(.bottom, 8)
        .accessibilityLabel(tr("הצגת הכפתורים", "Show the buttons"))
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { revealHeight = $0 }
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
            pausedForCall: viewModel.isInterruptedBySystem,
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

    @State private var barLimits: [Int: DynamicTypeSize] = [:]

    private var controlBar: some View {
        let sideways = wideLandscape || verticalSizeClass == .compact
        let pad = UIDevice.current.userInterfaceIdiom == .pad
        let statusLimit: DynamicTypeSize = pad && presentation.action == .pause ? .accessibility5 : .large
        let guide: DynamicTypeSize = sideways ? .large : .xxxLarge
        let layout = sideways ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 5))
        return VStack(spacing: sideways ? 3 : 5) {
            if sideways {
                if presentation.needsLandscapeMessage {
                    LandscapeStatusMessage(choices: presentation.landscapeAlternatives(
                        detail: statusDetail(presentation) ?? presentation.detail, input: externalInput
                    ))
                        .foregroundStyle(presentation.warningInk)
                        .accessibilityHidden(true)
                } else {
                    statusNotes(presentation, sideways: true)
                        .dynamicTypeSize(...DynamicTypeSize.large)
                }
            } else {
                Divider()
            }
            layout {
                statusControl(sideways: sideways)
                    .dynamicTypeSize(...(sideways ? statusLimit : primaryStatusMaximumSize))
                    .frame(width: sideways ? 156 : nil)
                    .accessibilitySortPriority(1)
                CaptionBarLayout(sideways: sideways) {
                    settingsButton.environment(\.barIndex, 1)
                    typeToSpeakButton.environment(\.barIndex, 2)
                    historyButton.environment(\.barIndex, 3)
                    clearButton.environment(\.barIndex, 4)
                }
                .buttonStyle(OzenButtonStyle(barGuide: pad ? guide : nil,
                                             kind: .bar, wide: true, height: 60))
                .dynamicTypeSize(...(pad ? DynamicTypeSize.accessibility5 : guide))
            }
        }
        .accessibilityElement(children: .contain)
        .coordinateSpace(name: "captionBar")
        .environment(\.barLimits, barLimits)
        .onPreferenceChange(BarFitKey.self) { fits in
            barLimits = BarFit.limits(fits)
        }
        .accessibilityIdentifier("controlBar")
        .padding(.horizontal, 12)
        .frame(maxWidth: horizontalSizeClass == .regular ? 720 : .infinity)
        .background(theme.background)
    }

    private var settingsButton: some View {
        Button(tr("הגדרות", "Settings")) { showingSettings = true }
            .accessibilityLabel(tr("הגדרות", "Settings"))
            .accessibilityShowsLargeContentViewer()
            .accessibilityIdentifier("settingsButton")
    }

    private var typeToSpeakButton: some View {
        let say = tr("להגיד", "Say")
        let stop = tr("עצירה", "Stop")
        return Button {
            if viewModel.isSpeaking {
                viewModel.stopSpeaking()
            } else {
                showingTypeToSpeak = true
            }
        } label: {
            ZStack {
                Text(viewModel.isSpeaking ? say : stop).hidden().accessibilityHidden(true)
                Text(viewModel.isSpeaking ? stop : say)
            }
        }
        .accessibilityLabel(viewModel.isSpeaking ? spokenButton(tr("עצירה", "Stop"), tr("עצירת הדיבור", "Stop speaking")) : spokenButton(say, tr("להגיד משהו בקול", "Say something out loud")))
        .accessibilityShowsLargeContentViewer()
        .accessibilityIdentifier("typeToSpeakButton")
    }

    private var historyButton: some View {
        Button(tr("היסטוריה", "History")) {
            viewModel.persistHistory(ended: false)
            showingHistory = true
        }
        .accessibilityShowsLargeContentViewer()
        .accessibilityIdentifier("historyButton")
    }

    private var clearButton: some View {
        Button(tr("ניקוי", "Clear")) { clearQuestion = viewModel.clearQuestion }
            .accessibilityLabel(spokenButton(tr("ניקוי", "Clear"), tr("ניקוי הכתוביות מהמסך", "Clear the captions from the screen")))
            .accessibilityShowsLargeContentViewer()
            .disabled(viewModel.segments.isEmpty)
            .accessibilityIdentifier("clearButton")
    }

    @State private var localAppleLanguage: String?

    private var activeAppleLanguage: String? {
        guard viewModel.captionsAreRunning, viewModel.pipeline.activeEngineKind == .appleSpeech else { return nil }
        return viewModel.pipeline.activeSettings?.languageCode
    }

    private var externalInput: String? {
        guard let input = viewModel.selectedInput, input.portType != .builtInMic else { return nil }
        return input.portName
    }

    private func landscapeMessage(_ current: PhasePresentation) -> String {
        current.landscapeMessage(detail: statusDetail(current) ?? current.detail, input: externalInput)
    }

    private func statusNotes(_ current: PhasePresentation, sideways: Bool) -> some View {
        let showTitle = current.actionLabel != nil || current.action == .retry
        let reason = failureReason(current)
        let detail = reason.isEmpty ? statusDetail(current) : reason
        let layout = sideways ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 3))
        return layout {
            if showTitle || externalInput != nil {
                HStack(spacing: 4) {
                    if showTitle {
                        Text(current.title).lineLimit(nil).fixedSize(horizontal: false, vertical: true).layoutPriority(1)
                    }
                    if let externalInput {
                        Text(externalInput).lineLimit(1).truncationMode(.middle)
                    }
                }
                .accessibilityHidden(true)
            }
            if let detail {
                Text(detail)
                    .lineLimit(nil)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityHidden(true)
            }
        }
        .font(.subheadline)
        .foregroundStyle(current.warningInk)
        .multilineTextAlignment(.center)
    }

    private func statusControl(sideways: Bool) -> some View {
        let current = presentation
        let reason = failureReason(current)
        return VStack(spacing: 3) {
            if !sideways { statusNotes(current, sideways: false) }
            if sideways && current.needsLandscapeMessage {
                LandscapeStatusControl(current: current, message: landscapeMessage(current)) {
                    perform(current.action)
                }
            } else if current.action == .none {
                HStack {
                    if current.isBusy && current.progress == nil && !reduceMotion { ProgressView() }
                    Text(current.title).font(.headline).lineLimit(nil).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, minHeight: 60)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(current.title)
                .accessibilityHint(statusDetail(current) ?? "")
            } else {
                Button { perform(current.action) } label: {
                    if sideways && current.action == .pause && UIDevice.current.userInterfaceIdiom == .pad {
                        Text(current.actionWord).font(.body).dynamicTypeSize(...DynamicTypeSize.large).hidden()
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .overlay { CaptionBarWords(label: Text(current.actionWord)) }
                    } else {
                        CaptionActionText(current: current, sideways: sideways)
                    }
                }
                    .buttonStyle(OzenButtonStyle(kind: .primaryAction, labelColor: current.waitingForApproval ? current.warningInk : nil, wide: true, height: 60))
                    .accessibilityLabel(current.spokenAction)
                    .accessibilityValue([current.actionLabel == nil ? reason : current.title, externalInput].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", "))
                    .accessibilityHint(reason.isEmpty ? statusDetail(current) ?? "" : "")
                    .accessibilityShowsLargeContentViewer()
            }
            if !sideways, let progress = current.progress {
                ProgressView(value: progress).tint(.primary).frame(maxWidth: 260).accessibilityHidden(true)
            }
        }
        .font(.subheadline)
        .foregroundStyle(current.warningInk)
        .multilineTextAlignment(.center)
        .accessibilityElement(children: .contain)
        .frame(maxWidth: .infinity)
        .onChange(of: activeAppleLanguage, initial: true) { _, code in
            localAppleLanguage = code.flatMap { AppleSpeechEngine.supportsLocalLanguage($0) ? $0 : nil }
        }
    }

    private func failureReason(_ current: PhasePresentation) -> String {
        guard viewModel.phase.failure != nil, current.actionLabel == nil else { return "" }
        return statusDetail(current) ?? ""
    }

    private func statusDetail(_ current: PhasePresentation) -> String? {
        if viewModel.captionsAreRunning, !soundsOnlyRequested, !viewModel.isListeningForSoundsOnly,
           let engine = viewModel.pipeline.activeEngineKind, let active = viewModel.pipeline.activeSettings {
            guard let destination = active.statusDestination(engine, appleLocal: localAppleLanguage == active.languageCode) else { return current.stateDetail }
            return [current.stateDetail, destination].compactMap { $0 }.joined(separator: " · ")
        }
        guard viewModel.phase.failure != nil, let detail = current.stateDetail else { return current.stateDetail }
        return viewModel.stoppedCaptionCause?.includingSoundWarning(detail) ?? detail
    }

    private var usesAccessibilityStatusText: Bool {
        dynamicTypeSize.isAccessibilitySize && verticalSizeClass != .compact
    }

    private var primaryStatusMaximumSize: DynamicTypeSize {
        guard usesAccessibilityStatusText else { return .xxxLarge }
        // Preserve room for the newest caption beneath warnings on narrow phones.
        return horizontalSizeClass == .compact ? .accessibility1 : .accessibility5
    }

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
    private var isCoveredByAlertScreen: Bool { !openCovers.subtracting([.confirmation]).isEmpty }

    private var openCovers: Set<CaptionCover> {
        var open: Set<CaptionCover> = []
        if clearQuestion != nil || confirmingCellularDownload || pendingBetterModel != nil { open.insert(.confirmation) }
        if showingMicPicker { open.insert(.microphonePicker) }
        if showingSettings { open.insert(.settings) }
        if showingTypeToSpeak { open.insert(.say) }
        if showingBigText { open.insert(.bigLetters) }
        if showingNameAlertForm { open.insert(.nameAlert) }
        if showingProblemMarked { open.insert(.problemMarked) }
        if showingHistory || openedConversation != nil { open.insert(.savedConversation) }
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
        if covers.contains(.savedConversation) {
            openedConversation = nil
            showingHistory = false
        }
        if covers.contains(.namingSpeaker) { namingSegment = nil }
        if covers.contains(.fixingWord) { fixingWordFromSegment = nil }
        RecordingOnScreen.shared.close(in: covers)
    }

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
                "אי אפשר לפתוח את ״טקסט גדול״ מעל המסך הזה. סיימו קודם כאן ונסו שוב.",
                "Big letters can’t open over this screen. Finish here first, then try again."
            ))
            return
        }
        // Opened from Siri or the Action button, the pad is for someone new;
        // what the last person wrote on it is not theirs to read.
        bigText = ""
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
            if viewModel.isInterruptedBySystem { viewModel.reclaimMicrophoneAfterCall() }
            else { Task { await viewModel.retry() } }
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

struct CaptionBarLayout: Layout {
    let sideways: Bool
    private let gap: CGFloat = 8

    func widths(_ ideal: [CGFloat], in width: CGFloat) -> [CGFloat] {
        let cell = max(1, (width - 3 * gap) / 4)
        let widest = ideal.max() ?? 0
        // Small type uses wider tracking. Leave room for that change
        // and for rounding to the nearest screen pixel.
        let minimum = max(44, (widest - 24) * 13 / 17 + 24 + 6)
        if sideways || cell >= minimum {
            return Array(repeating: cell, count: 4)
        }
        return Array(repeating: (width - gap) / 2, count: 2)
    }

    private func frames(_ children: Subviews, width: CGFloat) -> [CGRect] {
        let columns = widths(children.map { $0.sizeThatFits(.unspecified).width.rounded(.up) }, in: width)
        let height = children.indices.map { i in
            children[i].sizeThatFits(.init(width: columns[i % columns.count], height: nil)).height
        }.max() ?? 60
        return children.indices.map { i in
            let col = i % columns.count
            let x = columns.prefix(col).reduce(0, +) + CGFloat(col) * gap
            return CGRect(x: x, y: i < columns.count ? 0 : height + 6, width: columns[col], height: height)
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? max(44, $0) : nil } ?? subviews.reduce(3 * gap) { $0 + $1.sizeThatFits(.unspecified).width.rounded(.up) }
        return CGSize(width: width, height: frames(subviews, width: width).last?.maxY ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (child, frame) in zip(subviews, frames(subviews, width: bounds.width)) {
            child.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                        proposal: ProposedViewSize(frame.size))
        }
    }
}

struct LandscapeStatusMessage: View {
    let choices: [String]

    init(text: String) { choices = [text] }
    init(choices: [String]) { self.choices = choices }

    // Measure the whole text at each size. The last choice still wraps
    // freely if a future message needs more room.
    func lines(at size: CGFloat, choice: Int = 0) -> some View {
        Text(choices[choice])
            .font(.system(size: size))
            .multilineTextAlignment(.leading)
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
    }

    var body: some View {
        ViewThatFits(in: .vertical) {
            lines(at: 15)
            lines(at: 14)
            lines(at: 13)
            lines(at: 12)
            if choices.count > 1 { lines(at: 12, choice: 1) }
            if choices.count > 2 { lines(at: 12, choice: 2) }
        }
        .frame(maxHeight: 54, alignment: .bottomLeading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct LandscapeStatusControl: View {
    let current: PhasePresentation
    let message: String
    let perform: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if current.action == .none {
            ZStack {
                Color.clear
                if let progress = current.progress {
                    ProgressView(value: progress).tint(.primary)
                } else if current.isBusy && !reduceMotion {
                    ProgressView()
                }
            }
            .frame(height: 60)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(message)
        } else {
            Button(action: perform) {
                if current.action == .resume {
                    CaptionActionText(current: current, sideways: true)
                } else {
                    Text(current.landscapeAction)
                        .font(.system(size: 17))
                        .lineLimit(2)
                        .minimumScaleFactor(13 / 17)
                }
            }
            .buttonStyle(OzenButtonStyle(kind: .primaryAction, labelColor: current.waitingForApproval ? current.warningInk : nil, wide: true, height: 60))
            .accessibilityLabel(spokenButton(current.landscapeAction, message))
            .accessibilityShowsLargeContentViewer()
        }
    }
}

struct CaptionActionText: View {
    let current: PhasePresentation
    let sideways: Bool

    var body: some View {
        let words = Text(current.actionWord).font(sideways ? .body : .title3)
        if current.action == .resume {
            ViewThatFits(in: .horizontal) {
                words.fixedSize()
                Text(current.actionWord).font(.system(size: 17)).fixedSize()
                Text(current.actionWord).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
            }
        } else {
            words.lineLimit(nil).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct CaptionReadback<Transcript: View, Jump: View>: View {
    @ViewBuilder let transcript: () -> Transcript
    @ViewBuilder let jump: () -> Jump

    var body: some View {
        VStack(spacing: 0) {
            transcript().clipped()
            jump().layoutPriority(1)
        }
    }
}

struct CaptionJump<Label: View>: View {
    let room: CGFloat
    @ViewBuilder let label: () -> Label

    var body: some View {
        HeightProposal(room: room) {
            ViewThatFits(in: .vertical) {
                label().fixedSize(horizontal: false, vertical: true)
                Color.clear.frame(height: 0)
            }
        }
    }
}
