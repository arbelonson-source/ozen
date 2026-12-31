import SwiftUI

extension OzenPalette {
    static let page = pair(0xF5F6F7, 0x0C0E11)
    static let card = pair(0xFFFFFF, 0x171A1F)
    static let ink = pair(0x0D1117, 0xF4F6F8)
    static let soft = pair(0x5A6472, 0x9BA5B1)
    static let line = pair(0xE6E8EB, 0x262A31)

    private static func pair(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(uiColor: UIColor { @Sendable traits in
            let rgb = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(
                red: CGFloat((rgb >> 16) & 255) / 255,
                green: CGFloat((rgb >> 8) & 255) / 255,
                blue: CGFloat(rgb & 255) / 255,
                alpha: 1
            )
        })
    }
}
