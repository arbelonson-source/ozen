import SwiftUI
import OzenKit

struct OnboardingSize: View {
    @Bindable var viewModel: LiveCaptionViewModel
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.verticalSizeClass) private var vertical
    @ScaledMetric(relativeTo: .largeTitle) private var heading = 32.0

    private var size: Double { viewModel.display.fontSize }
    private var theme: CaptionTheme { CaptionTheme(viewModel.display.theme, system: scheme, contrast: contrast) }

    var body: some View {
        if vertical == .compact {
            HStack(spacing: 0) {
                ScrollView {
                    title
                    controls
                    hint
                }
                GeometryReader { geometry in
                    ScrollView {
                        preview.frame(minHeight: geometry.size.height)
                    }
                    .background(theme.background)
                    .clipShape(.rect(cornerRadius: 28, style: .continuous))
                }
            }
            .padding(.vertical, 6)
        } else {
            GeometryReader { geometry in
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        title
                        if !type.isAccessibilitySize { hint }
                        preview
                            .frame(minHeight: max(160, geometry.size.height - 128))
                            .background(theme.background, in: .rect(cornerRadius: 28, style: .continuous))
                            .padding(.horizontal, 20)
                            .padding(.top, 16)
                        if type.isAccessibilitySize { hint }
                    }
                    .padding(.top, 22)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { controls }
        }
    }

    private var title: some View {
        Text(tr("גודל טקסט %1", "Text size %1", args: ["\(Int(size))"]))
            .font(.system(size: heading, weight: .bold))
            .accessibilityAddTraits(.isHeader)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 26)
    }

    private var hint: some View {
        Text(tr("אפשר להחליף בכל רגע בהגדרות.", "You can switch anytime in Settings."))
            .font(.title3)
            .foregroundStyle(OzenPalette.soft)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 26)
    }

    private var controls: some View {
        VStack(spacing: 0) {
            Slider(
                value: $viewModel.display.fontSize,
                in: DisplayPreferences.minimumFontSize...DisplayPreferences.maximumFontSize,
                step: 2
            ) {
                Text(tr("גודל טקסט", "Text size"))
            } minimumValueLabel: {
                Image(systemName: "textformat.size.smaller")
            } maximumValueLabel: {
                Image(systemName: "textformat.size.larger")
            }
            .frame(minHeight: 44)
            .accessibilityValue(SliderSpeech.textSize(size, in: Localization.language))
            .accessibilityHint(SliderSpeech.textSizeHint(in: Localization.language))
            .accessibilityIdentifier("onboardingTextSize")
            if Int(size) != Int(DisplayPreferences.fontSize(followingBodySize: viewModel.phoneBodySize)) {
                Button {
                    viewModel.display.fontSizeChosen = false
                } label: {
                    Text(tr("חזרה לגודל הרגיל", "Back to the usual size"))
                        .frame(minHeight: 44)
                }
                .accessibilityIdentifier("resetFontSizeButton")
            }
        }
        .padding(.horizontal, 28)
        .padding(.vertical, type.isAccessibilitySize ? 4 : 18)
        .background(OzenPalette.page)
    }

    private var preview: some View {
        Text(
            caption: tr("שלום סבתא, נגיע בשש עם שלושה ילדים.", "Hello, Grandma, we’ll arrive at six with three kids."),
            emphasizingNumbers: viewModel.display.emphasizeNumbers,
            languageCode: Localization.language.speechVoiceCode,
            size: size,
            numberColor: theme.numberText,
            boxingNumbers: theme.boxesNumbers
        )
        .font(.system(size: size, weight: viewModel.display.boldText ? .bold : .semibold))
        .boxingNumbers(theme.boxesNumbers, color: theme.numberText, fontSize: size)
        .foregroundStyle(theme.text)
        .lineSpacing(size * 0.12)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(24)
    }
}
