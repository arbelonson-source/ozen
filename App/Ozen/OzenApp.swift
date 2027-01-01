import SwiftUI
import UIKit
import Combine
import OzenKit
import OzenPlatform
import Foundation

extension View {
    /// Lays the view out in `language`'s direction. A sheet doesn't take
    /// it from the screen that opens it but from the phone's own language:
    /// on a phone set to English with Ozen in Hebrew, Settings and every
    /// other sheet came out left to right, Hebrew against the left edge,
    /// over a caption screen that read right to left. So every presented
    /// screen sets it again (`alertOverlay(for:)` does for most).
    func readingDirection(of language: UILanguage) -> some View {
        environment(\.layoutDirection, language.isRightToLeft ? .rightToLeft : .leftToRight)
    }
}

@main
struct OzenApp: App {
    @State private var viewModel: LiveCaptionViewModel
    @State private var waitingRecording: URL?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init() {
        DeviceWord.brand = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        RecordingFiles.sweepCopies()
        ExportScratchFolder.standard.clear()
        RecordingFiles.sweepInboxes()
        if !Self.isRunningTests { MetricKitDiagnostics.shared.start() }
        #if DEBUG
        if let variant = Self.screenshotVariant {
            _viewModel = State(initialValue: LargestTextFixtures.viewModel(variant: variant))
            return
        }
        #endif
        let url = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ozen-settings.json")
        let viewModel = LiveCaptionViewModel(settingsStore: SettingsStore(fileURL: url))
        // The unit tests run inside this app and expect the Hebrew words,
        // whatever language the test phone is set to.
        if !Self.isRunningTests {
            viewModel.writesSystemLanguage = true
            viewModel.applyAppLanguage()
        }
        _viewModel = State(initialValue: viewModel)
    }

    /// A recording handed over before the first-run setup is done waits for
    /// it, so the setup is not covered by a screen it cannot answer.
    private func receiveRecording(_ url: URL) {
        guard viewModel.hasCompletedOnboarding else {
            waitingRecording = url
            return
        }
        Task { await RecordingScreenPresenter.open(url, viewModel: viewModel) }
    }

    private static var isRunningTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    /// UI tests would otherwise meet the system's notification prompt.
    private static var isScreenshotRun: Bool {
        ProcessInfo.processInfo.arguments.contains("-uiTestScreenshots")
    }

    #if DEBUG
    /// `-uiTestScreenshots <variant>`: the UI test target launches with
    /// this to get a canned conversation instead of the real pipeline. See
    /// `ScreenshotFixtures`. Debug builds only — a release build never
    /// reads this argument at all, so it can't be triggered by mistake.
    private static var screenshotVariant: ScreenshotFixtures.Variant? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let flagIndex = arguments.firstIndex(of: "-uiTestScreenshots"),
              flagIndex + 1 < arguments.count
        else { return nil }
        return ScreenshotFixtures.Variant(rawValue: arguments[flagIndex + 1])
    }
    #endif

    private var walkRecording: AnyView? {
        #if DEBUG
        if VoiceOverWalkFixtures.steps.contains("recording") || VoiceOverWalkFixtures.steps.contains("recordingPartway") {
            return AnyView(VoiceOverWalkRecordingScreen(viewModel: viewModel))
        }
        #endif
        return nil
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if let walkRecording {
                    walkRecording
                } else if viewModel.hasCompletedOnboarding {
                    LiveCaptionView(viewModel: viewModel)
                } else {
                    OnboardingView(viewModel: viewModel)
                }
            }
            .environment(\.ozenDisplay, viewModel.display)
            .buttonStyle(OzenButtonStyle())
            .labelStyle(.titleOnly)
            .animation(reduceMotion ? nil : .default, value: viewModel.hasCompletedOnboarding)
            // A home computer's pairing QR code, scanned with the Camera; or
            // a recording another app shares with Ozen, which is a file.
            .onOpenURL { url in
                if url.isFileURL {
                    // A recording that opened the app is what she came
                    // for: the caption screen's first appearance must not
                    // start captions and take the model it needs.
                    _ = viewModel.takeFirstAppearance()
                    receiveRecording(url)
                } else {
                    viewModel.openURL(url)
                }
            }
            .onChange(of: viewModel.hasCompletedOnboarding) { _, completed in
                guard completed, let url = waitingRecording else { return }
                waitingRecording = nil
                receiveRecording(url)
            }
            .alert(
                tr("להתחבר למחשב בבית?", "Connect to the home computer?"),
                isPresented: Binding(
                    get: { viewModel.pendingPairing != nil },
                    set: { if !$0 { viewModel.pendingPairing = nil } }
                ),
                presenting: viewModel.pendingPairing
            ) { pairing in
                Button(tr("להתחבר", "Connect")) {
                    Task { await viewModel.accept(pairing) }
                }
                Button(tr("ביטול", "Cancel"), role: .cancel) {}
            } message: { pairing in
                Text(pairing.confirmationText())
            }
            .modifier(HomeConnectionDialog(access: viewModel.homeAccess))
            .modifier(BackupQuestion(viewModel: viewModel))
            .alert(
                tr("הגיבוי לא יורד", "The backup isn’t downloading"),
                isPresented: Binding(
                    get: { viewModel.backupOfferRefused },
                    set: { viewModel.backupOfferRefused = $0 }
                )
            ) {
                Button(tr("סגירה", "Close"), role: .cancel) {}
            } message: {
                Text(HomeServerBackupRow.message(viewModel.backupModelStatus) ?? tr("אפשר לנסות שוב מההגדרות.", "You can try again in Settings."))
            }
            .alert(
                tr("החיבור למחשב בבית לא נשמר", "The connection to the home computer wasn’t saved"),
                isPresented: Binding(
                    get: { viewModel.pairingSaveFailed },
                    set: { if !$0 { viewModel.pairingSaveFailed = false } }
                )
            ) {
                Button(tr("סגירה", "Close"), role: .cancel) {}
            } message: {
                Text(tr(
                    "הכתוביות ממשיכות כמו קודם. סרקו שוב את הקוד, או בקשו עזרה ממי שהגדיר את הטלפון.",
                    "Captions carry on as before. Scan the code again, or ask whoever set up the phone for help."
                ))
            }
            .alert(
                tr("הקישור למחשב בבית לא תקין", "The home computer link didn’t come through"),
                isPresented: Binding(
                    get: { viewModel.pairingLinkBroken },
                    set: { if !$0 { viewModel.pairingLinkBroken = false } }
                )
            ) {
                Button(tr("סגירה", "Close"), role: .cancel) {}
            } message: {
                Text(tr(
                    "חלק מהקישור חסר או משובש. סרקו שוב מקרוב את הריבוע שעל מסך המחשב, במצלמה של ה־%1.",
                    "Part of the link is missing or garbled. Scan the square on the computer again with the %1 camera, up close.",
                    args: ["\(DeviceWord.brand)"]
                ))
            }
            .alert(
                HomeServerPairing.refusedLinkTitle(),
                isPresented: Binding(
                    get: { viewModel.pairingLinkRefused },
                    set: { if !$0 { viewModel.pairingLinkRefused = false } }
                )
            ) {
                Button(tr("סגירה", "Close"), role: .cancel) {}
            } message: {
                Text(HomeServerPairing.refusedLinkText())
            }
            // A direct switch between modes can retry a permission check
            // interrupted by locking the phone.
            .onChange(of: BackgroundAlertPolicy.listeningMode(
                isListening: viewModel.phase.isListening,
                isListeningForSoundsOnly: viewModel.isListeningForSoundsOnly
            )) { _, mode in
                guard mode != .stopped, !Self.isRunningTests, !Self.isScreenshotRun else { return }
                Task { @MainActor in
                    let ask = await BackgroundAlertPolicy.shouldAskPermission(
                        readPermission: { await AlertNotifier.shared.isAllowed() },
                        currentState: {
                            (
                                alertsWhenScreenOff: viewModel.notifyWhenInBackground,
                                isListening: viewModel.phase.isListening,
                                isListeningForSoundsOnly: viewModel.isListeningForSoundsOnly,
                                isActive: UIApplication.shared.applicationState == .active
                            )
                        }
                    )
                    if ask { _ = await AlertNotifier.shared.requestAuthorization() }
                }
            }
            // When a free Apple ID install stops opening, and a reminder
            // the day before.
            .task { await InstallExpiryStatus.shared.load() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { InstallExpiryStatus.shared.refreshReminder() }
                if phase == .active && !Self.isRunningTests { viewModel.applyAppLanguage() }
                if phase != .active { viewModel.flushPendingSettingsSave() }
                if phase == .background { AlertNotifier.shared.sendLockScreenTestIfArmed() }
            }
            // iOS is about to end apps for memory; see handleMemoryWarning.
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
                viewModel.handleMemoryWarning(footprintBytes: DeviceMemory.footprintBytes())
            }
            // Closing the app on purpose is not a cut-off; see ListeningRecorder.
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.willTerminateNotification)) { _ in
                viewModel.appWillTerminate()
            }
            // Right to left in Hebrew. Under this, SwiftUI's `.leading` is
            // the right edge: text and a row's icon go on `.leading`, never
            // `.trailing`, and so follow the language. Caption lines are
            // right to left in both (see `CaptionRow`).
            .readingDirection(of: viewModel.uiLanguage)
            // Every word on screen is picked when it's drawn: a new
            // language draws everything again.
            .id(viewModel.uiLanguage)
        }
        // A speech model file that finished downloading while she was in
        // another app, or with the phone locked, wakes Ozen for a moment to
        // put it in place and ask for the next (see ReleaseDownloadSession).
        .backgroundTask(.urlSession(ReleaseDownloadSession.identifier)) {
            await ReleaseDownloadSession.shared.deliverBackgroundEvents()
        }
    }
}
