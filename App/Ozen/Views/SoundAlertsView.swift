import SwiftUI
import OzenKit

/// Which household and safety sounds get a banner. Grouped by importance,
/// each sound individually mutable, and anything this device's classifier
/// doesn't actually know is shown greyed out rather than promised.
struct SoundAlertsView: View {
    @Bindable var viewModel: LiveCaptionViewModel
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// A menu shows the chosen choice beside its label, and at the largest
    /// text sizes only its first and last letters fit. There, as with the
    /// colors in Settings, each choice is a row of its own with a checkmark.
    @ViewBuilder
    private var floorPicker: some View {
        let picker = Picker(tr("להתריע על", "Alert for"), selection: $viewModel.soundAlertPreferences.minimumImportance) {
            ForEach(SoundEvent.Importance.allCases.reversed(), id: \.self) { importance in
                Text(Self.floorName(importance)).tag(importance)
            }
        }
        if dynamicTypeSize.isAccessibilitySize {
            picker.pickerStyle(.inline)
        } else {
            picker
        }
    }

    private var grouped: [(SoundEvent.Importance, [SoundEvent])] {
        SoundEvent.Importance.allCases.reversed().compactMap { importance in
            let events = SoundEventCatalog.listed.filter { $0.importance == importance }
            return events.isEmpty ? nil : (importance, events)
        }
    }

    var body: some View {
        List {
            Section {
                Toggle(tr("התראות על צלילים", "Sound alerts"), isOn: $viewModel.soundAlertPreferences.isEnabled)
                    .fontWeight(.semibold)
                floorPicker
                    .disabled(!viewModel.soundAlertPreferences.isEnabled)
                alertNote(
                    tr("אוזן היא כלי עזר, ולא מערכת התרעה מאושרת. אל תסתמכו עליה במצבים שבהם אפשר להיפגע או בשעת חירום: השאירו את גלאי העשן במקומם, ואת ההתרעות של פיקוד העורף פעילות.", "Ozen is a helper, not a certified alarm. Don’t rely on it where you could be hurt or in an emergency: keep your smoke alarms, and keep official emergency alerts turned on."),
                    systemImage: "exclamationmark.triangle.fill"
                )
            } footer: {
                Text(tr("הזיהוי נעשה בטלפון בלבד, על אותו קול שמשמש לכתוביות. אותו צליל לא יופיע שוב במשך 20 שניות.", "Detection happens only on the phone, using the same audio as the captions. The same sound won’t appear again for 20 seconds."))
                    .fixedSize(horizontal: false, vertical: true)
            }

            SoundsOnlySection(viewModel: viewModel)
            notificationSection
            vibrationSamples

            if viewModel.knownSoundIdentifiers == nil {
                Section {
                    alertNote(
                        tr("אי אפשר לבדוק אילו צלילים המכשיר הזה מזהה; כל הצלילים מוצגים.", "Can’t check which sounds this device recognizes; all sounds are shown."),
                        systemImage: "questionmark.circle.fill"
                    )
                }
            }

            ForEach(grouped, id: \.0) { importance, events in
                soundGroup(importance, events: events)
            }
        }
        .headerProminence(.increased)
        .accessibilityIdentifier("soundAlertsScreen")
        .navigationTitle(tr("צלילים בבית", "Sounds at home"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private var iconAndText: AnyLayout {
        dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))
    }

    private func alertNote(_ message: String, systemImage: String) -> some View {
        iconAndText {
            Image(systemName: systemImage)
                .foregroundStyle(.readable(.orange))
                .accessibilityHidden(true)
            Text(message)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.subheadline)
    }

    private var notificationSection: some View {
        let advice = Self.focusAdvice(for: viewModel.soundAlertPreferences)
        return Section {
            if viewModel.notifyWhenInBackground, let reach = viewModel.notificationReach, reach != .full,
               let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                Link(AwayAlertsBlockedBanner.title(reach), destination: url)
                    .accessibilityHint(tr("פתיחת הגדרות הטלפון", "Open the phone’s settings"))
            }
            if CameraTorch.exists {
                VStack(alignment: .leading, spacing: 6) {
                    Toggle(tr("הבהוב בפנס המצלמה", "Flash the camera light"), isOn: $viewModel.flashCameraLight)
                        .accessibilityIdentifier("flashCameraLightToggle")
                    Text(tr("המתג הזה פועל רק כשהטלפון לא נעול ואוזן מוצגת על המסך.", "This switch works only when the phone is unlocked and Ozen is on screen."))
                        .font(.footnote)
                        .foregroundStyle(.readable(.secondary))
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Label(tr("בטלפון הזה אין פנס מצלמה", "This phone has no camera light"), systemImage: "flashlight.off.fill")
            }
            if advice != nil {
                NightAlertsRow(ozenAlerts: $viewModel.notifyWhenInBackground)
            }
        } footer: {
            if let advice {
                Text(advice)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    static func focusAdvice(for preferences: SoundAlertPreferences) -> String? {
        guard preferences.isEnabled else { return nil }
        return tr("בהגדרות ← ריכוז, ב״שינה״ וב״נא לא להפריע״, הוסיפו את אוזן לרשימת היישומים המורשים. התראות על צלילים דחופים יכולות להופיע בזמן ריכוז אם התראות רגישות לזמן מופעלות גם לאוזן וגם במצב הריכוז הפעיל.", "In Settings > Focus, allow Ozen under Apps for Sleep and Do Not Disturb. Urgent sound alerts may get through Focus if Time Sensitive notifications are enabled for Ozen and the active Focus.")
    }

    private func soundGroup(_ importance: SoundEvent.Importance, events: [SoundEvent]) -> some View {
        let note = Self.silencedGroupNote(for: importance, preferences: viewModel.soundAlertPreferences)
        return Section {
            if let note {
                alertNote(note, systemImage: "bell.slash.fill")
            }
            ForEach(events) { event in
                SoundEventRow(
                    event: event,
                    isSupported: SoundEventCatalog.sameSound(as: event.identifier).contains { viewModel.isSoundEventSupported($0) },
                    isOn: Binding(
                        get: { !viewModel.soundAlertPreferences.isMuted(event.identifier) },
                        set: { viewModel.setSoundEvent(event.identifier, muted: !$0) }
                    ),
                    nearMiss: viewModel.pipeline.soundNearMisses.entry(for: event),
                    isSensitive: Binding(
                        get: { viewModel.soundAlertPreferences.isSensitive(event.identifier) },
                        set: { viewModel.setSoundEvent(event.identifier, sensitive: $0) }
                    )
                )
                .disabled(note != nil)
                .accessibilityHint(note ?? "")
            }
        } header: {
            Label {
                Text(Self.groupName(importance))
            } icon: {
                Image(systemName: Self.groupImage(importance))
                    .foregroundStyle(.readable(Self.tint(importance)))
                    .accessibilityHidden(true)
            }
            .textCase(nil)
            .accessibilityAddTraits(.isHeader)
        }
    }

    private var vibrationSamples: some View {
        Section {
            sampleButton(tr("חירום: אזעקה, גלאי עשן", "Emergency: alarm, smoke detector"), vibration: .pattern(for: .critical), importance: .critical)
            sampleButton(tr("חשוב: צלצול בדלת, דפיקה בדלת, בכי של תינוק", "Important: doorbell, knock at the door, baby crying"), vibration: .pattern(for: .high), importance: .high)
            sampleButton(tr("צליל אחר בבית", "Other sound at home"), vibration: .pattern(for: .medium), importance: .medium)
            sampleButton(tr("מילה מהרשימה, כמו השם שלכם", "A word from the list, like your name"), vibration: .keyword)
            sampleButton(tr("מישהו מתחיל לדבר אחרי שקט", "Someone starts speaking after silence"), vibration: .speechResumed)
        } header: {
            Text(tr("הרטט של כל התראה", "How each alert feels"))
                .textCase(nil)
                .accessibilityAddTraits(.isHeader)
        } footer: {
            Text(tr("כשהאפליקציה פתוחה, לכל סוג התראה רטט שונה, כך שאפשר לדעת מה קרה גם בלי להסתכל. הקישו כדי לנסות.", "When the app is open, each kind of alert vibrates differently, so you can tell what happened without looking. Tap to feel it."))
        }
    }

    private func sampleButton(_ title: String, vibration: AlertVibration, importance: SoundEvent.Importance = .low) -> some View {
        Button {
            // Captions may be listening behind this screen.
            guard viewModel.pipeline.startBuzz(vibration, importance: importance) else { return }
            AlertHapticPlayer.shared.play(vibration)
            viewModel.flashCameraLight(for: vibration, importance: importance)
        } label: {
            iconAndText {
                Image(systemName: "iphone.radiowaves.left.and.right")
                    .accessibilityHidden(true)
                Text(title)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(title)
        .accessibilityHint(tr("הקישו כדי להרגיש את הרטט", "Tap to feel the vibration"))
    }

    // A saved switch can still read "on" even when the whole group is silent.
    static func silencedGroupNote(for group: SoundEvent.Importance, preferences: SoundAlertPreferences) -> String? {
        guard !preferences.isEnabled || group < preferences.minimumImportance else { return nil }
        return silencedGroupNote(alertsOn: preferences.isEnabled, floor: preferences.minimumImportance)
    }

    static func silencedGroupNote(alertsOn: Bool, floor: SoundEvent.Importance) -> String {
        alertsOn
            ? tr("על הצלילים האלה לא תקבלו התראה עכשיו, כי למעלה נבחר ״%1״.", "You won’t be alerted to these sounds now, because “%1” is chosen above.", args: ["\(floorName(floor))"])
            : tr("ההתראות על צלילים כבויות, ולכן לא תקבלו התראה על הצלילים האלה.", "Sound alerts are off, so you won’t be alerted to these sounds.")
    }

    static func floorName(_ importance: SoundEvent.Importance) -> String {
        switch importance {
        case .critical: return tr("חירום בלבד", "Emergency only")
        case .high: return tr("חשוב ומעלה", "Important and above")
        case .medium: return tr("צלילי בית ומעלה", "Home sounds and above")
        case .low: return tr("הכול", "Everything")
        }
    }

    static func groupName(_ importance: SoundEvent.Importance) -> String {
        switch importance {
        case .critical: return tr("חירום", "Emergency")
        case .high: return tr("חשוב", "Important")
        case .medium: return tr("בבית", "At home")
        case .low: return tr("רקע", "Background")
        }
    }

    static func groupImage(_ importance: SoundEvent.Importance) -> String {
        switch importance {
        case .critical: return "exclamationmark.triangle.fill"
        case .high: return "bell.fill"
        case .medium: return "house.fill"
        case .low: return "leaf"
        }
    }

    static func tint(_ importance: SoundEvent.Importance) -> Color {
        Color.systemTint(AlertFlash.hue(for: importance))
    }
}

struct SoundEventLabel: View {
    let event: SoundEvent
    let isSupported: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .body) private var iconWidth: CGFloat = 28

    var body: some View {
        let layout = BannerIconLayout.layout(at: dynamicTypeSize)
        layout {
            Image(systemName: event.systemImage)
                .accessibilityHidden(true)
                .foregroundStyle(.readable(SoundAlertsView.tint(event.importance)))
                .frame(width: dynamicTypeSize.isAccessibilitySize ? nil : iconWidth)
            VStack(alignment: .leading, spacing: 4) {
                Text(event.name)
                if event.identifier == "gunshot_gunfire" {
                    Text(tr("כשאין ודאות, ירי ופיצוץ מוצגים כ״רעש חזק״.", "Uncertain shots and explosions appear as “Loud bang”.")).font(.footnote).foregroundStyle(.secondary)
                }
                if !isSupported {
                    Text(tr("לא נתמך במכשיר הזה", "Not supported on this device"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct SoundEventRow: View {
    let event: SoundEvent
    let isSupported: Bool
    @Binding var isOn: Bool
    let nearMiss: SoundNearMisses.Entry?
    @Binding var isSensitive: Bool
    @Environment(\.isEnabled) private var groupIsEnabled

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: $isOn) {
                SoundEventLabel(event: event, isSupported: isSupported)
            }
            .disabled(!isSupported)
            .foregroundStyle(isSupported ? .primary : .secondary)
            .accessibilityIdentifier("soundRow-\(event.identifier)")

            // Keep the undo action after a near miss clears, but only
            // promise an alert when this group can actually sound.
            if groupIsEnabled, isSupported, isOn, nearMiss != nil || isSensitive {
                sensitivityNudge(nearMiss)
            }
        }
    }

    @ViewBuilder
    private func sensitivityNudge(_ nearMiss: SoundNearMisses.Entry?) -> some View {
        let caption = nearMiss.map {
            tr("נשמע ב־%1%, קצת חלש מדי", "Heard at %1%, a bit too faint", args: ["\(Int(($0.bestConfidence * 100).rounded()))"])
        } ?? tr("יש התראה גם על צליל חלש. הקישו כדי לבטל.", "Alerts on a faint sound too. Tap to undo.")
        VStack(alignment: .leading, spacing: 6) {
            Text(caption)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(true)
            let toggleName = tr("להתריע גם על צליל חלש יותר", "Alert on a fainter sound too")
            Toggle(isOn: $isSensitive) {
                Text(toggleName)
                    .font(.footnote.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(minHeight: 44)
            }
            .toggleStyle(.button)
            .accessibilityLabel(event.name + ". " + toggleName + ". " + caption)
            .accessibilityIdentifier("soundSensitivityToggle-\(event.identifier)")
        }
    }
}
