import SwiftUI

enum BannerIconLayout {
    static func iconAbove(at size: DynamicTypeSize) -> Bool {
        size.isAccessibilitySize
    }

    static func layout(at size: DynamicTypeSize) -> AnyLayout {
        iconAbove(at: size)
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 12))
    }
}
