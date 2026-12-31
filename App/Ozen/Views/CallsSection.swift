import OzenKit
import SwiftUI
import UIKit

/// Settings, "Calls". Off, it is one switch and nothing else in Ozen
/// changes. On, it says whether calls can arrive and leads to the two ways
/// they do: the person's own number, and a link to hand out.
struct CallsSection<Header: View>: View {
    @Bindable var viewModel: LiveCaptionViewModel
    @ViewBuilder let header: Header
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Calls were turned off here just now. If the phone still forwards its
    /// calls, they would lead nowhere, and only the phone itself knows.
    @State private var turnedOff = false
    /// Before the iPhone's own question, why it comes.
    @State private var explainsMicrophone = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var on: Bool { viewModel.callSettings.takesCalls }

    var body: some View {
        Section {
            Toggle(isOn: Binding(
                get: { on },
                set: { enabled in
                    withAnimation(reduceMotion ? nil : .default) { viewModel.callSettings.takesCalls = enabled }
                    turnedOff = !enabled
                    guard enabled else { return }
                    // Now, and not when the first call is there.
                    viewModel.refreshMicrophoneAccess()
                    if viewModel.microphoneAccess == .notAsked {
                        explainsMicrophone = true
                    } else {
                        Task { await viewModel.askToNotifyAboutCalls() }
                    }
                }
            )) {
                Label(CallText.takeCalls, systemImage: "phone.badge.waveform")
            }
            .accessibilityIdentifier("takesCallsToggle")
            .alert(tr("המיקרופון", "The microphone"), isPresented: $explainsMicrophone) {
                Button(CallText.goOn) {
                    Task {
                        await viewModel.askForTheMicrophone()
                        await viewModel.askToNotifyAboutCalls()
                    }
                }
            } message: {
                Text(CallText.microphoneForCalls)
            }
            .task(id: scenePhase) { viewModel.refreshMicrophoneAccess() }
            if turnedOff {
                Label {
                    Text(CallText.turnOffForwardingToo).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                }
                .foregroundStyle(.readable(.orange))
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("stillForwardedNote")
                .announcing(CallText.turnOffForwardingToo, whenTurningTrue: true, alsoWhenFirstShown: true)
            }
            if on {
                // Not "ready" while callers wouldn't hear anything.
                if viewModel.microphoneAccess == .allowed || viewModel.calls.line.state != .ready {
                    CallLineStatus(state: viewModel.calls.line.state)
                }
                if viewModel.microphoneAccess != .allowed { microphoneNote }
                NavigationLink {
                    OwnNumberView(viewModel: viewModel)
                } label: {
                    Label(CallText.ownNumber, systemImage: "phone")
                }
                .accessibilityIdentifier("ownNumberRow")
                NavigationLink {
                    CallLinkView(viewModel: viewModel)
                } label: {
                    Label(CallText.callLink, systemImage: "link")
                }
                .accessibilityIdentifier("callLinkRow")
                callerVoicePicker
                    .accessibilityIdentifier("callerVoicePicker")
            }
        } header: {
            header
        } footer: {
            VStack(alignment: .leading, spacing: 8) {
                Text(CallText.intro)
                if on {
                    Text(CallText.callerVoiceNote)
                    Text(CallText.privacy)
                    Text(CallText.notForEmergencies)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

extension CallsSection {
    /// In a menu only the first and last letters of the choice fit at the
    /// largest text. There each has a row of its own, as for sound alerts.
    @ViewBuilder
    private var callerVoicePicker: some View {
        let picker = Picker(selection: $viewModel.callSettings.callerVoice) {
            Text(CallText.callerVoiceEar).tag(CallerVoice.ear)
            Text(CallText.callerVoiceLoud).tag(CallerVoice.aloud)
            Text(CallText.callerVoiceNone).tag(CallerVoice.off)
        } label: {
            Label(CallText.callerVoice, systemImage: "speaker.wave.2")
        }
        if dynamicTypeSize.isAccessibilitySize {
            picker.pickerStyle(.inline)
        } else {
            picker
        }
    }

    private var microphoneNote: some View {
        let refused = viewModel.microphoneAccess == .refused
        let text = refused ? CallText.microphoneRefused : CallText.microphoneForCalls
        return VStack(alignment: .leading, spacing: 8) {
            Label {
                Text(text).fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "mic.slash.fill")
            }
            .foregroundStyle(.readable(.orange))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("callMicrophoneAccess")
            .announcing(text, whenTurningTrue: refused, alsoWhenFirstShown: true)
            if refused {
                Button(tr("פתיחת הגדרות הטלפון", "Open the phone’s settings")) {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                .accessibilityIdentifier("openMicrophoneSettings")
            } else {
                Button(tr("לאשר את המיקרופון", "Approve the microphone")) { Task { await viewModel.askForTheMicrophone() } }
                    .accessibilityIdentifier("approveMicrophone")
            }
        }
    }
}

/// Whether calls can arrive, in plain words, and the way to fix it.
struct CallLineStatus: View {
    let state: CallLineState
    @Environment(\.openURL) private var openURL

    struct Words: Equatable {
        enum Help: Equatable { case none, setUp, update }
        let text: String
        let systemImage: String
        let hue: BannerPalette.Hue?
        var help = Help.none
    }

    static func words(for state: CallLineState) -> Words {
        switch state {
        case .off, .connecting: Words(text: CallText.connectingComputer, systemImage: "hourglass", hue: nil)
        case .ready: Words(text: CallText.ready, systemImage: "checkmark.circle.fill", hue: .green)
        case .unreachable: Words(text: CallText.waitingForComputer, systemImage: "desktopcomputer.trianglebadge.exclamationmark", hue: .orange)
        case .needsAttention(.notSetUp): Words(text: CallText.noComputer, systemImage: "desktopcomputer", hue: .orange, help: .setUp)
        case .needsAttention(.refused): Words(text: HomeServer.pairingChangedText(), systemImage: "key.slash", hue: .red)
        case .needsAttention(.needsUpdate): Words(text: CallText.computerNeedsUpdate, systemImage: "arrow.triangle.2.circlepath", hue: .orange, help: .update)
        }
    }

    var body: some View {
        let words = Self.words(for: state)
        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text(words.text)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: words.systemImage)
            }
            .foregroundStyle(.readable(words.hue.map(Color.systemTint) ?? .secondary))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("callLineStatus")
            .announcingEachChange(of: words.text)
            if words.help == .update {
                Link(HomeServerUpdateNotice.helpButton(), destination: HomeServerUpdateNotice.helpURL)
            }
        }
        if words.help == .setUp {
            NavigationLink(tr("איך מכינים את המחשב בבית", "How to set up the home computer")) { HomeServerGuideView() }
        }
    }
}

/// For whoever sets up the phone: whether it works, the simple screen, and
/// how to forward all calls.
struct OwnNumberView: View {
    @Bindable var viewModel: LiveCaptionViewModel
    @ScaledMetric(relativeTo: .headline) private var numberCircle = 30.0
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var ready: Bool { Self.mayForward(phoneCanBeWoken: viewModel.calls.canBeWoken, computer: viewModel.calls.line.reach) }

    /// Forwarded calls ring nowhere else, so nobody is told to forward them
    /// before every part is known to work.
    /// The computer has a line of its own at the phone company, and can wake
    /// a phone. Nil until it says so.
    static func mayForward(phoneCanBeWoken: Bool, computer: CallReach?) -> Bool {
        phoneCanBeWoken && computer?.line == true && computer?.push == true
    }

    static var steps: [String] {
        [CallText.forwardingOpen, CallText.forwardingTurnOn, CallText.forwardingNumber, CallText.forwardingTry]
    }

    var body: some View {
        List {
            Section {
                if ready || viewModel.calls.line.state != .ready {
                    CallLineStatus(state: viewModel.calls.line.state)
                }
                if !ready {
                    before(CallText.ownNumberNotReady, systemImage: "hourglass")
                        .foregroundStyle(.readable(.orange))
                        .announcing(CallText.ownNumberNotReady, whenTurningTrue: true, alsoWhenFirstShown: true)
                        .accessibilityIdentifier("ownNumberNotReady")
                }
            } footer: {
                note(ready ? [CallText.forHelper, CallText.ownNumberIntro, CallText.computerDown] : [CallText.forHelper])
            }
            Section {
                Toggle(isOn: $viewModel.callSettings.usesSimpleScreen) {
                    Label(CallText.simpleScreen, systemImage: "textformat.size.larger")
                }
                .accessibilityIdentifier("simpleCallScreenToggle")
            } footer: {
                note([CallText.simpleScreenNote])
            }
            beforehand
            if ready { forwarding }
            Section {
                Text(CallText.forwardingTurnOff)
                    .fixedSize(horizontal: false, vertical: true)
            } header: {
                heading(CallText.forwardingStop)
            }
        }
        .headerProminence(.increased)
        .navigationTitle(CallText.ownNumber)
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("ownNumberScreen")
    }

    /// Always there: it is what makes the rest ready.
    private var beforehand: some View {
        Section {
            before(CallText.ownNumberNeeds, systemImage: "phone.badge.plus")
            before(CallText.providerCharges, systemImage: "creditcard")
            before(CallText.forwardingCost, systemImage: "exclamationmark.circle")
        } header: {
            heading(CallText.beforeForwarding)
        }
    }

    private var forwarding: some View {
        Section {
            ForEach(Array(Self.steps.enumerated()), id: \.offset) { index, step in
                numbered(index + 1, step)
            }
        } header: {
            heading(CallText.forwardingTitle)
        } footer: {
            note([CallText.forwardingMissing])
        }
    }

    private func heading(_ text: String) -> some View {
        Text(text)
            .textCase(nil)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    private func note(_ paragraphs: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(paragraphs, id: \.self) { Text($0) }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func before(_ text: String, systemImage: String) -> some View {
        Label {
            Text(text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: systemImage)
        }
        .accessibilityElement(children: .combine)
    }

    private func numbered(_ number: Int, _ text: String) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        return layout {
            Text("\(number)")
                .font(.headline.monospacedDigit())
                .foregroundStyle(.white)
                .frame(width: numberCircle, height: numberCircle)
                .background(OzenPalette.tealFill, in: Circle())
                .accessibilityHidden(true)
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(number). \(text)")
    }
}

struct CallLinkView: View {
    @Bindable var viewModel: LiveCaptionViewModel
    @State private var askingAboutNewLink = false
    /// Saved once it is typed: each save connects to the computer again.
    @State private var name = ""
    @FocusState private var namingFocused: Bool
    @Environment(\.openURL) private var openURL

    private var calls: CallsModel { viewModel.calls }

    var body: some View {
        List {
            Section {
                CallLineStatus(state: calls.line.state)
                if calls.line.needsAwayAddress {
                    warning(CallText.needsAwayAddress, systemImage: "house.fill")
                    NavigationLink(tr("איך מכינים את המחשב בבית", "How to set up the home computer")) { HomeServerGuideView() }
                }
                if viewModel.pipeline.soundsOnlyShown {
                    warning(CallText.soundsOnlyNow, systemImage: "moon.zzz.fill")
                }
                if viewModel.notificationReach?.allowed == false {
                    warning(CallText.notificationsOff, systemImage: "bell.slash.fill")
                    Button(tr("פתיחת הגדרות הטלפון", "Open the phone’s settings")) {
                        if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                    }
                }
                if let link = calls.line.link {
                    ShareLink(item: CallText.shareMessage(link.absoluteString)) {
                        Label(CallText.shareLink, systemImage: "square.and.arrow.up")
                            .font(.body.weight(.semibold))
                    }
                    .accessibilityIdentifier("shareCallLink")
                }
            } footer: {
                note([CallText.linkIntro, CallText.linkNeeds])
            }
            Section {
                TextField(CallText.shownName, text: $name)
                    .accessibilityLabel(CallText.shownName)
                    .textContentType(.name)
                    .submitLabel(.done)
                    .focused($namingFocused)
                    .onAppear { name = viewModel.callSettings.nameShownToCallers }
                    .onSubmit(saveName)
                    .onChange(of: namingFocused) { _, focused in if !focused { saveName() } }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("nameShownToCallers")
            } header: {
                Text(CallText.shownName).textCase(nil).accessibilityHidden(true)
            } footer: {
                note([CallText.shownNameNote])
            }
            Section {
                Toggle(CallText.showHeard, isOn: $viewModel.callSettings.showsCallerWhatWasHeard)
                    .accessibilityIdentifier("showsHeardToggle")
            } footer: {
                note([CallText.showHeardNote])
            }
            if calls.line.link != nil {
                Section {
                    Button(CallText.newLink, role: .destructive) { askingAboutNewLink = true }
                        .disabled(calls.newLink == .making)
                        .accessibilityIdentifier("makeNewCallLink")
                    if let text = Self.newLinkText(calls.newLink) {
                        Text(text)
                            .fixedSize(horizontal: false, vertical: true)
                            .foregroundStyle(.readable(calls.newLink == .unconfirmed ? .orange : calls.newLink == .ready ? .green : .secondary))
                            .announcingEachChange(of: text, alsoWhenFirstShown: true)
                            .accessibilityIdentifier("newCallLinkResult")
                    }
                }
            }
            Section {
            } footer: {
                note([CallText.onlyWhileOpen, CallText.quietAtNight] + (viewModel.quietHours.isEnabled ? [CallText.quietHours] : []))
            }
        }
        .navigationTitle(CallText.callLink)
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .accessibilityIdentifier("callLinkScreen")
        .asksBeforeNewCallLink($askingAboutNewLink, calls: calls)
        .onDisappear {
            saveName()
            calls.forgetNewLink()
        }
        .task { viewModel.refreshNotificationsAllowed() }
    }

    private func saveName() {
        let typed = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        guard typed != viewModel.callSettings.nameShownToCallers else { return }
        viewModel.callSettings.nameShownToCallers = typed
    }

    static func newLinkText(_ state: CallsModel.NewLink) -> String? {
        switch state {
        case .idle: nil
        case .making: CallText.makingNewLink
        case .ready: CallText.newLinkReady
        case .unconfirmed: CallText.newLinkUnconfirmed
        }
    }

    private func warning(_ text: String, systemImage: String) -> some View {
        Label {
            Text(text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: systemImage)
        }
        .foregroundStyle(.readable(.orange))
        .accessibilityElement(children: .combine)
    }

    private func note(_ paragraphs: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(paragraphs, id: \.self) { Text($0) }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

extension View {
    func asksBeforeNewCallLink(_ asking: Binding<Bool>, calls: CallsModel) -> some View {
        confirmationDialog(CallText.newLinkQuestion, isPresented: asking, titleVisibility: .visible) {
            Button(CallText.newLink, role: .destructive) { calls.makeNewLink() }
            Button(tr("ביטול", "Cancel"), role: .cancel) {}
        } message: {
            Text(CallText.newLinkWarning)
        }
    }
}
