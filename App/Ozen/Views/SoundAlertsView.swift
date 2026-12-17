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
                floorPicker
                    .disabled(!viewModel.soundAlertPreferences.isEnabled)
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    Text(tr("אוזן היא כלי עזר, ולא מערכת התרעה מאושרת. אל תסתמכו עליה במצבים שבהם אפשר להיפגע או בשעת חירום: השאירו את גלאי העשן במקומם, ואת ההתרעות של פיקוד העורף פעילות.", "Ozen is a helper, not a certified alarm. Don’t rely on it where you could be hurt or in an emergency: keep your smoke alarms, and keep official emergency alerts turned on."))
                    Text(tr("הזיהוי נעשה בטלפון בלבד, על אותו קול שמשמש לכתוביות. אותו צליל לא יופיע שוב במשך 20 שניות.", "Detection happens only on the phone, using the same audio as the captions. The same sound won’t appear again for 20 seconds."))
                    // The Night alerts checklist's own words, which are the
                    // phone's: in Hebrew this line named Focus and its app
                    // list with words a Hebrew iPhone's Settings don't use.
                    Text(tr("בהגדרות ← ריכוז, גם ב״שינה״ וגם ב״נא לא להפריע״: הקישו על ״יישומים״ והוסיפו את אוזן, כדי שאזעקת עשן עדיין תעיר אתכם.", "In Settings > Focus, in both Sleep and Do Not Disturb, tap Apps and add Ozen, so a smoke alarm still comes through."))
                }
            }

            SoundsOnlySection(viewModel: viewModel)
            cameraLightSection
            if viewModel.soundAlertPreferences.isEnabled {
                Section { NightAlertsRow(ozenAlerts: $viewModel.notifyWhenInBackground) }
            }

            vibrationSamples

            ForEach(grouped, id: \.0) { importance, events in
                Section {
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
                        .disabled(!viewModel.soundAlertPreferences.isEnabled
                                  || importance < viewModel.soundAlertPreferences.minimumImportance)
                    }
                } header: {
                    Label(Self.groupName(importance), systemImage: Self.groupImage(importance))
                } footer: {
                    if !viewModel.soundAlertPreferences.isEnabled || importance < viewModel.soundAlertPreferences.minimumImportance {
                        Text(Self.silencedGroupNote(alertsOn: viewModel.soundAlertPreferences.isEnabled, floor: viewModel.soundAlertPreferences.minimumImportance))
                    }
                }
            }

            if viewModel.knownSoundIdentifiers == nil {
                Section {
                    Text(tr("אי אפשר לבדוק אילו צלילים המכשיר הזה מזהה; כל הצלילים מוצגים.", "Can’t check which sounds this device recognizes; all sounds are shown."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityIdentifier("soundAlertsScreen")
        .navigationTitle(tr("צלילים בבית", "Sounds at home"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private var cameraLightSection: some View {
        Section {
            if CameraTorch.exists {
                Toggle(tr("הבהוב בפנס המצלמה", "Flash the camera light"), isOn: $viewModel.flashCameraLight)
                    .disabled(!viewModel.soundAlertPreferences.isEnabled)
                    .accessibilityIdentifier("flashCameraLightToggle")
            } else {
                Label(tr("בטלפון הזה אין פנס מצלמה", "This phone has no camera light"), systemImage: "flashlight.off.fill")
            }
        }
    }

    /// Each kind of alert vibrates differently, which only helps once she
    /// knows which is which: these let her, or whoever sets the phone up
    /// with her, feel each one.
    private var vibrationSamples: some View {
        Section {
            sampleButton(tr("חירום: אזעקה, גלאי עשן", "Emergency: alarm, smoke detector"), vibration: .pattern(for: .critical), importance: .critical)
            sampleButton(tr("חשוב: צלצול בדלת, דפיקה בדלת, בכי של תינוק", "Important: doorbell, knock at the door, baby crying"), vibration: .pattern(for: .high), importance: .high)
            sampleButton(tr("צליל אחר בבית", "Other sound at home"), vibration: .pattern(for: .medium), importance: .medium)
            sampleButton(tr("מילה מהרשימה, כמו השם שלכם", "A word from the list, like your name"), vibration: .keyword)
            sampleButton(tr("מישהו מתחיל לדבר אחרי שקט", "Someone starts speaking after silence"), vibration: .speechResumed)
        } header: {
            Text(tr("הרטט של כל התראה", "How each alert feels"))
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
            Label(title, systemImage: "iphone.radiowaves.left.and.right")
        }
        .accessibilityHint(tr("הקישו כדי להרגיש את הרטט", "Tap to feel the vibration"))
    }

    /// Under a group whose switches stay as they were saved but can't alert,
    /// so a doorbell that still reads "on" isn't trusted to wake anyone.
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
        switch importance {
        case .critical: return .red
        case .high: return .orange
        case .medium: return .blue
        case .low: return .secondary
        }
    }
}

private struct SoundEventRow: View {
    let event: SoundEvent
    let isSupported: Bool
    @Binding var isOn: Bool
    let nearMiss: SoundNearMisses.Entry?
    @Binding var isSensitive: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    // The symbol grows with the text: at the largest sizes a fixed 28
    // points let it spill over the sound's name.
    @ScaledMetric(relativeTo: .body) private var iconWidth: CGFloat = 28

    private var nudgeLayout: AnyLayout {
        dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: $isOn) {
                HStack(spacing: 12) {
                    Image(systemName: event.systemImage)
                        .accessibilityHidden(true)
                        .foregroundStyle(.readable(SoundAlertsView.tint(event.importance)))
                        .frame(width: iconWidth)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(event.name)
                        if !isSupported {
                            Text(tr("לא נתמך במכשיר הזה", "Not supported on this device"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .disabled(!isSupported)
            .foregroundStyle(isSupported ? .primary : .secondary)
            .accessibilityIdentifier("soundRow-\(event.identifier)")

            // Offered after a near miss, and kept while it is on: a sound
            // marked sensitive stops being a near miss, and if the lower
            // floor then brings false alarms she needs the way back without
            // turning the sound off altogether.
            if isSupported, isOn, nearMiss != nil || isSensitive {
                sensitivityNudge(nearMiss)
            }
        }
    }

    @ViewBuilder
    private func sensitivityNudge(_ nearMiss: SoundNearMisses.Entry?) -> some View {
        let caption = nearMiss.map {
            tr("נשמע ב־%1%, קצת חלש מדי", "Heard at %1%, a bit too faint", args: ["\(Int(($0.bestConfidence * 100).rounded()))"])
        } ?? tr("יש התראה גם על צליל חלש. הקישו כדי לבטל.", "Alerts on a faint sound too. Tap to undo.")
        nudgeLayout {
            Text(caption)
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            if !dynamicTypeSize.isAccessibilitySize { Spacer() }
            let toggleName = tr("להתריע גם על צליל חלש יותר", "Alert on a fainter sound too")
            Toggle(isOn: $isSensitive) {
                Text(toggleName)
                    .font(.caption.weight(.semibold))
                    .frame(minHeight: 44)
            }
            .toggleStyle(.button)
            .accessibilityLabel(toggleName + ". " + caption)
        }
        .accessibilityIdentifier("soundSensitivityToggle-\(event.identifier)")
    }
}
