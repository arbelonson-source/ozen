import OzenKit
import SwiftUI

/// Over the captions during a call: who, how long, whether the microphone is
/// on, and hang up. Slim, since the captions are what the person came for.
/// What can't be heard is written: a quiet line, a microphone that is off.
struct CallBar: View {
    let call: IncomingCall
    /// When it connected; nil while it is still being connected.
    let since: TimeInterval?
    let microphoneIsOn: Bool
    let isMuted: Bool
    let isQuiet: Bool
    var nobodySpeaks = false
    var roomUnheard = false
    /// The microphone doesn't reach the caller, and nobody turned it off.
    var callerUnheard = false
    let endsSoon: Bool
    let theme: CaptionTheme
    /// Over another screen, which needs the room.
    var isCompact = false
    /// Sideways with the keyboard up: what somebody types comes first, and
    /// the call keeps one line with who it is, the microphone and the way out.
    var isSlim = false
    var loudspeaker: CallsModel.Loudspeaker?
    /// Nobody was asked for the microphone yet. After a refusal nothing is
    /// offered here: iOS closes an app whose permission is changed in the
    /// phone's settings, and the call with it. The card after the call does.
    var isRefused = false
    var onAllow: (() -> Void)?
    @Environment(\.screenIsLow) private var screenIsLow
    let onMicrophone: () -> Void
    let onHangUp: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// What the microphone doesn't do, wherever it is shown. Over another
    /// screen, which needs the room, without what follows for the alerts.
    private var microphoneNote: String {
        let caller = callerUnheard && !isMuted ? [CallText.callerUnheard] : []
        let room = roomUnheard ? [CallText.roomUnheard] + (isCompact ? [] : [CallText.roomUnheardAlerts]) : []
        // At the largest text the captions need the line more.
        let later = isRefused && !isCompact && !screenIsLow && !dynamicTypeSize.isAccessibilitySize ? [CallText.microphoneAfterCall] : []
        return (caller + room + (caller.isEmpty ? [] : later)).joined(separator: " ")
    }
    private var isDead: Bool { since != nil && !microphoneIsOn }
    /// "Microphone off" would be about a button nobody pressed.
    private var namesMicrophone: Bool { isMuted || (microphoneNote.isEmpty && !screenIsLow) }
    /// Sideways there is no height for more than a row.
    private var isLow: Bool { isCompact || screenIsLow || verticalSizeClass == .compact }
    private var large: Bool { dynamicTypeSize.isAccessibilitySize && !isLow }
    private var live: Color { Color.green.readable(on: theme.colorScheme) }
    private var warning: Color { Color.orange.readable(on: theme.colorScheme) }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        VStack(alignment: .leading, spacing: 6) {
            if isSlim {
                HStack(spacing: 10) {
                    Text(CallPresentation.title(call))
                        .font(.headline)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("callBarStatus")
                    // An icon takes no height, and muting stays in reach.
                    microphoneButton
                    Button(action: onHangUp) {
                        Label(CallText.hangUp, systemImage: "phone.down.fill")
                            .font(.headline)
                            .lineLimit(1)
                            .fixedSize()
                            .padding(.horizontal, 14)
                            .frame(minWidth: 64, minHeight: 44)
                            .foregroundStyle(.white)
                            .background(Color.red.deepShade, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("callHangUp")
                }
            } else if large {
                VStack(alignment: .leading, spacing: 10) {
                    words
                    HStack(spacing: 10) {
                        loudspeakerButton
                        microphoneButton
                        hangUpButton
                    }
                }
            } else {
                HStack(spacing: 10) {
                    words
                    loudspeakerButton
                    microphoneButton
                    hangUpButton
                }
            }
            if !microphoneNote.isEmpty, !isSlim {
                // Up to three sentences: at the largest sizes they would
                // push the captions off a small phone.
                Text(microphoneNote)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(warning)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.trailing, large ? 0 : 8)
                    .transition(.opacity)
                    .accessibilityIdentifier("callMicrophoneNote")
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                    .padding(.bottom, 4)
                if let onAllow, !isCompact {
                    Button(action: onAllow) {
                        Text(tr("לאשר את המיקרופון", "Approve the microphone"))
                            .font(.subheadline.weight(.semibold))
                            .underline()
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                    .accessibilityIdentifier("callAllowsMicrophone")
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .dynamicTypeSize(...(isLow ? DynamicTypeSize.xxLarge : .accessibility3))
        .padding(.leading, 16)
        .padding(.trailing, large ? 16 : isSlim ? 2 : 8)
        .padding(.vertical, isSlim ? 2 : 8)
        .frame(maxWidth: 720)
        .foregroundStyle(theme.chrome)
        .background(theme.background, in: shape)
        .background(theme.chrome.opacity(theme.cardFill), in: shape)
        .overlay(shape.strokeBorder(since == nil ? theme.pendingText : live, lineWidth: 1.5).allowsHitTesting(false))
        .padding(.horizontal, 10)
        .padding(.top, isSlim ? 2 : 6)
        .animation(reduceMotion ? nil : .snappy(duration: 0.3), value: isQuiet)
        .animation(reduceMotion ? nil : .snappy(duration: 0.3), value: nobodySpeaks)
        .animation(reduceMotion ? nil : .snappy(duration: 0.3), value: microphoneNote)
        .animation(reduceMotion ? nil : .snappy(duration: 0.3), value: since)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("callBar")
        .announcing(CallText.connected, whenTurningTrue: since != nil && !isCompact)
        // Only once it is true: without the permission, or muted, nobody is
        // told that they are heard.
        .announcing(CallText.callerHears, whenTurningTrue: since != nil && microphoneIsOn && !isCompact)
        .announcing(microphoneNote, whenTurningTrue: !microphoneNote.isEmpty)
        .announcing(CallText.quietLine, whenTurningTrue: isQuiet)
        .announcing(CallText.endsSoon, whenTurningTrue: endsSoon)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(CallPresentation.title(call))
                .font(.headline)
                .lineLimit(large || screenIsLow ? 2 : 1)
            if let since {
                TimelineView(.periodic(from: Date(timeIntervalSince1970: since), by: 1)) { clock in
                    status(time: CallPresentation.duration(clock.date.timeIntervalSince1970 - since))
                }
            } else {
                Text(CallText.connecting)
                    .font(.subheadline)
                    .foregroundStyle(theme.pendingText)
            }
            if isCompact {
                EmptyView()
            } else if isQuiet {
                note(CallText.quietLine, systemImage: "speaker.slash.fill")
            } else if nobodySpeaks, microphoneNote.isEmpty {
                note(CallText.nobodySpeaks, systemImage: "ellipsis", calm: true)
            }
            if endsSoon {
                note(CallText.endsSoon, systemImage: "hourglass")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits([.isHeader, .updatesFrequently])
        .accessibilityIdentifier("callBarStatus")
    }

    @ViewBuilder
    private func status(time: String) -> some View {
        let time = Text(verbatim: time).monospacedDigit().foregroundStyle(live).fontWeight(.semibold)
        let microphone = Text(microphoneIsOn ? CallText.microphoneOn : CallText.microphoneOff)
            .foregroundStyle(microphoneIsOn ? theme.pendingText : warning)
            .fontWeight(microphoneIsOn ? .regular : .semibold)
        Group {
            if !namesMicrophone {
                time
            } else if large {
                VStack(alignment: .leading, spacing: 2) {
                    time
                    microphone
                }
            } else {
                time + Text(verbatim: " · ").foregroundStyle(theme.pendingText) + microphone
            }
        }
        .font(.subheadline)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func note(_ text: String, systemImage: String, calm: Bool = false) -> some View {
        Label(text, systemImage: systemImage)
            .font(.subheadline.weight(calm ? .regular : .semibold))
            .foregroundStyle(calm ? theme.pendingText : warning)
            .fixedSize(horizontal: false, vertical: true)
            .transition(.opacity)
    }

    @ViewBuilder
    private var loudspeakerButton: some View {
        if let loudspeaker, !isCompact {
            Button { loudspeaker.set(!loudspeaker.isOn) } label: {
                Image(systemName: loudspeaker.isOn ? "speaker.wave.3.fill" : "speaker.wave.2")
                    .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                    .font(.title3.weight(.semibold))
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                    .frame(minWidth: 52, maxWidth: large ? .infinity : nil, minHeight: 52)
                    .foregroundStyle(loudspeaker.isOn ? theme.background : theme.chrome)
                    .background(loudspeaker.isOn ? theme.chrome : theme.chrome.opacity(0.14), in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(SpeakingRoute.speakerButton)
            .accessibilityAddTraits(loudspeaker.isOn ? .isSelected : [])
            .accessibilityShowsLargeContentViewer { Label(SpeakingRoute.speakerButton, systemImage: "speaker.wave.3.fill") }
            .accessibilityIdentifier("callLoudspeaker")
        }
    }

    private var microphoneButton: some View {
        Button(action: onMicrophone) {
            Image(systemName: isMuted || isDead ? "mic.slash.fill" : "mic.fill")
                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                .font(.title3.weight(.semibold))
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .frame(minWidth: 52, maxWidth: large ? .infinity : nil, minHeight: isSlim ? 44 : 52)
                .foregroundStyle(isMuted ? .white : isDead ? warning : theme.chrome)
                .background(isMuted ? Color.orange.deepShade : theme.chrome.opacity(0.14), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(since == nil)
        .opacity(since == nil ? 0.5 : 1)
        .accessibilityLabel(isMuted ? CallText.turnMicrophoneOn : CallText.turnMicrophoneOff)
        .accessibilityValue(isDead && !isMuted ? CallText.callerUnheard : "")
        .accessibilityShowsLargeContentViewer {
            Label(isMuted ? CallText.turnMicrophoneOn : CallText.turnMicrophoneOff, systemImage: isMuted ? "mic.fill" : "mic.slash.fill")
        }
        .accessibilityIdentifier("callMicrophone")
    }

    private var hangUpButton: some View {
        Button(action: onHangUp) {
            Image(systemName: "phone.down.fill")
                .font(.title3.weight(.semibold))
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .frame(minWidth: 64, maxWidth: large ? .infinity : nil, minHeight: 52)
                .foregroundStyle(.white)
                .background(Color.red.deepShade, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(CallText.hangUp)
        .accessibilityShowsLargeContentViewer {
            Label(CallText.hangUp, systemImage: "phone.down.fill")
        }
        .accessibilityIdentifier("callHangUp")
    }
}

extension CallBar {
    init(viewModel: LiveCaptionViewModel, call: IncomingCall, theme: CaptionTheme, isCompact: Bool = false, isSlim: Bool = false) {
        let calls = viewModel.calls
        self.init(
            call: call, since: calls.connectedSince, microphoneIsOn: viewModel.callHearsMicrophone,
            isMuted: calls.line.isMuted, isQuiet: calls.line.isQuiet, nobodySpeaks: calls.nobodySpeaks,
            roomUnheard: viewModel.callRoomIsUnheard, callerUnheard: viewModel.callerCannotHear, endsSoon: calls.line.endsSoon,
            theme: theme, isCompact: isCompact, isSlim: isSlim, loudspeaker: calls.loudspeaker, isRefused: viewModel.callMicrophoneAccess == .refused, onAllow: viewModel.callMicrophoneAccess == .notAsked ? { Task { await viewModel.askForTheMicrophone() } } : nil,
            onMicrophone: { calls.toggleMicrophone() }, onHangUp: { calls.hangUp() }
        )
    }
}
