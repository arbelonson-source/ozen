import SwiftUI
import OzenKit

struct ModelChoiceView: View {
    @Bindable var viewModel: LiveCaptionViewModel
    var onPick: (String) -> Void

    private var settings: AppSettings { viewModel.settings }

    var body: some View {
        let warning = slowPickWarning
        VStack(alignment: .leading, spacing: 12) {
            if let note = PhoneModelLanguage.everyModelNote(for: settings.spokenLanguage) {
                Text(note)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("modelLanguageNote")
            }
            ForEach(DeviceModelAdvisor.ordered(for: settings.spokenLanguage, on: settings.deviceModelCheck)) { option in
                row(for: option)
                if option.variant == settings.whisperModelVariant, let warning {
                    Label(warning, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(.readable(.orange))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("modelChoiceSlowWarning")
                }
            }
        }
        .onChange(of: settings.whisperModelVariant) { _, selected in
            guard settings.handPickedWhisperVariant == selected, let warning else { return }
            Announcement.post(warning)
        }
    }

    private var slowPickWarning: String? {
        guard let check = settings.deviceModelCheck,
              let chosen = WhisperModelCatalog.option(for: settings.whisperModelVariant),
              DeviceModelAdvisor.warns(about: DeviceModelAdvisor.fit(of: chosen, on: check))
        else { return nil }
        return tr("המודל הזה כנראה לא יעמוד בקצב הדיבור בטלפון הזה, ולכן הכתוביות עלולות להגיע באיחור. מודל קל יותר עומד בקצב טוב יותר.", "This model is likely to fall behind the speech on this phone, so captions may arrive late. A lighter model keeps up better.")
    }

    private func row(for option: WhisperModelOption) -> some View {
        let isSelected = option.variant == settings.whisperModelVariant
        let offLimits = WhisperModelCatalog.isOffLimits(option, for: settings.spokenLanguage, isSelected: isSelected)
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return Button {
            onPick(option.variant)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                ModelRowHeading(option: option, settings: settings, offLimits: offLimits)
                if !offLimits {
                    ModelRatings(option: option, language: settings.spokenLanguage)
                }
                ModelRowNotes(option: option, language: settings.spokenLanguage, offLimits: offLimits)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(Color(.secondarySystemBackground), in: shape)
            .overlay(shape.strokeBorder(isSelected ? OzenPalette.teal : .clear, lineWidth: 2))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(offLimits)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("modelChoiceRow-\(option.variant)")
    }
}

struct ModelRowHeading: View {
    let option: WhisperModelOption
    let settings: AppSettings
    let offLimits: Bool
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var selected: Bool { option.variant == settings.whisperModelVariant }

    var body: some View {
        let handPicked = settings.handPickedWhisperVariant == option.variant
        VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    name.fixedSize()
                    Spacer(minLength: 0)
                    size.fixedSize()
                    selection
                }
                VStack(alignment: .leading, spacing: 4) {
                    name
                    HStack(spacing: 8) {
                        size
                        Spacer(minLength: 0)
                        selection
                    }
                }
            }
            Text(settings.voiceDestination(.whisperKit)).font(.subheadline)
            if !offLimits {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { guidance }.fixedSize()
                    VStack(alignment: .leading, spacing: 6) { guidance }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .sensoryFeedback(.selection, trigger: selected) { _, picked in picked && handPicked }
    }

    @ViewBuilder
    private var guidance: some View {
        if option.variant == settings.recommendedWhisperVariant,
           PhoneModelLanguage.writes(option.variant, language: settings.spokenLanguage) {
            RecommendedBadge(forThisPhone: settings.deviceModelCheck != nil, language: settings.spokenLanguage)
        }
        if let check = settings.deviceModelCheck {
            FitLabel(fit: DeviceModelAdvisor.fit(of: option, on: check))
        }
    }

    private var selection: some View {
        Image(systemName: selected ? "checkmark.circle.fill" : isEnabled ? "circle" : "lock.fill")
            .font(.title2)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .foregroundStyle(selected ? OzenPalette.teal : Color.secondary)
            .contentTransition(reduceMotion || !selected ? .identity : .symbolEffect(.replace))
            .animation(reduceMotion || !selected ? nil : .easeOut(duration: 0.16), value: selected)
            .accessibilityHidden(true)
    }

    private var name: some View {
        Text(option.displayName).font(.headline)
    }

    private var size: some View {
        Text(option.sizeLabel).font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
    }
}

struct ModelRowNotes: View {
    let option: WhisperModelOption
    let language: UILanguage
    let offLimits: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if offLimits {
                Text(tr("מתאים לעברית בלבד, ולכן אי אפשר לבחור בו בשפה הזו.", "For Hebrew only, so it can’t be chosen in this language."))
            } else {
                if option.isHebrewOnly && language != .hebrew {
                    Text(tr("עברית בלבד", "Hebrew only"))
                        .fontWeight(.semibold)
                        .foregroundStyle(.readable(.orange))
                } else if PhoneModelLanguage.anyModelWrites(language),
                          let note = PhoneModelLanguage.note(for: option.variant, language: language) {
                    Text(note).fontWeight(.medium)
                }
                Text(option.localizedNote).foregroundStyle(.secondary)
            }
        }
        .font(.subheadline)
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct RecommendedBadge: View {
    let forThisPhone: Bool
    let language: UILanguage

    var body: some View {
        Text(label)
            .font(.footnote.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(OzenPalette.teal.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .fixedSize(horizontal: false, vertical: true)
    }

    private var label: String {
        if forThisPhone { return tr("מומלץ לטלפון הזה", "Recommended for this phone") }
        return language == .hebrew ? tr("מומלץ לעברית", "Recommended for Hebrew") : tr("מומלץ", "Recommended")
    }
}

struct FitLabel: View {
    let fit: ModelFit
    var model: String?

    var body: some View {
        Label {
            Text(model.map { "\($0) · \(text)" } ?? text)
                .accessibilityLabel(model.map { "\($0), \(text)" } ?? text)
        } icon: {
            Image(systemName: symbol)
                .accessibilityHidden(true)
        }
        .font(.footnote.weight(.semibold))
        .foregroundStyle(.readable(color))
        .fixedSize(horizontal: false, vertical: true)
    }

    private var text: String {
        switch fit {
        case .keepsUp: return tr("עומד בקצב", "Keeps up")
        case .aLittleBehind: return tr("מתעכב קצת", "A little behind")
        case .tooSlow: return tr("איטי מדי בטלפון הזה", "Too slow on this phone")
        }
    }

    private var symbol: String {
        switch fit {
        case .keepsUp: return "speedometer"
        case .aLittleBehind: return "clock"
        case .tooSlow: return "exclamationmark.triangle"
        }
    }

    private var color: Color {
        switch fit {
        case .keepsUp: return .green
        case .aLittleBehind: return .orange
        case .tooSlow: return .red
        }
    }
}

extension WhisperModelOption {
    var localizedNote: String {
        switch variant {
        case "tiny": return tr("המהיר ביותר, אבל העברית שלו שגויה ברובה. מתאים רק לבדיקת המיקרופון.", "The fastest. Its Hebrew is mostly wrong — for testing the microphone only.")
        case "base": return tr("מהיר מאוד, אבל חלש בעברית.", "Very fast, still weak at Hebrew.")
        case "small_216MB": return tr("חצי מגודל ההורדה של המודל הקטן, עם תוצאות כמעט זהות.", "Half the download of Small with nearly the same results.")
        case "small": return tr("הורדה קצרה ותגובה מהירה. עברית מובנת, עם טעויות.", "A short download and a quick response. Hebrew is understandable, with mistakes.")
        case "ozen-turbo-hebrew-a3-8bit": return tr("טורבו עברית שאוזן המשיכה לאמן על דיבור מהצד השני של החדר, ברעש וכשטלוויזיה פועלת ברקע: בתנאים כאלה יש בו כעשירית פחות מילים שגויות, ומקרוב התוצאות זהות. מהיר באותה מידה, ובאותו גודל הורדה.", "Turbo Hebrew trained further by Ozen on speech from across a room, in noise and over a TV: about a tenth fewer wrong words there, the same up close. Just as quick, and the same download size.")
        case "ivrit-large-v3-turbo-8bit": return tr("טורבו ש־ivrit.ai אימנו על כ־5,000 שעות של עברית: בהקלטות בדיקה יש בו שליש פחות מילים שגויות מאשר בטורבו. מהיר באותה מידה, אבל ההורדה גדולה יותר.", "Turbo trained on about 5,000 hours of Hebrew by ivrit.ai: a third fewer wrong words than Turbo on test recordings. Just as quick, but a bigger download.")
        case "large-v3-v20240930_626MB": return tr("עברית טובה בהרבה מהמודל הקטן, בערך באותו גודל הורדה. קצת יותר איטי בכל עדכון.", "Much better Hebrew than Small at roughly the same download size. A bit slower on each update.")
        case "large-v3-v20240930": return tr("טורבו בגרסה המלאה, בלי דחיסה. אותה רמת דיוק, אבל הורדה גדולה יותר.", "Turbo at full precision. Same accuracy, a larger download.")
        case "medium": return tr("מודל בינוני ישן יותר. טורבו מדויק ממנו וגם מהיר ממנו.", "An older mid-size model; Turbo is both more accurate and faster.")
        case "large-v3_947MB": return tr("פחות מדויק בעברית מטורבו עברית, ואיטי מדי לכתוביות בזמן אמת בטלפון.", "Less accurate in Hebrew than Turbo Hebrew, and too slow to feel “live” on the phone.")
        case "large-v3": return tr("3 GB. פחות מדויק בעברית מטורבו עברית, והאיטי ביותר. מיועד להשוואה בלבד.", "3 GB. Less accurate in Hebrew than Turbo Hebrew, and the slowest; for comparison only.")
        default: return note
        }
    }
}
