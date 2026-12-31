import CoreGraphics
import OzenKit
import SwiftUI
import Testing
@testable import Ozen

@MainActor
struct WarningCardSurfaceTests {
    @Test("The warning fill blocks captions beneath it in both reading directions")
    func warningFillIsOpaque() throws {
        for scheme in [ColorScheme.light, .dark] {
            for direction in [LayoutDirection.leftToRight, .rightToLeft] {
                let warning = WarningCard(
                    systemImage: "battery.25percent", title: "20%", detail: "Low",
                    tint: Color.orange.deepShade.opacity(BannerPalette.fillAlpha),
                    closeIdentifier: "batteryClose", onClose: {}
                )
                .frame(width: 288)
                .environment(\.dynamicTypeSize, .large)
                .environment(\.colorScheme, scheme)
                .environment(\.layoutDirection, direction)
                let renderer = ImageRenderer(content: warning)
                renderer.scale = 1
                var rendered: CGContext?
                renderer.render { size, draw in
                    guard let bitmap = CGContext(
                        data: nil, width: Int(size.width.rounded(.up)), height: Int(size.height.rounded(.up)),
                        bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                        bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
                    ) else { return }
                    bitmap.clear(CGRect(origin: .zero, size: size))
                    draw(bitmap)
                    rendered = bitmap
                }
                let bitmap = try #require(rendered)
                let data = try #require(bitmap.data)
                let center = bitmap.height / 2 * bitmap.bytesPerRow + bitmap.width / 2 * 4
                let alpha = data.load(fromByteOffset: center + 3, as: UInt8.self)
                #expect(alpha >= 254, "\(scheme) \(direction) has alpha \(alpha)")
            }
        }
    }
}
