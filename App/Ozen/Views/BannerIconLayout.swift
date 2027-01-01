import SwiftUI
import UIKit

enum BannerIconLayout {
    static func iconAbove(at size: DynamicTypeSize) -> Bool {
        size.isAccessibilitySize
    }

    static func layout(at size: DynamicTypeSize) -> AnyLayout {
        iconAbove(at: size)
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 12))
    }

    enum TitleStyle {
        case warning, sound

        var usual: Font { self == .warning ? .headline : .title3.weight(.bold) }

        func base(at size: DynamicTypeSize) -> UIFont {
            let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(size))
            guard self == .sound else { return .preferredFont(forTextStyle: .headline, compatibleWith: traits) }
            return .systemFont(ofSize: UIFont.preferredFont(forTextStyle: .title3, compatibleWith: traits).pointSize, weight: .bold)
        }
    }

    static func titleFont(_ title: String, room: CGFloat, at size: DynamicTypeSize, style: TitleStyle = .warning) -> Font {
        fitted(words(of: title), room: room, base: style.base(at: size)) ?? style.usual
    }

    static func fitted(_ words: [String], room: CGFloat, base: UIFont) -> Font? {
        let widest = words.map { ($0 as NSString).size(withAttributes: [.font: base]).width }.max() ?? 0
        guard room > 0, widest > room * 0.97 else { return nil }
        return .system(size: base.pointSize * room * 0.97 / widest, weight: base.fontDescriptor.symbolicTraits.contains(.traitBold) ? .semibold : .regular)
    }

    static func words(of title: String) -> [String] {
        let spaced = title.split(whereSeparator: \.isWhitespace).map(String.init)
        return spaced.count > 1 || title.unicodeScalars.contains(where: { $0.value < 0x2E80 }) ? spaced : title.map(String.init)
    }
}

struct BannerTitle: View {
    let text: String
    let style: BannerIconLayout.TitleStyle
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var room: CGFloat = 0

    init(_ text: String, style: BannerIconLayout.TitleStyle = .warning) {
        self.text = text
        self.style = style
    }

    var body: some View {
        Text(text)
            .bold()
            .font(BannerIconLayout.titleFont(text, room: room, at: dynamicTypeSize, style: style))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { proxy in proxy.size.width } action: { width in room = width }
    }
}

struct BannerFrame<Content: View, Close: View>: View {
    let content: Content
    let close: Close
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(@ViewBuilder content: () -> Content, @ViewBuilder close: () -> Close) {
        self.content = content()
        self.close = close()
    }

    var body: some View {
        if BannerIconLayout.iconAbove(at: dynamicTypeSize) {
            VStack(alignment: .trailing, spacing: 0) {
                content
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                close.fixedSize(horizontal: true, vertical: true)
            }
        } else {
            HStack(alignment: .top, spacing: 0) {
                content
                    .padding(.leading, 16)
                    .padding(.vertical, 12)
                close.fixedSize(horizontal: true, vertical: true)
            }
        }
    }
}
